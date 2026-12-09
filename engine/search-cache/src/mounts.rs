//! The mount table, read without waiting on unresponsive file systems.
use fswalk::OtherVolumes;
use std::{
    ffi::{CStr, OsStr},
    os::unix::{ffi::OsStrExt, fs::MetadataExt},
    path::{Path, PathBuf},
};

/// Volumes mounted below `root` other than the startup disk; see `OtherVolumes`.
pub fn other_volumes(root: &Path, include_paths: &[PathBuf]) -> OtherVolumes {
    OtherVolumes::new(root, include_paths, other_mounts())
}

/// Mounts that require explicit selection. A local disk with quiet access is
/// walked by default if the system makes it available to ordinary browsing.
fn other_mounts() -> Vec<PathBuf> {
    mounts(false)
}

/// Standard folders and browsable local mount points covered by this policy.
/// These are derived from the current account and kernel, never from saved paths.
pub(crate) fn local_scope(root: &Path) -> Vec<PathBuf> {
    let policy = fswalk::privacy::policy();
    let mut paths: Vec<_> = policy.personal()
        .filter(|p| p.starts_with(root) || root.starts_with(p))
        .cloned()
        .collect();
    if policy.local_volumes() {
        paths.extend(mounts(true).into_iter().filter(|p| {
            p != root && p.starts_with(root) && !policy.blocks(p, root)
        }));
    }
    paths.sort();
    paths.dedup();
    paths
}

fn mounts(quiet_local: bool) -> Vec<PathBuf> {
    // Firmlinks such as /Users lead into the data volume, whose device "/" reports.
    let data = std::fs::metadata("/").map(|m| m.dev() as i32).ok();
    let count = unsafe { libc::getfsstat(std::ptr::null_mut(), 0, libc::MNT_NOWAIT) };
    let Ok(count) = usize::try_from(count) else {
        return Vec::new();
    };
    // Leave room for volumes mounted between the two calls.
    let mut table: Vec<libc::statfs> = Vec::with_capacity(count + 8);
    let bytes = table.capacity() * size_of::<libc::statfs>();
    let count = unsafe {
        libc::getfsstat(
            table.as_mut_ptr(),
            bytes.try_into().unwrap_or(libc::c_int::MAX),
            libc::MNT_NOWAIT,
        )
    };
    let Ok(count) = usize::try_from(count) else {
        return Vec::new();
    };
    unsafe { table.set_len(count.min(table.capacity())) };
    let mut mounts = Vec::new();
    for volume in &table {
        let [device, _]: [i32; 2] = unsafe { std::mem::transmute(volume.f_fsid) };
        if volume.f_flags & libc::MNT_ROOTFS as u32 != 0 || Some(device) == data {
            continue;
        }
        let name = unsafe { CStr::from_ptr(volume.f_mntonname.as_ptr()) };
        let path = PathBuf::from(OsStr::from_bytes(name.to_bytes()));
        let source = unsafe { CStr::from_ptr(volume.f_mntfromname.as_ptr()) };
        let allowed = fswalk::privacy::policy().local_volumes()
            && visible_disk(volume.f_flags, source.to_bytes());
        if allowed != quiet_local {
            continue;
        }
        if quiet_local {
            mounts.push(fswalk::privacy::finder_path(&path).into_owned());
            continue;
        }
        // A mount inside the data volume can also be reached through a firmlink.
        if let Ok(rest) = path.strip_prefix("/System/Volumes/Data")
            && !rest.as_os_str().is_empty()
        {
            mounts.push(Path::new("/").join(rest));
        }
        mounts.push(path);
    }
    mounts
}

fn visible_disk(flags: u32, device: &[u8]) -> bool {
    const LOCAL: u32 = libc::MNT_LOCAL as u32;
    const DONT_BROWSE: u32 = 0x0010_0000; // MNT_DONTBROWSE from sys/mount.h
    flags & (LOCAL | DONT_BROWSE) == LOCAL && device.starts_with(b"/dev/disk")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn startup_disk_is_not_another_volume() {
        let mounts = other_mounts();
        assert!(!mounts.iter().any(|m| m == Path::new("/")));
        assert!(
            !mounts
                .iter()
                .any(|m| m == Path::new("/System/Volumes/Data"))
        );
        // `/dev` is its own file system on every Mac.
        assert!(mounts.iter().any(|m| m == Path::new("/dev")));
        assert!(
            other_volumes(Path::new("/"), &[])
                .skipped()
                .any(|m| m == Path::new("/dev"))
        );
        let home = std::env::var_os("HOME").map(PathBuf::from).unwrap();
        assert!(
            !other_volumes(Path::new("/"), &[])
                .skipped()
                .any(|m| home.starts_with(m))
        );
    }

    #[test]
    fn default_volume_eligibility_uses_local_browsable_disk_flags() {
        let local = libc::MNT_LOCAL as u32;
        assert!(visible_disk(local, b"/dev/disk7s1"));
        assert!(!visible_disk(local | 0x0010_0000, b"/dev/disk7s1"));
        assert!(!visible_disk(0, b"//server/share"));
        assert!(!visible_disk(local, b"devfs"));
        assert!(!visible_disk(local, b"map auto_home"));
    }
}
