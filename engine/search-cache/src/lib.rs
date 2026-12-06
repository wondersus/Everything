#![feature(str_from_raw_parts)]
mod cache;
mod changes;
pub mod file_list;
mod file_nodes;
mod highlight;
mod mounts;
mod name_index;
mod names;
mod node_set;
mod packages;
mod persistent;
mod query;
mod query_preprocessor;
mod segment;
mod slab;
mod slab_node;
mod sort_index;
mod type_and_size;

pub use cache::*;
pub use changes::PendingChanges;
pub use file_nodes::*;
pub use fswalk::WalkData;
pub use mounts::other_volumes;
pub use name_index::*;
pub use persistent::*;
pub use segment::*;
pub use slab::*;
pub use slab_node::*;
pub use sort_index::SortColumn;
pub use type_and_size::*;

#[cfg(test)]
mod tests;

#[derive(serde::Serialize)]
pub struct LocalSearchAccess {
    mode: &'static str,
    folders: std::collections::BTreeMap<&'static str, &'static str>,
}

/// The Trash directory itself provides a nonprompting access check on macOS.
/// Close the descriptor immediately. No entries or contents are read.
fn can_open_quietly(home: &std::path::Path) -> bool {
    use std::os::unix::fs::OpenOptionsExt;
    std::fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_DIRECTORY | libc::O_NOFOLLOW_ANY)
        .open(home.join(".Trash"))
        .is_ok()
}

/// Freeze the process's local scope before opening an index or starting a watcher.
pub fn configure_local_folders(enabled: bool) -> LocalSearchAccess {
    use std::{ffi::CString, os::raw::c_char};
    unsafe extern "C" {
        fn wx_is_login_home(path: *const c_char) -> bool;
        fn wx_personal_folder_status(path: *const c_char) -> std::ffi::c_int;
    }
    let home = std::env::home_dir().unwrap_or_default();
    let home = if home.is_absolute() {
        std::fs::canonicalize(&home).unwrap_or(home)
    } else { home };
    let home = fswalk::privacy::finder_path(&home).components().collect::<std::path::PathBuf>();
    let login_home = CString::new(home.as_os_str().as_encoded_bytes()).ok()
        .is_none_or(|path| unsafe { wx_is_login_home(path.as_ptr()) });
    let full_disk = enabled && login_home && home.is_absolute() && can_open_quietly(&home);
    let allowed = enabled && home.is_absolute() && (full_disk || !login_home);
    let mut local = Vec::new();
    let mut folders = std::collections::BTreeMap::new();
    for &name in fswalk::privacy::PERSONAL_FOLDERS {
        let path = home.join(name);
        let status = if !enabled {
            "off"
        } else if !allowed {
            "permission"
        } else {
            match CString::new(path.as_os_str().as_encoded_bytes()).ok()
                .map(|path| unsafe { wx_personal_folder_status(path.as_ptr()) })
            {
                Some(0) => {
                local.push(path);
                    "available"
                }
                Some(1) => "missing",
                Some(2) => "redirected",
                _ => "unreadable",
            }
        };
        folders.insert(name, status);
    }
    fswalk::privacy::configure(home, local, full_disk);
    let mode = if !enabled { "off" } else if allowed { "available" } else { "permission" };
    LocalSearchAccess { mode, folders }
}
