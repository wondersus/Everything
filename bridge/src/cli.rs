use clap::{Parser, Subcommand, ValueEnum};
use search_cache::{SearchCache, SearchOptions, SlabIndex, SortColumn, read_cache_from_file};
use search_cancel::CancellationToken;
use std::{
    error::Error,
    io::{self, Write},
    path::{Path, PathBuf},
    sync::atomic::AtomicBool,
};

#[path = "bin/remote/client.rs"]
mod remote;
#[path = "service/mod.rs"]
mod service;
static STOP: AtomicBool = AtomicBool::new(false);
#[path = "bin/monitor/mod.rs"]
mod monitor;
type Result<T> = std::result::Result<T, Box<dyn Error + Send + Sync>>;

#[derive(Parser)]
#[command(
    name = "wx",
    version = env!("EVERYTHING_VERSION"),
    about = "Everything · 本地文件索引和 Everything 搜索语法"
)]
struct Arguments {
    #[arg(short, long, global = true, help = "本地索引或 EFU 文件清单")]
    index: Option<PathBuf>,
    #[command(subcommand)]
    action: Action,
}

#[derive(Subcommand)]
enum Action {
    /// 使用 FSEvents 持续更新索引。已有快照会从已保存的游标重放。
    Watch {
        root: Option<PathBuf>,
        #[arg(long)]
        exclude: Vec<String>,
    },
    /// 为目录创建快照。排除规则按相对于根目录的 glob 匹配。
    Scan {
        root: PathBuf,
        #[arg(long)]
        exclude: Vec<String>,
    },
    /// 查询索引，支持排序、分页及机器可读输出。
    Search {
        #[arg(default_value = "")]
        query: String,
        #[arg(long)]
        folder: Option<String>,
        #[arg(short = 'c', long)]
        case: bool,
        #[arg(long)]
        regex: bool,
        /// 按顺序匹配文件名中不相邻的字符，默认按相关性排序。
        #[arg(long, conflicts_with_all = ["regex", "whole_word", "match_path"])]
        fuzzy: bool,
        #[arg(long)]
        whole_word: bool,
        #[arg(long)]
        match_path: bool,
        #[arg(long)]
        ignore_diacritics: bool,
        #[arg(long)]
        sort: Option<Column>,
        #[arg(long, requires = "sort")]
        descending: bool,
        #[arg(long, default_value_t = 0)]
        offset: usize,
        #[arg(short = 'n', long)]
        limit: Option<usize>,
        #[arg(long)]
        count: bool,
        #[arg(short, long, default_value = "txt")]
        format: Format,
    },
    /// 从 Everything ETP 服务器读取匹配结果，以 EFU 或 JSON 输出。
    Remote {
        address: String,
        #[arg(default_value = "")]
        query: String,
        #[arg(long, default_value = "anonymous")]
        user: String,
        #[arg(long, default_value_t = 1000)]
        limit: usize,
        #[arg(long, default_value_t = 0)]
        offset: usize,
        #[arg(long)]
        json: bool,
    },
    /// 查询正在运行的Everything窗口所用的实时索引，返回 JSON。
    Live {
        #[arg(default_value = "")]
        query: String,
        #[arg(long)]
        folder: Option<String>,
        #[arg(long)]
        case: bool,
        /// 按顺序匹配文件名中的字符，保留实时索引的返回顺序。
        #[arg(long)]
        fuzzy: bool,
        #[arg(long, default_value_t = 0)]
        offset: usize,
        #[arg(long, default_value_t = 100)]
        limit: usize,
    },
    /// 在同一进程内测量查询延迟，输出中位数和第 95 百分位。
    Bench {
        #[arg(required = true)]
        query: Vec<String>,
        #[arg(long, default_value_t = 30)]
        rounds: usize,
    },
    /// 启动只读 HTTP 或 ETP 搜索服务。省略地址时仅接受本机连接。
    Serve {
        #[arg(long, default_value = "127.0.0.1:0")]
        bind: std::net::SocketAddr,
        #[arg(long, value_enum, default_value = "http")]
        protocol: service::Protocol,
        #[arg(long)]
        share_folder: Option<PathBuf>,
    },
}
#[derive(Clone, Copy, ValueEnum)]
enum Column {
    Relevance,
    Name,
    Path,
    Size,
    Modified,
    Created,
}
impl Column {
    fn index_column(self) -> Option<SortColumn> {
        Some(match self {
            Self::Relevance => return None,
            Self::Name => SortColumn::Filename,
            Self::Path => SortColumn::FullPath,
            Self::Size => SortColumn::Size,
            Self::Modified => SortColumn::Mtime,
            Self::Created => SortColumn::Ctime,
        })
    }
}
#[derive(Clone, Copy, ValueEnum)]
enum Format {
    Txt,
    Nul,
    Json,
    Jsonl,
    Efu,
    Csv,
    M3u,
}

fn open_index(path: &Path) -> Result<SearchCache> {
    if path
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("efu"))
    {
        return Ok(SearchCache::open_catalog(path, &STOP)?);
    }
    Ok(SearchCache::from_persistent_storage(
        read_cache_from_file(path)?,
        &STOP,
    ))
}
fn flags(path: bool, word: bool, regex: bool, fold: bool) -> u8 {
    u8::from(path) | u8::from(word) << 1 | u8::from(regex) << 2 | u8::from(fold) << 3
}
fn search_modes(
    cache: &mut SearchCache,
    query: &str,
    directory: &str,
    case: bool,
    modes: u8,
) -> Result<Vec<SlabIndex>> {
    Ok(cache
        .configured_search(
            query,
            directory,
            "",
            modes,
            SearchOptions {
                case_insensitive: !case,
            },
            CancellationToken::noop(),
        )?
        .nodes
        .unwrap_or_default())
}
fn search(
    cache: &mut SearchCache,
    query: &str,
    directory: Option<String>,
    case: bool,
) -> Result<Vec<SlabIndex>> {
    search_modes(cache, query, directory.as_deref().unwrap_or(""), case, 0)
}
fn run() -> Result<()> {
    let args = Arguments::parse();
    let profile = std::env::var_os("EVERYTHING_PROFILE").or_else(|| std::env::var_os("WANXUN_PROFILE"))
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            crate::profile::default_directory(&PathBuf::from(std::env::var_os("HOME").unwrap_or_default())
                .join("Library/Application Support"))
        });
    if !matches!(&args.action, Action::Live { .. } | Action::Remote { .. }) {
        let local_search = std::fs::read(profile.join("preferences.json")).ok()
            .and_then(|data| serde_json::from_slice::<serde_json::Value>(&data).ok())
            .and_then(|v| v["localSearchEnabled"].as_bool()).unwrap_or(true);
        search_cache::configure_local_folders(local_search);
    }
    let path = args
        .index
        .unwrap_or_else(|| profile.join("everything-mac.db"));
    match args.action {
        Action::Watch { root, exclude } => monitor::run(&path, &profile, root, exclude)?,
        Action::Scan { root, exclude } => {
            let (_writer, _) = monitor::writer(&path, &profile)?;
            let root = fswalk::privacy::scan_root(&root)?;
            if path
                .extension()
                .is_some_and(|e| e.eq_ignore_ascii_case("efu"))
            {
                return Err("请选择 .db 作为扫描输出".into());
            }
            let volumes = search_cache::other_volumes(&root, &[]);
            let mut walk = search_cache::WalkData::new(&root, &[], &[], false, || false).with_volumes(&volumes);
            walk.exclusions = fswalk::Exclusions::compile(&root, &exclude)?;
            let cache = SearchCache::walk_fs_with_walk_data(&walk, &STOP).ok_or("扫描已取消")?;
            std::fs::create_dir_all(
                std::path::absolute(&path)?
                    .parent()
                    .ok_or("Invalid index path")?,
            )?;
            cache.flush_snapshot_to_file(&path)?;
            println!(
                "{}",
                serde_json::json!({"count":cache.get_total_files(),"index":path})
            );
        }
        Action::Search {
            query,
            folder,
            case,
            regex,
            fuzzy,
            whole_word,
            match_path,
            ignore_diacritics,
            sort,
            descending,
            offset,
            limit,
            count,
            format,
        } => {
            let mut cache = open_index(&path)?;
            let modes = flags(match_path, whole_word, regex, ignore_diacritics)
                | if fuzzy { search_cache::FUZZY } else { 0 };
            let sort = sort.or_else(|| fuzzy.then_some(Column::Relevance));
            let mut ids = search_modes(
                &mut cache,
                &query,
                folder.as_deref().unwrap_or(""),
                case,
                modes,
            )?;
            if count {
                println!("{}", ids.len());
                return Ok(());
            }
            if let Some(column) = sort.and_then(Column::index_column) {
                if matches!(column, SortColumn::Size | SortColumn::Mtime | SortColumn::Ctime) {
                    for chunk in ids.chunks(1024) {
                        cache.expand_file_nodes(chunk);
                    }
                }
                cache.sort_results(
                    &mut ids,
                    column,
                    descending,
                    CancellationToken::noop(),
                );
            } else if matches!(sort, Some(Column::Relevance)) {
                cache.sort_relevant(
                    &mut ids,
                    &query,
                    modes,
                    SearchOptions { case_insensitive: !case },
                    CancellationToken::noop(),
                );
            }
            let start = offset.min(ids.len());
            let end = limit.map_or(ids.len(), |n| start.saturating_add(n).min(ids.len()));
            cache.write_results(
                &ids[start..end],
                format.to_possible_value().unwrap().get_name(),
                io::stdout().lock(),
            )?;
        }
        Action::Remote {
            address,
            query,
            user,
            limit,
            offset,
            json,
        } => {
            let rows = remote::fetch(&address, &user, &query, limit, offset)?;
            let stdout = io::stdout().lock();
            if json {
                serde_json::to_writer(stdout, &rows)?
            } else {
                let mut csv = csv::WriterBuilder::new()
                    .terminator(csv::Terminator::CRLF)
                    .from_writer(stdout);
                csv.write_record([
                    "Filename",
                    "Size",
                    "Date Modified",
                    "Date Created",
                    "Attributes",
                ])?;
                for r in rows {
                    csv.serialize((r.filename, r.size, r.modified, r.created, r.attributes))?;
                }
                csv.flush()?;
            }
        }
        Action::Live {
            query,
            folder,
            case,
            fuzzy,
            offset,
            limit,
        } => {
            use std::io::{BufRead, BufReader};
            use std::os::unix::net::UnixStream;
            // Forward the original reply. Only the envelope is needed to report an error.
            #[derive(serde::Deserialize)]
            struct Reply {
                status: Option<String>,
                error: Option<String>,
            }
            let mut socket = UnixStream::connect(profile.join("search.sock"))?;
            writeln!(
                socket,
                "{}",
                serde_json::json!({"query":query,"folder":folder.unwrap_or_default(),"case":case,
                    "flags": if fuzzy { search_cache::FUZZY } else { 0 }, "offset":offset,"limit":limit})
            )?;
            let mut answer = String::new();
            BufReader::new(socket).read_line(&mut answer)?;
            let reply: Reply = serde_json::from_str(&answer)?;
            if reply.status.as_deref() != Some("ok") {
                return Err(reply.error.unwrap_or_else(|| "Live query failed".into()).into());
            }
            print!("{answer}");
        }
        Action::Bench { query, rounds } => {
            if !(1..=10000).contains(&rounds) {
                return Err("rounds must be 1–10000".into());
            }
            let start = std::time::Instant::now();
            let mut cache = open_index(&path)?;
            let load_ms = start.elapsed().as_secs_f64() * 1000.;
            let mut data = vec![];
            for q in query {
                let count = search(&mut cache, &q, None, false)?.len();
                let mut times = Vec::with_capacity(rounds);
                for _ in 0..rounds {
                    let t = std::time::Instant::now();
                    std::hint::black_box(search(&mut cache, &q, None, false)?);
                    times.push(t.elapsed().as_secs_f64() * 1000.);
                }
                times.sort_by(f64::total_cmp);
                data.push(serde_json::json!({"query":q,"matches":count,"p50_ms":times[(rounds-1)/2],"p95_ms":times[(rounds*95).div_ceil(100)-1]}));
            }
            println!(
                "{}",
                serde_json::json!({"entries":cache.get_total_files(),"load_ms":load_ms,"rounds":rounds,"queries":data})
            );
        }
        Action::Serve {
            bind,
            protocol,
            share_folder,
        } => service::serve(&path, bind, protocol, share_folder)?,
    }
    io::stdout().flush()?;
    Ok(())
}
pub fn run_cli() -> i32 {
    if let Err(e) = run() {
        if e.downcast_ref::<io::Error>()
            .is_some_and(|e| e.kind() == io::ErrorKind::BrokenPipe)
        {
            return 0;
        }
        eprintln!("wx: {e}");
        return 1;
    }
    0
}
