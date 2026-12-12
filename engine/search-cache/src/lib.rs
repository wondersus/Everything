#![feature(str_from_raw_parts)]
mod cache;
mod changes;
pub mod file_list;
mod file_nodes;
mod highlight;
mod mounts;
mod name_index;
mod name_map;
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
fn open_trash_directory(home: &std::path::Path) -> std::io::Result<()> {
    use std::os::unix::fs::OpenOptionsExt;
    std::fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_DIRECTORY | libc::O_NOFOLLOW_ANY)
        .open(home.join(".Trash"))
        .map(drop)
}

fn is_login_home(home: &std::path::Path) -> Option<bool> {
    use std::ffi::{CString, c_char};
    unsafe extern "C" {
        fn wx_is_login_home(path: *const c_char) -> std::ffi::c_int;
    }
    let path = CString::new(home.as_os_str().as_encoded_bytes()).ok()?;
    match unsafe { wx_is_login_home(path.as_ptr()) } {
        0 => Some(false),
        1 => Some(true),
        _ => None,
    }
}

/// Probe independently of indexing preferences and individual folder grants.
/// Only EPERM indicates a privacy denial. A missing or redirected Trash, or
/// ordinary Unix permission failure, cannot establish the Full Disk Access state.
pub fn full_disk_access_status() -> i32 {
    let home = local_home();
    if !home.is_absolute() || is_login_home(&home) != Some(true) {
        return -1;
    }
    match open_trash_directory(&home) {
        Ok(()) => 1,
        Err(e) if e.raw_os_error() == Some(libc::EPERM) => 0,
        Err(_) => -1,
    }
}

fn local_home() -> std::path::PathBuf {
    let home = std::env::home_dir().unwrap_or_default();
    let home = if home.is_absolute() {
        std::fs::canonicalize(&home).unwrap_or(home)
    } else {
        home
    };
    fswalk::privacy::finder_path(&home).components().collect()
}

fn personal_folder_status(path: &std::path::Path) -> i32 {
    unsafe extern "C" {
        fn wx_personal_folder_status(path: *const std::ffi::c_char) -> std::ffi::c_int;
    }
    std::ffi::CString::new(path.as_os_str().as_encoded_bytes())
        .map_or(3, |path| unsafe { wx_personal_folder_status(path.as_ptr()) })
}

fn open_personal_folder(folder: u8) -> Result<std::path::PathBuf, i32> {
    let home = local_home();
    let folder = fswalk::privacy::PERSONAL_FOLDERS.get(usize::from(folder))
        .filter(|_| home.is_absolute())
        .ok_or(3)?;
    let path = home.join(folder);
    match personal_folder_status(&path) {
        0 => Ok(path),
        status => Err(status),
    }
}

/// Called on a worker only in response to the user's explicit selection of a standard folder.
/// macOS may show its Files and Folders permission dialog for that folder.
pub fn request_personal_folder(folder: u8) -> i32 {
    open_personal_folder(folder).map_or_else(|status| status, |_| 0)
}

/// Apply the just-confirmed scope before reopening the saved local index.
pub fn activate_personal_folder(folder: u8) -> i32 {
    match open_personal_folder(folder) {
        Ok(path) => if fswalk::privacy::policy().allow_personal(path) { 0 } else { 3 },
        Err(status) => status,
    }
}

pub fn configure_local_folders(enabled: bool) -> LocalSearchAccess {
    configure_local_folders_with_grants(enabled, 0)
}

/// Set the process's initial scope before opening an index or starting a watcher.
pub fn configure_local_folders_with_grants(enabled: bool, grants: u8) -> LocalSearchAccess {
    let home = local_home();
    let login_home = is_login_home(&home);
    let full_disk = enabled && login_home == Some(true) && home.is_absolute() && open_trash_directory(&home).is_ok();
    let default_allowed = full_disk || login_home == Some(false);
    let mut local = Vec::new();
    let mut folders = std::collections::BTreeMap::new();
    for (index, &name) in fswalk::privacy::PERSONAL_FOLDERS.iter().enumerate() {
        let status = if !enabled {
            "off"
        } else if !home.is_absolute() || (!default_allowed && grants & (1 << index) == 0) {
            "permission"
        } else {
            let path = home.join(name);
            match personal_folder_status(&path) {
                0 => {
                    local.push(path);
                    "available"
                }
                1 => "missing",
                2 => "redirected",
                _ => "unreadable",
            }
        };
        folders.insert(name, status);
    }
    let mode = if !enabled {
        "off"
    } else if default_allowed || !local.is_empty() {
        "available"
    } else {
        "permission"
    };
    fswalk::privacy::configure(home, local, full_disk);
    LocalSearchAccess { mode, folders }
}
