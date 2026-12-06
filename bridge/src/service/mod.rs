use super::{Result, flags, open_index, search_modes};
use clap::ValueEnum;
use search_cache::SearchCache;
use std::{
    net::SocketAddr,
    path::{Path, PathBuf},
    time::SystemTime,
};
mod etp;
mod ftp;
mod http;

#[derive(Clone, Copy, ValueEnum)]
pub(crate) enum Protocol {
    Http,
    Etp,
}

pub(super) struct Index {
    cache: SearchCache,
    path: PathBuf,
    modified: Option<SystemTime>,
    share: Option<(PathBuf, cap_std::fs::Dir)>,
    share_spelling: Option<PathBuf>,
}
impl Index {
    fn open(path: &Path) -> Result<Self> {
        let modified = path.metadata()?.modified().ok();
        Ok(Self {
            cache: open_index(path)?,
            path: path.into(),
            modified,
            share: None,
            share_spelling: None,
        })
    }
    fn share_relative<'a>(&self, filename: &'a str) -> Option<&'a Path> {
        Path::new(filename)
            .strip_prefix(&self.share.as_ref()?.0)
            .ok()
            .or_else(|| {
                Path::new(filename)
                    .strip_prefix(self.share_spelling.as_ref()?)
                    .ok()
            })
    }
    fn shared_file(&self, filename: &str) -> Result<std::fs::File> {
        let relative = self
            .share_relative(filename)
            .ok_or("Outside shared folder")?;
        let (root, dir) = self.share.as_ref().ok_or("Downloads disabled")?;
        let relative = shared_local_path(root, relative)?;
        if !dir.metadata(&relative)?.is_file() {
            return Err("Only regular files can be downloaded".into());
        }
        let file = dir.open(relative)?.into_std();
        if !file.metadata()?.is_file() {
            return Err("Not a regular file".into());
        }
        Ok(file)
    }
    fn refresh(&mut self) -> Result<()> {
        let current = self.path.metadata()?.modified().ok();
        if self.modified != current {
            self.cache = open_index(&self.path)?;
            self.modified = current;
        }
        Ok(())
    }
}

/// Resolve a requested item through the same privacy boundary as the index.
/// Actual opens still use the original shared-directory capability.
fn shared_local_path(root: &Path, relative: &Path) -> Result<PathBuf> {
    let path = root.join(relative);
    if fswalk::privacy::policy().blocks(&path, root) { return Err("Private directory".into()); }
    let resolved = fswalk::privacy::resolve_scope(&path)?;
    let relative = resolved.strip_prefix(root).map_err(|_| "Outside shared folder")?;
    Ok(if relative.as_os_str().is_empty() { ".".into() } else { relative.to_owned() })
}

pub(crate) fn serve(
    path: &Path,
    bind: SocketAddr,
    protocol: Protocol,
    share_folder: Option<PathBuf>,
) -> Result<()> {
    let password = std::env::var("EVERYTHING_PASSWORD").or_else(|_| std::env::var("WANXUN_PASSWORD"))
        .ok()
        .filter(|s| !s.is_empty());
    if !bind.ip().is_loopback() && password.is_none() {
        return Err("局域网服务需要设置 EVERYTHING_PASSWORD".into());
    }
    let mut index = Index::open(path)?;
    if let Some(path) = share_folder {
        let root = fswalk::privacy::resolve_scope(&path)?;
        let dir = cap_std::fs::Dir::open_ambient_dir(&root, cap_std::ambient_authority())?;
        index.share_spelling = Some(std::path::absolute(path)?);
        index.share = Some((root, dir));
    }
    match protocol {
        Protocol::Http => http::listen(index, bind, password),
        Protocol::Etp => etp::listen(index, bind, password),
    }
}

fn parts(filename: &str) -> (&str, &str) {
    let filename = filename.trim_end_matches(['/', '\\']);
    let windows = !filename.starts_with('/')
        && (filename.contains('\\') || filename.as_bytes().get(1) == Some(&b':'));
    let at = if windows {
        filename.rfind(['/', '\\'])
    } else {
        filename.rfind('/')
    };
    at.map_or(("", filename), |i| (&filename[..i], &filename[i + 1..]))
}

fn sort(
    cache: &mut SearchCache,
    ids: &mut Vec<search_cache::SlabIndex>,
    key: &str,
    ascending: bool,
) -> Result<()> {
    use search_cache::SortColumn::*;
    let column = match key {
        "" | "0" => return Ok(()),
        "name" => Filename,
        "path" => FullPath,
        "size" => Size,
        "date_modified" | "datemodified" => Mtime,
        "date_created" | "datecreated" => Ctime,
        _ => return Err(format!("Unsupported sort {key}").into()),
    };
    if matches!(column, Size | Mtime | Ctime) {
        for batch in ids.chunks(1024) {
            cache.expand_file_nodes(batch);
        }
    }
    cache.sort_results(
        ids,
        column,
        !ascending,
        search_cancel::CancellationToken::noop(),
    );
    Ok(())
}
