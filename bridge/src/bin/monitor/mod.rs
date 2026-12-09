use super::Result;
use serde_json::Value;
use std::{
    ffi::{CString, OsString},
    fs::{self, File, OpenOptions},
    io::Write,
    os::{fd::AsRawFd, unix::fs::OpenOptionsExt},
    path::{Path, PathBuf},
    ptr,
    sync::atomic::{AtomicBool, Ordering},
    thread,
    time::{Duration, Instant},
};
use crate::*;

static TERMINATE: AtomicBool = AtomicBool::new(false);
extern "C" fn stop(_: libc::c_int) {
    TERMINATE.store(true, Ordering::Relaxed);
}

/// The normal GUI and headless writer share one flock for the default profile database.
pub fn writer(path: &Path, profile: &Path) -> Result<(File, bool)> {
    let full = std::path::absolute(path)?;
    let parent = full.parent().ok_or("Index path needs a parent")?;
    fs::create_dir_all(parent)?;
    let standard = full.file_name().is_some_and(|f| f == "everything-mac.db")
        && fs::canonicalize(profile)
            .ok()
            .is_some_and(|p| fs::canonicalize(parent).ok() == Some(p));
    let lock = if standard {
        parent.join("instance.lock")
    } else {
        let mut filename = OsString::from(full.file_name().ok_or("Invalid index filename")?);
        filename.push(".lock");
        parent.join(filename)
    };
    let file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .open(lock)?;
    if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        return Err("另一进程正在维护此索引。可用 wx live 查询它。".into());
    }
    Ok((file, standard))
}
fn reply(buffer: Buffer) -> Result<Value> {
    let parsed = serde_json::from_slice::<Value>(unsafe {
        std::slice::from_raw_parts(buffer.data, buffer.len)
    });
    unsafe { cn_buffer_free(buffer) };
    let data = parsed?;
    if data["status"] != "ok" {
        return Err(data["error"]
            .as_str()
            .unwrap_or("Index operation interrupted")
            .to_owned()
            .into());
    }
    Ok(data)
}
struct Live(*mut Engine);
impl Drop for Live {
    fn drop(&mut self) {
        unsafe { cn_engine_close(self.0) }
    }
}
fn scan(root: &Path, ignores: &Value, includes: &Value, patterns: &Value) -> Result<(Live, Value)> {
    let root = CString::new(root.to_str().ok_or("Root must be UTF-8")?)?;
    let ignores = CString::new(ignores.to_string())?;
    let includes = CString::new(includes.to_string())?;
    let patterns = CString::new(patterns.to_string())?;
    let request = cn_scan_request_new();
    let mut engine = ptr::null_mut();
    let result = unsafe {
        cn_scan(
            root.as_ptr(),
            ignores.as_ptr(),
            includes.as_ptr(),
            patterns.as_ptr(),
            request,
            &mut engine,
        )
    };
    unsafe { cn_request_free(request) };
    let info = reply(result)?;
    Ok((Live(engine), info))
}
pub fn run(path: &Path, profile: &Path, root: Option<PathBuf>, exclude: Vec<String>) -> Result<()> {
    if path
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("efu"))
    {
        return Err("清单是只读的。请选择 .db 文件。".into());
    }
    let (_lock, standard) = writer(path, profile)?;
    let path = std::path::absolute(path)?;
    let filename = CString::new(path.to_str().ok_or("Index path must be UTF-8")?)?;
    unsafe {
        libc::signal(libc::SIGTERM, stop as *const () as libc::sighandler_t);
        libc::signal(libc::SIGINT, stop as *const () as libc::sighandler_t);
    }
    let (mut live, info) = if path.exists() {
        let mut engine = ptr::null_mut();
        let data = reply(unsafe { cn_engine_open_scoped(filename.as_ptr(), true, &mut engine) })?;
        let live = Live(engine);
        if let Some(root) = root
            && data["root"].as_str() != fswalk::privacy::resolve_scope(&root)?.to_str()
        {
            return Err("现有快照的根目录不同。请选择独立的索引路径。".into());
        }
        if !exclude.is_empty() && serde_json::to_value(exclude)? != data["exclusion_patterns"] {
            return Err("现有快照的排除规则不同。请重建索引后再启动监控。".into());
        }
        if data["privacy_expanded"] == true {
            let root = Path::new(data["root"].as_str().ok_or("Missing index root")?);
            scan(root, &data["ignores"], &data["includes"], &data["exclusion_patterns"])?
        } else { (live, data) }
    } else {
        let root = fswalk::privacy::resolve_scope(&root.ok_or("首次运行 watch 需指定要索引的目录")?)?;
        scan(
            &root,
            &serde_json::json!([]),
            &serde_json::json!([]),
            &serde_json::to_value(exclude)?,
        )?
    };
    let root = PathBuf::from(info["root"].as_str().ok_or("Missing index root")?);
    let setup = |live: &Live| -> Result<()> {
        reply(unsafe { cn_watch(live.0, true, filename.as_ptr()) })?;
        reply(unsafe { cn_checkpoint(live.0, true) })?;
        if standard {
            unsafe { cn_ipc_bind(live.0) }
        }
        Ok(())
    };
    setup(&live)?;
    if standard {
        let socket = CString::new(
            profile
                .join("search.sock")
                .to_str()
                .ok_or("Invalid socket path")?,
        )?;
        reply(unsafe { cn_ipc_start(socket.as_ptr()) })?;
    }
    println!(
        "{}",
        serde_json::json!({"status":"watching","root":root,"index":path,"local_api":standard})
    );
    std::io::stdout().flush()?;
    let mut saved = Instant::now();
    let mut poll_delay = if info["scope_updating"] == true {
        Duration::ZERO
    } else {
        Duration::from_millis(350)
    };
    while !TERMINATE.load(Ordering::Relaxed) {
        thread::sleep(poll_delay);
        let events = reply(unsafe { cn_poll(live.0, 0, false) })?;
        poll_delay = Duration::from_millis(if events["scope_updating"] == true {
            if events["applying"] == true { 5 } else { 50 }
        } else { 350 });
        if events["needs_rescan"] == true {
            let (next, _) = scan(
                &root,
                &info["ignores"],
                &info["includes"],
                &info["exclusion_patterns"],
            )?;
            setup(&next)?;
            live = next;
            saved = Instant::now();
        } else if events["watcher_stopped"] == true {
            reply(unsafe { cn_watch(live.0, true, filename.as_ptr()) })?;
        } else if saved.elapsed() >= Duration::from_secs(60) {
            reply(unsafe { cn_checkpoint(live.0, false) })?;
            saved = Instant::now();
        }
    }
    reply(unsafe { cn_checkpoint(live.0, true) })?;
    if standard {
        unsafe { cn_ipc_bind(ptr::null_mut()) };
        let _ = fs::remove_file(profile.join("search.sock"));
    }
    Ok(())
}
