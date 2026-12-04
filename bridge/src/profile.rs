use std::{
    fs,
    os::fd::AsRawFd,
    path::{Path, PathBuf},
};

/// Directory rename carries the existing lock inode, snapshot, library and event cursor together.
/// A CLI connecting to a running older GUI must continue to use its active socket.
pub fn default_directory(support: &Path) -> PathBuf {
    let current = support.join("local.everything.finder");
    let previous = support.join("local.wanxun.finder");
    if current.exists() || !previous.is_dir() {
        return current;
    }
    if let Ok(lock) = fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(false)
        .open(previous.join("instance.lock"))
        && unsafe { libc::flock(lock.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0
        && !current.exists()
        && fs::rename(&previous, &current).is_ok()
    {
        return current;
    }
    if current.exists() { current } else { previous }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn leaves_running_profile_in_place_and_moves_idle_index() {
        let tmp = tempfile::tempdir().unwrap();
        let old = tmp.path().join("local.wanxun.finder");
        fs::create_dir(&old).unwrap();
        fs::write(old.join("index"), b"fixture").unwrap();
        let lock = fs::File::create(old.join("instance.lock")).unwrap();
        assert_eq!(unsafe { libc::flock(lock.as_raw_fd(), libc::LOCK_EX) }, 0);
        assert_eq!(default_directory(tmp.path()), old);
        drop(lock);
        let new = default_directory(tmp.path());
        assert_ne!(new, old);
        assert_eq!(fs::read(new.join("index")).unwrap(), b"fixture");
        assert_eq!(default_directory(tmp.path()), new);
    }
}
