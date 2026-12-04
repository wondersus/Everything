use super::Result;
use search_cache::file_list::CatalogEntry;
use std::{
    collections::HashMap,
    io::{BufRead, BufReader, Read, Write},
    net::{TcpStream, ToSocketAddrs},
    time::Duration,
};

struct Client {
    stream: BufReader<TcpStream>,
}
impl Client {
    fn response(&mut self) -> Result<Vec<String>> {
        let mut result = vec![];
        let mut bytes = 0;
        loop {
            let mut line = String::new();
            let n = (&mut self.stream).take(65537).read_line(&mut line)?;
            if n > 65536 || (n > 0 && !line.ends_with('\n')) {
                return Err("ETP line exceeds limit".into());
            }
            if n == 0 {
                return Err("ETP server closed the connection".into());
            }
            bytes += n;
            if bytes > 64 * 1024 * 1024 {
                return Err("ETP response exceeds 64 MiB".into());
            }
            let line = line.trim_end_matches(['\r', '\n']).to_string();
            if result.is_empty()
                && line
                    .as_bytes()
                    .first()
                    .is_none_or(|x| !matches!(x, b'2' | b'3'))
            {
                return Err(format!("ETP: {line}").into());
            }
            let done = line.as_bytes().get(3) == Some(&b' ')
                && line
                    .as_bytes()
                    .get(..3)
                    .is_some_and(|c| c.iter().all(u8::is_ascii_digit));
            result.push(line);
            if done {
                return Ok(result);
            }
        }
    }
    fn command(&mut self, line: &str) -> Result<Vec<String>> {
        if line.contains(['\r', '\n']) {
            return Err("ETP commands require a single line".into());
        }
        write!(self.stream.get_mut(), "{line}\r\n")?;
        self.response()
    }
}
pub fn fetch(
    address: &str,
    user: &str,
    query: &str,
    limit: usize,
    offset: usize,
) -> Result<Vec<CatalogEntry>> {
    let mut addresses = address.to_socket_addrs()?;
    let addr = addresses.next().ok_or("Address not found")?;
    let stream = TcpStream::connect_timeout(&addr, Duration::from_secs(8))?;
    stream.set_read_timeout(Some(Duration::from_secs(20)))?;
    stream.set_write_timeout(Some(Duration::from_secs(8)))?;
    let mut client = Client {
        stream: BufReader::new(stream),
    };
    client.response()?;
    let login = client.command(&format!("USER {user}"))?;
    if login.last().is_some_and(|s| s.starts_with("331")) {
        client.command(&format!(
            "PASS {}",
            std::env::var("EVERYTHING_PASSWORD").or_else(|_| std::env::var("WANXUN_PASSWORD")).unwrap_or_default()
        ))?;
    }
    for (key, val) in [
        ("SEARCH", query.to_owned()),
        ("PATH_COLUMN", "1".into()),
        ("SIZE_COLUMN", "1".into()),
        ("ATTRIBUTES_COLUMN", "1".into()),
        ("DATE_MODIFIED_COLUMN", "1".into()),
        ("DATE_CREATED_COLUMN", "1".into()),
    ] {
        client.command(&format!("SITE EVERYTHING {key} {val}"))?;
    }
    let mut rows = vec![];
    while rows.len() < limit {
        let start = offset.saturating_add(rows.len());
        client.command(&format!("SITE EVERYTHING OFFSET {start}"))?;
        client.command(&format!(
            "SITE EVERYTHING COUNT {}",
            (limit - rows.len()).min(1000)
        ))?;
        let lines = client.command("SITE EVERYTHING QUERY")?;
        let before = rows.len();
        let mut total = None;
        let mut fields = HashMap::new();
        for line in &lines {
            let Some(data) = line.strip_prefix(' ') else {
                continue;
            };
            let Some((key, val)) = data.split_once(' ') else {
                continue;
            };
            if key == "RESULT_COUNT" {
                total = val.parse::<usize>().ok();
                continue;
            }
            if key == "FILE" || key == "FOLDER" {
                let parent = fields.get("PATH").copied().unwrap_or("");
                let sep = if parent.contains('\\') || parent.as_bytes().get(1) == Some(&b':') {
                    '\\'
                } else {
                    '/'
                };
                let filename = if parent.is_empty() {
                    val.to_owned()
                } else {
                    format!("{}{sep}{val}", parent.trim_end_matches(['\\', '/']))
                };
                let number = |k| {
                    fields
                        .get(k)
                        .and_then(|v: &&str| v.parse::<u64>().ok())
                        .filter(|&n| n != u64::MAX)
                };
                rows.push(CatalogEntry {
                    filename,
                    directory: key == "FOLDER",
                    size: number("SIZE"),
                    created: number("DATE_CREATED"),
                    modified: number("DATE_MODIFIED"),
                    attributes: number("ATTRIBUTES")
                        .map(|v| v as u32)
                        .or(Some(if key == "FOLDER" { 16 } else { 32 })),
                });
                fields.clear();
                if rows.len() >= limit {
                    break;
                }
            } else {
                fields.insert(key, val);
            }
        }
        if before == rows.len() || total.is_some_and(|t| offset.saturating_add(rows.len()) >= t) {
            break;
        }
    }
    let _ = client.command("QUIT");
    Ok(rows)
}
