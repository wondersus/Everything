use super::*;
use std::{
    io::{BufRead, BufReader, BufWriter, Read, Write},
    os::unix::{
        fs::{FileTypeExt, PermissionsExt},
        net::{UnixListener, UnixStream},
    },
    path::PathBuf,
    sync::{OnceLock, Weak},
    time::Duration,
};

static CURRENT: OnceLock<Mutex<Weak<Mutex<State>>>> = OnceLock::new();
fn current() -> &'static Mutex<Weak<Mutex<State>>> {
    CURRENT.get_or_init(|| Mutex::new(Weak::new()))
}

/// Handles are rebound on the engine's serial queue. The listener holds no cache alive.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_ipc_bind(engine: *mut Engine) {
    if let Ok(mut slot) = current().lock() {
        *slot = unsafe { engine.as_ref() }
            .map(|e| Arc::downgrade(&e.0))
            .unwrap_or_default();
    }
}

/// Called only by the process holding the profile's instance lock.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_ipc_start(path: *const c_char) -> Buffer {
    guarded(|| {
        let path = PathBuf::from(unsafe { text(path)? });
        if let Ok(meta) = std::fs::symlink_metadata(&path) {
            if !meta.file_type().is_socket() {
                return Err("IPC path is occupied by a file".into());
            }
            std::fs::remove_file(&path).map_err(|e| e.to_string())?;
        }
        let listener = UnixListener::bind(&path).map_err(|e| e.to_string())?;
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))
            .map_err(|e| e.to_string())?;
        std::thread::Builder::new()
            .name("everything-local-api".into())
            .spawn(move || {
                for stream in listener.incoming().flatten() {
                    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
                    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
                    let result =
                        query(&stream).unwrap_or_else(|e| json!({"status":"error","error":e}));
                    let mut reply = BufWriter::new(stream);
                    if serde_json::to_writer(&mut reply, &result).is_ok() {
                        let _ = reply.write_all(b"\n").and_then(|_| reply.flush());
                    }
                }
            })
            .map_err(|e| e.to_string())?;
        Ok(json!({"status":"ok"}))
    })
}
#[derive(serde::Deserialize, Default)]
#[serde(default)]
struct Lookup {
    query: String,
    folder: String,
    case: bool,
    flags: u8,
    offset: usize,
    limit: Option<usize>,
}
fn query(stream: &UnixStream) -> Result<Value, String> {
    let mut line = String::new();
    BufReader::new(stream.take(65537))
        .read_line(&mut line)
        .map_err(|e| e.to_string())?;
    if line.len() > 65536 || !line.ends_with('\n') {
        return Err("Expected one JSON line up to 64 KiB".into());
    }
    let request: Lookup = serde_json::from_str(&line).map_err(|e| e.to_string())?;
    let engine = current()
        .lock()
        .map_err(|_| "Index unavailable")?
        .upgrade()
        .ok_or("索引尚未就绪")?;
    let mut state = engine.lock().map_err(|_| "Index unavailable")?;
    let result = state
        .cache
        .configured_search(
            &request.query,
            &request.folder,
            "",
            request.flags,
            SearchOptions {
                case_insensitive: !request.case,
            },
            CancellationToken::noop(),
        )
        .map_err(|e| e.to_string())?;
    let ids = result.nodes.unwrap_or_default();
    let start = request.offset.min(ids.len());
    let end = start
        .saturating_add(request.limit.unwrap_or(100).min(4096))
        .min(ids.len());
    Ok(
        json!({"status":"ok","total":ids.len(),"offset":start,"results":state.cache.output_rows(&ids[start..end])}),
    )
}
