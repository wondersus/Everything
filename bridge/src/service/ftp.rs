use super::{Index, Result};
use std::{
    io::Write,
    net::{IpAddr, SocketAddr, TcpListener, TcpStream},
    path::{Component, Path, PathBuf},
    sync::Mutex,
    time::{Duration, Instant},
};

pub(super) struct Transfer {
    cwd: PathBuf,
    passive: Option<TcpListener>,
    peer: IpAddr,
    local: IpAddr,
}
impl Transfer {
    pub fn new(s: &TcpStream) -> Result<Self> {
        Ok(Self {
            cwd: PathBuf::new(),
            passive: None,
            peer: s.peer_addr()?.ip(),
            local: s.local_addr()?.ip(),
        })
    }
    fn relative(&self, text: &str) -> Result<PathBuf> {
        let mut path = if text.starts_with('/') {
            PathBuf::new()
        } else {
            self.cwd.clone()
        };
        for component in Path::new(text).components() {
            match component {
                Component::Normal(s) => path.push(s),
                Component::ParentDir => {
                    if !path.pop() {
                        return Err("Outside shared folder".into());
                    }
                }
                _ => {}
            }
        }
        Ok(path)
    }
    fn data(&mut self) -> Result<TcpStream> {
        let l = self.passive.take().ok_or("Use EPSV or PASV first")?;
        l.set_nonblocking(true)?;
        let start = Instant::now();
        while start.elapsed() < Duration::from_secs(8) {
            match l.accept() {
                Ok((s, peer)) if peer.ip() == self.peer => {
                    s.set_write_timeout(Some(Duration::from_secs(20)))?;
                    return Ok(s);
                }
                Ok(_) => continue,
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                    std::thread::sleep(Duration::from_millis(10))
                }
                Err(e) => return Err(e.into()),
            }
        }
        Err("Data connection timed out".into())
    }
    pub fn command(
        &mut self,
        cmd: &str,
        arg: &str,
        control: &mut TcpStream,
        index: &Mutex<Index>,
    ) -> Result<String> {
        match cmd {
            "PWD" | "XPWD" => {
                return Ok(format!(
                    "257 \"/{}\"",
                    self.cwd.to_string_lossy().replace('"', "\"\"")
                ));
            }
            "EPSV" | "PASV" => {
                let l = TcpListener::bind(SocketAddr::new(self.local, 0))?;
                let port = l.local_addr()?.port();
                let reply = if cmd == "EPSV" {
                    format!("229 Entering Extended Passive Mode (|||{port}|)")
                } else if let IpAddr::V4(addr) = self.local {
                    let [a, b, c, d] = addr.octets();
                    format!(
                        "227 Entering Passive Mode ({a},{b},{c},{d},{},{})",
                        port / 256,
                        port % 256
                    )
                } else {
                    return Ok("522 Use EPSV".into());
                };
                self.passive = Some(l);
                return Ok(reply);
            }
            _ => {}
        }
        let (share_root, dir) = {
            let state = index.lock().map_err(|_| "Index unavailable")?;
            let (root, dir) = state
                .share
                .as_ref()
                .ok_or("Shared folder is disabled")?;
            (root.clone(), dir.try_clone()?)
        };
        let relative = self.relative(if cmd == "CDUP" { ".." } else { arg })?;
        let resolved = super::shared_local_path(&share_root, &relative)?;
        let path = resolved.as_path();
        match cmd {
            "CWD" | "CDUP" => {
                if !dir.metadata(path)?.is_dir() {
                    return Err("Not a directory".into());
                }
                self.cwd = relative;
                Ok("250 Directory changed".into())
            }
            "SIZE" => {
                let m = dir.metadata(path)?;
                if !m.is_file() {
                    return Err("Not a file".into());
                }
                Ok(format!("213 {}", m.len()))
            }
            "RETR" => {
                if !dir.metadata(path)?.is_file() {
                    return Err("Not a regular file".into());
                }
                let mut file = dir.open(path)?.into_std();
                if !file.metadata()?.is_file() {
                    return Err("Not a regular file".into());
                }
                control.write_all(b"150 Opening data connection\r\n")?;
                let mut data = self.data()?;
                std::io::copy(&mut file, &mut data)?;
                drop(data);
                Ok("226 Transfer complete".into())
            }
            "LIST" | "NLST" | "MLSD" => {
                let entries = dir.read_dir(path)?;
                control.write_all(b"150 Opening data connection\r\n")?;
                let mut data = self.data()?;
                for item in entries {
                    let item = item?;
                    let name_on_disk = item.file_name();
                    if fswalk::privacy::policy().blocks_entry(&share_root.join(path).join(&name_on_disk), &share_root)
                        || item.file_type()?.is_symlink() { continue; }
                    let name = item
                        .file_name()
                        .to_string_lossy()
                        .replace(['\r', '\n'], " ");
                    if cmd == "NLST" {
                        write!(data, "{name}\r\n")?;
                        continue;
                    }
                    let Ok(m) = item.metadata() else { continue };
                    if cmd == "MLSD" {
                        write!(
                            data,
                            "type={};size={}; {name}\r\n",
                            if m.is_dir() { "dir" } else { "file" },
                            m.len()
                        )?
                    } else {
                        let prefix = if m.is_dir() {
                            "dr-xr-xr-x"
                        } else {
                            "-r--r--r--"
                        };
                        let stamp = m
                            .modified()
                            .ok()
                            .map(|t| t.into_std())
                            .and_then(|t| jiff::Timestamp::try_from(t).ok())
                            .map(|t| {
                                t.to_zoned(jiff::tz::TimeZone::UTC)
                                    .strftime("%b %d %Y")
                                    .to_string()
                            })
                            .unwrap_or_default();
                        write!(
                            data,
                            "{prefix} 1 everything staff {:>12} {stamp} {name}\r\n",
                            m.len()
                        )?
                    }
                }
                drop(data);
                Ok("226 Transfer complete".into())
            }
            _ => Ok("502 Command unavailable".into()),
        }
    }
}
