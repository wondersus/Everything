use super::*;
use std::{
    collections::HashMap,
    io::{BufRead, BufReader, Write},
    net::{TcpListener, TcpStream},
    sync::{
        Arc, Mutex,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};

/// Bound the command before decoding it; filenames may contain spaces and UTF-8.
fn line(reader: &mut impl BufRead) -> std::io::Result<Option<String>> {
    let mut bytes = Vec::new();
    loop {
        let available = reader.fill_buf()?;
        if available.is_empty() {
            return Ok(None);
        }
        let end = available.iter().position(|&b| b == b'\n');
        let n = end.map_or(available.len(), |i| i + 1);
        if bytes.len() + n > 65536 {
            return Err(std::io::ErrorKind::InvalidData.into());
        }
        bytes.extend_from_slice(&available[..n]);
        reader.consume(n);
        if end.is_some() {
            return String::from_utf8(bytes)
                .map(|s| Some(s.trim_end_matches(['\r', '\n']).to_string()))
                .map_err(|_| std::io::ErrorKind::InvalidData.into());
        }
    }
}
fn clean(value: &str) -> String {
    value.replace(['\r', '\n'], " ")
}
pub(super) fn listen(index: Index, bind: SocketAddr, password: Option<String>) -> Result<()> {
    let server = TcpListener::bind(bind)?;
    println!("etp://{}", server.local_addr()?);
    let shared = Arc::new(Mutex::new(index));
    let clients = Arc::new(AtomicUsize::new(0));
    for socket in server.incoming() {
        let mut socket = socket?;
        if clients.fetch_add(1, Ordering::Relaxed) >= 16 {
            clients.fetch_sub(1, Ordering::Relaxed);
            let _ = socket.write_all(b"421 Busy\r\n");
            continue;
        }
        let (shared, password, clients) = (shared.clone(), password.clone(), clients.clone());
        std::thread::spawn(move || {
            let _ = session(socket, shared, password);
            clients.fetch_sub(1, Ordering::Relaxed);
        });
    }
    Ok(())
}
fn session(
    mut socket: TcpStream,
    index: Arc<Mutex<Index>>,
    password: Option<String>,
) -> Result<()> {
    socket.set_read_timeout(Some(Duration::from_secs(60)))?;
    socket.set_write_timeout(Some(Duration::from_secs(30)))?;
    let mut reader = BufReader::new(socket.try_clone()?);
    let mut transfer = super::ftp::Transfer::new(&socket)?;
    let mut auth = false;
    let mut user = false;
    let mut settings = HashMap::<String, String>::new();
    socket.write_all(b"220 Everything ETP\r\n")?;
    while let Some(line) = line(&mut reader)? {
        let (cmd, arg) = line.split_once(' ').unwrap_or((&line, ""));
        let out = match cmd.to_ascii_uppercase().as_str() {
            "USER" => {
                user = password.is_none() || matches!(arg, "everything" | "wanxun");
                auth = false;
                "331 Password required".into()
            }
            "PASS" => {
                auth = user && password.as_ref().is_none_or(|p| p == arg);
                if auth {
                    "230 Logged in"
                } else {
                    "530 Login incorrect"
                }
                .into()
            }
            "FEAT" => "211-Features\r\n UTF8\r\n EVERYTHING\r\n211 End".into(),
            "HELP" => "214 SITE EVERYTHING".into(),
            "SYST" => "215 UNIX Type: L8".into(),
            "QUIT" => {
                socket.write_all(b"221 Goodbye\r\n")?;
                break;
            }
            _ if !auth => "530 Login required".into(),
            "NOOP" | "TYPE" | "OPTS" => "200 OK".into(),
            op @ ("PWD" | "XPWD" | "EPSV" | "PASV" | "CWD" | "CDUP" | "SIZE" | "LIST" | "NLST"
            | "MLSD" | "RETR") => transfer
                .command(op, arg, &mut socket, &index)
                .unwrap_or_else(|e| format!("550 {}", clean(&e.to_string()))),
            "SITE" | "EVERYTHING" => {
                let command = if cmd.eq_ignore_ascii_case("SITE") {
                    match arg.split_once(' ') {
                        Some((s, rest)) if s.eq_ignore_ascii_case("EVERYTHING") => rest,
                        _ => "",
                    }
                } else {
                    arg
                };
                let (key, val) = command.split_once(' ').unwrap_or((command, ""));
                let key = key.to_ascii_uppercase();
                if key == "QUERY" {
                    match query(&index, &settings) {
                        Ok(reply) => reply,
                        Err(e) => format!("550 {}", clean(&e.to_string())),
                    }
                } else if [
                    "SEARCH",
                    "CASE",
                    "WHOLE_WORD",
                    "PATH",
                    "REGEX",
                    "COUNT",
                    "OFFSET",
                    "SORT",
                    "PATH_COLUMN",
                    "SIZE_COLUMN",
                    "ATTRIBUTES_COLUMN",
                    "DATE_CREATED_COLUMN",
                    "DATE_MODIFIED_COLUMN",
                    "FILE_LIST_FILENAME_COLUMN",
                    "FILTER_SEARCH",
                    "FILTER_CASE",
                    "FILTER_WHOLE_WORD",
                    "FILTER_PATH",
                    "FILTER_REGEX",
                    "HIDE_EMPTY_SEARCH_RESULTS",
                ]
                .contains(&key.as_str())
                {
                    settings.insert(key, val.to_string());
                    "200 OK".into()
                } else {
                    "504 Unsupported search option".into()
                }
            }
            _ => "502 Command unavailable".into(),
        };
        socket.write_all(out.as_bytes())?;
        socket.write_all(b"\r\n")?;
    }
    Ok(())
}
fn query(index: &Mutex<Index>, opts: &HashMap<String, String>) -> Result<String> {
    use std::fmt::Write as _;
    let mut index = index.lock().map_err(|_| "Index unavailable")?;
    index.refresh()?;
    let get = |s: &str| opts.get(s).map(String::as_str).unwrap_or("");
    let flag = |s: &str| !matches!(get(s), "" | "0");
    let modes = flags(flag("PATH"), flag("WHOLE_WORD"), flag("REGEX"), false);
    let q = get("SEARCH");
    let mut ids = if q.is_empty() && flag("HIDE_EMPTY_SEARCH_RESULTS") {
        vec![]
    } else {
        search_modes(&mut index.cache, q, "", flag("CASE"), modes)?
    };
    if !get("FILTER_SEARCH").is_empty() {
        let modes = flags(
            flag("FILTER_PATH"),
            flag("FILTER_WHOLE_WORD"),
            flag("FILTER_REGEX"),
            false,
        );
        let extra: std::collections::HashSet<_> = search_modes(
            &mut index.cache,
            get("FILTER_SEARCH"),
            "",
            flag("FILTER_CASE"),
            modes,
        )?
        .into_iter()
        .collect();
        ids.retain(|id| extra.contains(id));
    }
    let sort_name = get("SORT").to_ascii_lowercase();
    let field = sort_name
        .trim_end_matches("_ascending")
        .trim_end_matches("_descending");
    sort(
        &mut index.cache,
        &mut ids,
        field,
        !sort_name.ends_with("_descending"),
    )?;
    let offset: usize = opts
        .get("OFFSET")
        .map(|s| s.parse())
        .transpose()?
        .unwrap_or(0);
    let limit: usize = opts
        .get("COUNT")
        .map(|s| s.parse())
        .transpose()?
        .unwrap_or(0);
    let start = offset.min(ids.len());
    let end = start
        .saturating_add(if limit == 0 { 10000 } else { limit.min(10000) })
        .min(ids.len());
    let mut out = format!("200-Query results\r\n RESULT_COUNT {}\r\n", ids.len());
    for r in index.cache.output_rows(&ids[start..end]) {
        let (parent, name) = parts(&r.filename);
        if flag("PATH_COLUMN") {
            write!(out, " PATH {}\r\n", clean(parent))?;
        }
        for (key, value) in [
            ("SIZE", r.size),
            ("ATTRIBUTES", r.attributes.map(u64::from)),
            ("DATE_MODIFIED", r.modified),
            ("DATE_CREATED", r.created),
        ] {
            if flag(&format!("{key}_COLUMN")) {
                write!(out, " {key} {}\r\n", value.unwrap_or(u64::MAX))?;
            }
        }
        if flag("FILE_LIST_FILENAME_COLUMN") {
            write!(
                out,
                " FILE_LIST_FILENAME {}\r\n",
                if index.cache.is_catalog() {
                    clean(&index.path.to_string_lossy())
                } else {
                    String::new()
                }
            )?;
        }
        write!(
            out,
            " {} {}\r\n",
            if r.directory { "FOLDER" } else { "FILE" },
            clean(name)
        )?;
    }
    out.push_str("200 End.");
    Ok(out)
}
