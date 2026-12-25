//! Filesystem boundaries shared by walking, snapshot migration and FSEvents.
//! Classification uses names only. In particular it never probes a private directory.
use std::{
    borrow::Cow,
    ffi::OsStr,
    io,
    path::{Component, Path, PathBuf},
    sync::{LazyLock, OnceLock},
};

const HOME_PRIVATE: &[&str] = &[
    "Library",
    ".Trash",
    "iCloud Drive",
    "iCloudDrive",
];
const VOLUME_PRIVATE: &[&str] = &[
    ".Spotlight-V100",
    ".fseventsd",
    ".DocumentRevisions-V100",
    ".TemporaryItems",
    ".Trashes",
    "Backups.backupdb",
];
// The position is also the Swift/C grant bit. Append new locations after existing ones.
pub const PERSONAL_FOLDERS: &[&str] =
    &["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"];
const _: () = assert!(PERSONAL_FOLDERS.len() <= u8::BITS as usize);

// Database packages can live anywhere. Loose media, artwork and caches managed by
// these apps can also live alongside their databases at the default locations.
const MANAGED_MEDIA: &[(&str, &[&str])] = &[
    ("Music", &["Music", "iTunes"]),
    ("Movies", &["TV", "iMovie Events", "iMovie Projects"]),
    ("Pictures", &["Photo Booth Library", "iPhoto Library", "Aperture Library"]),
];
const LIBRARIES: &[&str] = &[
    "photoslibrary",
    "photolibrary",
    "photoboothlibrary",
    "aplibrary",
    "musiclibrary",
    "ituneslibrary",
    "tvlibrary",
    "imovielibrary",
    "fcpbundle",
    "itl",
    "migratedphotolibrary",
    "icloud",
];
const SYSTEM_PRIVATE: &[&str] = &[
    "/System/Volumes/Data",
    "/Network",
    "/net",
    "/home",
    "/private/var/db",
    "/private/var/root",
    "/private/var/protected",
    "/private/var/containers",
    "/Library/Application Support/com.apple.TCC",
];
const TEMP_TREE: &str = "/private/var/folders";
const BOOT_DATA: &str = "/System/Volumes/Data";

// The system's firmlink table lists the writable directories also visible from
// Finder's startup disk. Data-only paths have no equivalent at "/".
static DATA_ALIASES: LazyLock<Vec<(PathBuf, PathBuf)>> = LazyLock::new(|| {
    let table = std::fs::read_to_string("/usr/share/firmlinks").unwrap_or_default();
    table.lines().filter_map(|line| {
        let (finder, data) = line.split_once('\t')?;
        let finder = PathBuf::from(finder);
        let data = Path::new(BOOT_DATA).join(data);
        finder.is_absolute().then_some((data, finder))
    }).collect()
});

/// Convert the system's alternate spellings without opening the query target.
pub fn finder_path(path: &Path) -> Cow<'_, Path> {
    if path.starts_with(BOOT_DATA) {
        for (data, finder) in DATA_ALIASES.iter() {
            if let Ok(suffix) = path.strip_prefix(data) {
                return Cow::Owned(finder.join(suffix));
            }
        }
    }
    for dir in ["/tmp", "/var", "/etc"] {
        if let Ok(suffix) = path.strip_prefix(dir) {
            return Cow::Owned(Path::new("/private").join(&dir[1..]).join(suffix));
        }
    }
    Cow::Borrowed(path)
}

pub struct Privacy {
    home: PathBuf,
    personal: [OnceLock<PathBuf>; PERSONAL_FOLDERS.len()],
    local_volumes: bool,
}

static POLICY: OnceLock<Privacy> = OnceLock::new();

pub fn policy() -> &'static Privacy {
    POLICY.get_or_init(|| Privacy::new(std::env::home_dir().unwrap_or_default(), Vec::new(), false))
}

/// Set the account and initial scope before any index or watcher starts.
pub fn configure(home: PathBuf, personal: Vec<PathBuf>, local_volumes: bool) {
    let _ = POLICY.set(Privacy::new(home, personal, local_volumes));
}

fn same(a: &OsStr, b: &str) -> bool {
    a.as_encoded_bytes().eq_ignore_ascii_case(b.as_bytes())
}

fn below(path: &Path, base: &Path) -> bool {
    let bytes = path.as_os_str().as_encoded_bytes();
    let prefix = base.as_os_str().as_encoded_bytes();
    !prefix.is_empty()
        && bytes
            .get(..prefix.len())
            .is_some_and(|v| v.eq_ignore_ascii_case(prefix))
        && matches!(bytes.get(prefix.len()), None | Some(b'/'))
}

fn library(name: &OsStr) -> bool {
    Path::new(name)
        .extension()
        .is_some_and(|ext| LIBRARIES.iter().any(|item| same(ext, item)))
}

/// Bundles appear once in search results. Nothing inside is an indexable path.
pub fn application(path: &Path) -> bool {
    path.extension().is_some_and(|ext| same(ext, "app"))
}

fn mounted_home(path: &Path) -> bool {
    path.file_name().is_some_and(|name| !same(name, "Shared"))
        && path.parent().is_some_and(|users| {
            users.file_name().is_some_and(|name| same(name, "Users"))
                && users.parent().and_then(Path::parent)
                    .is_some_and(|parent| same(parent.as_os_str(), "/Volumes"))
        })
}

impl Privacy {
    fn new(home: PathBuf, personal: Vec<PathBuf>, local_volumes: bool) -> Self {
        let policy = Self { home, personal: Default::default(), local_volumes };
        for path in personal {
            policy.allow_personal(path);
        }
        policy
    }

    pub fn personal(&self) -> impl Iterator<Item = &PathBuf> {
        self.personal.iter().filter_map(OnceLock::get)
    }

    /// A live app may add one standard folder after macOS grants access.
    pub fn allow_personal(&self, path: PathBuf) -> bool {
        if !self.home.is_absolute() || path.parent() != Some(self.home.as_path()) {
            return false;
        }
        let Some(slot) = path.file_name().and_then(|name| {
            PERSONAL_FOLDERS.iter().position(|folder| same(name, folder))
        }) else { return false };
        self.personal[slot].get_or_init(|| path);
        true
    }

    pub fn local_volumes(&self) -> bool {
        self.local_volumes
    }

    pub fn needs_volume_access(&self, path: &Path, root: &Path, includes: &[PathBuf]) -> bool {
        let volumes = Path::new("/Volumes");
        !self.local_volumes && root == Path::new("/") && path != volumes && path.starts_with(volumes)
            && !includes.iter().any(|include| include.starts_with(volumes)
                && (path.starts_with(include) || include.starts_with(path)))
    }

    fn account_home(&self, path: &Path) -> bool {
        path.as_os_str().as_encoded_bytes().eq_ignore_ascii_case(self.home.as_os_str().as_encoded_bytes())
            || (path.file_name().is_some_and(|name| !same(name, "Shared"))
                && path.parent().is_some_and(|parent| same(parent.as_os_str(), "/Users")))
    }

    fn home_boundary(&self, path: &Path, name: &OsStr) -> bool {
        let private = HOME_PRIVATE.iter().any(|s| same(name, s));
        let personal = PERSONAL_FOLDERS.iter().any(|s| same(name, s));
        // Avoid parsing parents on the hot path for ordinary names.
        let managed = MANAGED_MEDIA.iter().find(|(_, names)| names.iter().any(|n| same(name, n)));
        if !private && !personal && managed.is_none() { return false; }
        let Some(parent) = path.parent() else {
            return false;
        };
        if let Some((folder, _)) = managed
            && parent.file_name().is_some_and(|n| same(n, folder))
            && parent.parent().is_some_and(|home| self.account_home(home) || mounted_home(home))
        {
            return true;
        }
        (private && (self.account_home(parent) || mounted_home(parent)))
            || (personal && self.account_home(parent) && !self.personal().any(|allowed| below(path, allowed)))
    }

    /// A parent has already been admitted during traversal. Only check the entry itself.
    pub fn blocks_entry(&self, path: &Path, root: &Path) -> bool {
        let Some(name) = path.file_name() else {
            return false;
        };
        library(name)
            || VOLUME_PRIVATE.iter().any(|n| same(name, n))
            || self.home_boundary(path, name)
            || SYSTEM_PRIVATE.iter().any(|p| same(path.as_os_str(), p))
            || (same(path.as_os_str(), TEMP_TREE) && !below(root, Path::new(TEMP_TREE)))
    }

    /// For an event, saved selection, or explicitly supplied root all ancestors matter.
    pub fn blocks(&self, path: &Path, root: &Path) -> bool {
        path.ancestors().enumerate().any(|(depth, p)| {
            (depth != 0 && application(p)) || self.blocks_entry(p, root)
        })
    }
}

/// Resolve an explicit scope one component at a time. A redirected folder is
/// classified before looking up any component inside its destination.
pub fn resolve_scope(path: &Path) -> io::Result<PathBuf> {
    let expanded = path.strip_prefix("~").ok()
        .and_then(|suffix| std::env::home_dir().map(|home| home.join(suffix)));
    let path = std::path::absolute(expanded.as_deref().unwrap_or(path))?;
    let mut pending = finder_path(&path).into_owned();
    for _ in 0..40 {
        if application(&pending) || policy().blocks(&pending, &pending) {
            return Err(io::Error::new(
                io::ErrorKind::PermissionDenied,
                "此目录属于已排除的隐私范围",
            ));
        }
        let mut resolved = PathBuf::new();
        let mut parts = pending.components();
        let mut redirect = None;
        while let Some(part) = parts.next() {
            match part {
                Component::ParentDir => {
                    resolved.pop();
                    continue;
                }
                Component::CurDir => continue,
                _ => resolved.push(part.as_os_str()),
            }
            if application(&resolved) || policy().blocks_entry(&resolved, &pending) {
                return Err(io::Error::new(
                    io::ErrorKind::PermissionDenied,
                    "此目录属于已排除的隐私范围",
                ));
            }
            if std::fs::symlink_metadata(&resolved)?.is_symlink() {
                let target = std::fs::read_link(&resolved)?;
                resolved.pop();
                redirect = Some(resolved.join(target).join(parts.as_path()));
                break;
            }
        }
        match redirect {
            Some(path) => pending = finder_path(&path).into_owned(),
            None => return Ok(resolved),
        }
    }
    Err(io::Error::new(
        io::ErrorKind::InvalidInput,
        "目录中的符号链接过多",
    ))
}

/// An explicitly chosen root must be readable. Keep the previous snapshot when
/// the requested root cannot be opened.
pub fn scan_root(path: &Path) -> io::Result<PathBuf> {
    let path = resolve_scope(path)?;
    let _ = std::fs::read_dir(&path)
        .map_err(|error| io::Error::new(error.kind(), format!("无法读取索引根「{}」：{error}", path.display())))?;
    Ok(path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_exclude_home_libraries_personal_folders_and_elsewhere_packages() {
        let privacy = Privacy::new("/Users/example".into(), vec![], false);
        let root = Path::new("/");
        for path in [
            "/Users/example/Documents/draft",
            "/users/EXAMPLE/dEsKtOp/note",
            "/Users/guest/Downloads/file",
            "/Users/example/Music/Track",
            "/Users/example/Pictures/Old",
            "/Users/example/Movies/Clip",
            "/Users/example/Library/Mobile Documents/example",
            "/Users/example/Library/CloudStorage/provider",
            "/Users/example/Library/Containers/com.apple.mail",
            "/Users/example/.Trash/note",
            "/Volumes/Other/Family.PHOTOSLIBRARY/file",
            "/Volumes/Other/Users/example/Library/Mobile Documents/a.txt",
            "/Volumes/Other/.Trashes/project/a.txt",
            "/Users/Shared/Old.musiclibrary/db",
            "/System/Volumes/Data/Users/example/project",
        ] {
            assert!(privacy.blocks(Path::new(path), root), "{path}");
        }
        for path in [
            "/Applications/Music.app",
            "/Users/example/MusicProjects/song.wav",
            "/Users/Shared/Documents/file",
            "/Users/example/projects/Documents/file",
            "/Users/example/projects/Pictures/photo.jpg",
            "/Volumes/Other/Users/example/Documents/project.txt",
            "/Volumes/Other/Projects/Users/example/Music/track.wav",
        ] {
            assert!(!privacy.blocks(Path::new(path), root), "{path}");
        }
    }

    #[test]
    fn only_confirmed_local_folders_under_the_current_home_are_enabled() {
        let privacy = Privacy::new("/custom/home".into(), vec!["/custom/home/Documents".into()], false);
        let root = Path::new("/");
        assert!(!privacy.blocks(Path::new("/custom/home/Documents/note"), root));
        for path in [
            "/custom/home/Downloads/note",
            "/custom/home/Library/CloudStorage/item",
            "/custom/home/Documents/Album.photoslibrary/item",
            "/Users/other/Documents/x",
        ] {
            assert!(privacy.blocks(Path::new(path), root));
        }
    }

    #[test]
    fn media_grants_open_ordinary_files_and_leave_managed_stores_private() {
        let home = Path::new("/Users/example");
        let policy = Privacy::new(home.to_owned(), vec![], true);
        let root = Path::new("/");
        assert_eq!(PERSONAL_FOLDERS, ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]);
        assert!(!policy.allow_personal(home.join("Library")));
        assert!(!policy.allow_personal("/Users/guest/Music".into()));
        for (folder, file) in [
            ("Movies", "TV shows/episode.mov"),
            ("Music", "Recordings/Music/song.m4a"),
            ("Pictures", "Photo Booth Library export/photo.png"),
        ] {
            let path = home.join(folder).join(file);
            assert!(policy.blocks(&path, root));
            assert!(policy.allow_personal(home.join(folder)));
            assert!(!policy.blocks(&path, root));
        }
        for protected in [
            "Music/Music/Media/session.m4a", "mUsIc/iTUNES/iTunes Media/track.mp3",
            "Movies/TV/Media/video.mp4", "Movies/iMovie Events/Old/event.mov",
            "Movies/iMovie Projects/Project/movie.mov", "Pictures/Photo Booth Library/photo",
            "Pictures/iPhoto Library/Masters/image", "Pictures/Aperture Library/Old/image",
            "Pictures/Family.photoslibrary/originals/photo", "Pictures/Booth.photoboothlibrary/pic",
            "Pictures/Archive.icloud", "Projects/Old.TVLibrary/copy",
            "Projects/Family.musiclibrary/track", "Music/Backup.ituneslibrary/track",
            "Applications/Editor.app/Contents/MacOS/Editor",
        ] {
            assert!(policy.blocks(&home.join(protected), root), "{protected}");
            assert!(policy.blocks(&Path::new("/Volumes/Backup/Users/old").join(protected), root), "{protected}");
        }
        for visible in [
            "/Users/example/Applications/Utilities/Editor.app", "/Applications/Editor.APP",
            "/Volumes/Backup/Users/old/Pictures/Export/photo.png",
            "/Users/example/Projects/Music/Music/score.xml",
            "/Users/example/Projects/Movies/TV/clip.mov",
            "/Users/Shared/Music/Music/test.wav",
        ] {
            assert!(!policy.blocks(Path::new(visible), root), "{visible}");
        }
        assert!(policy.blocks(Path::new("/Applications/Editor.APP/Contents"), root));
        assert!(policy.blocks(Path::new("/Users/guest/Movies/recording.mov"), root));
    }

    #[test]
    fn scope_links_are_checked_before_accessing_their_target() {
        let tmp = tempdir::TempDir::new("privacy-link").unwrap();
        let link = tmp.path().join("alias");
        std::os::unix::fs::symlink("/Users/privacy-test/Music/missing", &link).unwrap();
        assert_eq!(
            resolve_scope(&link.join("track")).unwrap_err().kind(),
            io::ErrorKind::PermissionDenied
        );
        let child = tmp.path().join("ordinary");
        std::fs::create_dir(&child).unwrap();
        assert!(resolve_scope(&child).is_ok());
        let bundle = tmp.path().join("Demo.app");
        std::fs::create_dir(&bundle).unwrap();
        assert_eq!(scan_root(&bundle).unwrap_err().kind(), io::ErrorKind::PermissionDenied);
        let alias = tmp.path().join("bundle-alias");
        std::os::unix::fs::symlink(&bundle, &alias).unwrap();
        assert_eq!(resolve_scope(&alias.join("Contents")).unwrap_err().kind(), io::ErrorKind::PermissionDenied);
    }
}
