//! FSEventStream checks the metadata of paths before delivering a callback.
//! A stream on "/" therefore touches excluded libraries even if Rust discards
//! their events. Compare allowed directories against the existing index instead.
use super::State;
use cap_std::fs::Dir;
use crossbeam_channel::{Receiver, Sender, TryRecvError};
use everything_mac_sdk::{EventFlag, EventWatcher, FsEvent, current_event_id};
use fswalk::{Exclusions, NodeFileType, WalkData};
use search_cache::{ScannedEvents, SlabNodeMetadataCompact};
use std::{
    collections::{HashMap, HashSet, VecDeque},
    ffi::OsStr,
    fs::{File, OpenOptions},
    io,
    os::{
        fd::{AsRawFd, FromRawFd, OwnedFd},
        unix::fs::{MetadataExt, OpenOptionsExt},
    },
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex, Weak,
        atomic::{AtomicBool, Ordering},
    },
    time::{Duration, Instant, UNIX_EPOCH},
};

#[cfg(test)]
mod visible_tests;

// Working sets get subsecond checks. The rest of a large disk is visited in
// bounded slices on a utility thread; name queries never wait on filesystem I/O.
const TICK: Duration = Duration::from_millis(180);
const SLICE: Duration = Duration::from_millis(16);
const HOT_INTERVAL: Duration = Duration::from_millis(850);
const ATTRIBUTE_INTERVAL: Duration = Duration::from_secs(35);
const MOUNT_INTERVAL: Duration = Duration::from_secs(2);
const MAX_VISIBLE: usize = 32;

/// One outstanding request, never a timer or a queue of past scroll positions.
/// The observer tests the flag before locking, and again between file reads.
#[derive(Default)]
pub(super) struct Viewport {
    pending: Option<(u64, std::ops::Range<usize>)>,
    resume: Option<(u64, usize, usize)>,
    ready: Arc<AtomicBool>,
}

impl Viewport {
    pub(super) fn request(&mut self, generation: u64, start: usize, count: usize, total: usize) {
        let end = start.saturating_add(count).min(total);
        // A new viewport always starts at the top, even if the user scrolls
        // back before the observer gets a chance to consume the previous hint.
        if let Some((g, first, next)) = self.resume
            && (generation != g || first != start || next >= end)
        {
            self.resume = None;
        }
        self.pending = (start < end).then_some((generation, start..end));
        self.ready.store(true, Ordering::Release);
    }

    // Tall windows rotate through all visible rows. Advance only on consumption.
    fn take(&mut self) -> Option<(u64, std::ops::Range<usize>)> {
        let (generation, view) = self.pending.take()?;
        let first = self.resume.map_or(view.start, |(_, _, next)| next);
        let end = first.saturating_add(MAX_VISIBLE).min(view.end);
        self.resume = (end < view.end).then_some((generation, view.start, end));
        Some((generation, first..end))
    }

    pub(super) fn clear(&mut self) {
        self.pending = None;
        self.resume = None;
        self.ready.store(true, Ordering::Release);
    }
}

pub(super) fn start(state: &State) -> EventWatcher {
    let root = state.root.clone();
    let owner = state.watch_owner.clone();
    let visible = Arc::clone(&state.viewport.ready);
    let ignores = state.cache.ignore_paths();
    let includes = state.cache.include_paths();
    let patterns = state.cache.exclusion_patterns().to_vec();
    let own = state.own_folders.clone();
    EventWatcher::scoped(move |send, stop| {
        unsafe { libc::pthread_set_qos_class_self_np(libc::qos_class_t::QOS_CLASS_UTILITY, 0) };
        let mut observer = Observer::new(owner, &root, &includes, own);
        let exclusions = Exclusions::compile(&root, &patterns).expect("index validated its rules");
        let mut hot_at = Instant::now();
        let mut volumes = search_cache::other_volumes(&root, &includes);
        let mut mounts_at = Instant::now();
        loop {
            if !matches!(stop.try_recv(), Err(TryRecvError::Empty)) {
                break;
            }
            let paths = observer.signals.changed();
            if mounts_at.elapsed() >= MOUNT_INTERVAL || paths.iter().any(|p| p == Path::new("/Volumes")) {
                volumes = search_cache::other_volumes(&root, &includes);
                mounts_at = Instant::now();
            }
            let rules =
                WalkData::new(&root, &ignores, &includes, false, || false).with_volumes(&volumes);
            if visible.load(Ordering::Acquire) {
                observer.check_visible(&visible, &rules, &exclusions, file_attributes);
            }
            let mut events = Vec::new();
            for path in paths {
                observer.stamps.remove(&path);
                observer.check(&path, &rules, &exclusions, &mut events);
            }
            if Instant::now() >= hot_at {
                for path in observer.hot.clone() {
                    observer.check(&path, &rules, &exclusions, &mut events);
                }
                hot_at = Instant::now() + HOT_INTERVAL;
            }
            let start = Instant::now();
            let count = observer.queue.len().min(96);
            for _ in 0..count {
                let Some(path) = observer.queue.pop_front() else {
                    break;
                };
                if observer.check(&path, &rules, &exclusions, &mut events) {
                    observer.queue.push_back(path);
                } else {
                    observer.scheduled.remove(&path);
                    observer.stamps.remove(&path);
                }
                if start.elapsed() >= SLICE || events.len() >= 512 {
                    break;
                }
            }
            if !events.is_empty() && !deliver(events, &send, &stop) {
                break;
            }
            if stop.recv_timeout(TICK) != Err(crossbeam_channel::RecvTimeoutError::Timeout) {
                break;
            }
        }
    })
}

fn deliver(mut events: Vec<FsEvent>, send: &Sender<Vec<FsEvent>>, stop: &Receiver<()>) -> bool {
    let id = current_event_id();
    for event in &mut events {
        event.id = id;
    }
    crossbeam_channel::select! {
        send(send, events) -> result => result.is_ok(),
        recv(stop) -> _ => false,
    }
}

struct Observer {
    owner: Weak<Mutex<State>>,
    signals: DirectorySignals,
    own: Vec<PathBuf>,
    hot: Vec<PathBuf>,
    queue: VecDeque<PathBuf>,
    scheduled: HashSet<PathBuf>,
    stamps: HashMap<PathBuf, ((u64, i64, i64), Instant)>,
}

impl Observer {
    fn new(owner: Weak<Mutex<State>>, root: &Path, includes: &[PathBuf], own: Vec<PathBuf>) -> Self {
        let mut hot = vec![root.to_owned()];
        if let Some(home) = std::env::home_dir()
            && home != root
            && home.starts_with(root)
            && !fswalk::privacy::policy().blocks(&home, root)
        {
            hot.push(home);
        }
        hot.extend(
            fswalk::privacy::policy().personal().chain(includes)
                .filter(|p| p.starts_with(root)).cloned(),
        );
        if root == Path::new("/") {
            hot.extend([PathBuf::from("/Users/Shared"), PathBuf::from("/Volumes")]);
        }
        hot.sort_unstable();
        hot.dedup();
        let queue = hot.iter().cloned().collect();
        let scheduled = hot.iter().cloned().collect();
        Self {
            owner,
            signals: DirectorySignals::new(),
            own,
            hot,
            queue,
            scheduled,
            stamps: HashMap::new(),
        }
    }

    // An in-place write doesn't change the containing directory's timestamp.
    // Check just the cached rows, not their siblings. All I/O is off-lock.
    fn check_visible<F: Fn() -> bool>(
        &self,
        ready: &Arc<AtomicBool>,
        rules: &WalkData<F>,
        exclusions: &Exclusions,
        mut read: impl FnMut(&Path) -> Option<SlabNodeMetadataCompact>,
    ) {
        let (generation, instance, rows) = {
            let Some(engine) = self.owner.upgrade() else { return };
            let Ok(mut state) = engine.try_lock() else { return };
            if !Arc::ptr_eq(ready, &state.viewport.ready) {
                return;
            }
            ready.store(false, Ordering::Release);
            let Some((generation, range)) = state.viewport.take() else { return };
            if generation != state.generation || state.watcher.is_none() || state.needs_rescan {
                return;
            }
            let State { cache, results, .. } = &mut *state;
            let Some(ids) = results.get(range) else { return };
            let rows: Vec<_> = cache
                .expand_cached_file_nodes(ids)
                .into_iter()
                .zip(ids)
                .filter_map(|(row, &id)| {
                    if !cache.is_in_scope(id) || row.metadata.as_ref()?.r#type() != NodeFileType::File {
                        return None;
                    }
                    Some((cache.node_identity(id)?, row))
                })
                .collect();
            (generation, cache.instance(), rows)
        };
        if rows.is_empty() || ready.load(Ordering::Acquire) {
            return;
        }
        // An explicitly included network mount can be in the index. Never
        // poll such a mount, even when the index root itself is on it.
        let local = (rules.root_path != Path::new("/") || !rules.include_paths.is_empty())
            .then(|| search_cache::other_volumes(Path::new("/"), &[]));
        let mut updates = Vec::new();
        for (identity, row) in rows {
            if ready.load(Ordering::Acquire) || self.owner.strong_count() == 0 {
                return;
            }
            let path = &row.path;
            if !path.is_absolute() || !path.starts_with(rules.root_path)
                || path.components().any(|c| c == std::path::Component::ParentDir)
                || fswalk::privacy::policy().blocks(path, rules.root_path)
                || fswalk::privacy::application(path)
                || self.own.iter().any(|p| p.starts_with(rules.root_path) && path.starts_with(p))
                || rules.ignores(path) || exclusions.is_excluded(path, false)
                || local.as_ref().is_some_and(|v| v.skipped().any(|p| path.starts_with(p)))
            {
                continue;
            }
            if let Some(current) = read(path)
                && current != row.metadata
            {
                updates.push((identity, row, current));
            }
        }
        if updates.is_empty() || ready.load(Ordering::Acquire) {
            return;
        }
        let event_id = current_event_id();
        let Some(engine) = self.owner.upgrade() else { return };
        let Ok(mut state) = engine.lock() else { return };
        if !Arc::ptr_eq(ready, &state.viewport.ready) || ready.load(Ordering::Acquire)
            || generation != state.generation || instance != state.cache.instance()
            || state.watcher.is_none() || state.needs_rescan
        {
            return;
        }
        // Drop late reads if an event or a newer metadata worker got there first.
        let mut events = Vec::new();
        let mut attributes = Vec::new();
        for (identity, old, current) in updates {
            if !state.cache.is_current(identity) {
                continue;
            }
            let now = state.cache.expand_cached_file_nodes(&[identity.index()]);
            if now[0].metadata != old.metadata || now[0].path != old.path {
                continue;
            }
            attributes.push((identity, current));
            events.push(FsEvent {
                path: old.path,
                flag: EventFlag::ItemIsFile | EventFlag::ItemModified,
                id: event_id,
            });
        }
        if !attributes.is_empty() {
            state.cache.apply_fs_events(ScannedEvents::attributes(attributes));
            state.dirty = true;
            state.processed_events += events.len() as u64;
            super::live::log_visible_events(&mut state.events, events.iter());
        }
    }

    fn check<F: Fn() -> bool>(
        &mut self,
        path: &Path,
        rules: &WalkData<F>,
        exclusions: &Exclusions,
        events: &mut Vec<FsEvent>,
    ) -> bool {
        if fswalk::privacy::application(path)
            || fswalk::privacy::policy().blocks(path, rules.root_path)
            || rules.ignores(path)
            || exclusions.is_excluded(path, true)
            || self.own.iter().any(|p| p == path)
        {
            return false;
        }
        // O_NOFOLLOW_ANY also covers an ancestor swapped for a link since it was
        // indexed. Child operations below are relative to this pinned directory.
        let file = match OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_DIRECTORY | libc::O_NOFOLLOW_ANY)
            .open(path)
        {
            Ok(file) => file,
            Err(e) => {
                return e.kind() != io::ErrorKind::NotFound
                    && e.raw_os_error() != Some(libc::ENOTDIR);
            }
        };
        let Ok(meta) = file.metadata() else {
            return true;
        };
        let personal = std::env::home_dir().is_some_and(|home| path.starts_with(home));
        if rules.root_path != Path::new("/") || personal
            || path.starts_with("/Volumes")
            || matches!(path.to_str(), Some("/Applications" | "/Users/Shared"))
            || self.hot.iter().any(|p| p == path)
        {
            self.signals.register(path, &meta);
        }
        let stamp = (meta.ino(), meta.mtime(), meta.mtime_nsec());
        if let Some((old, last)) = self.stamps.get(path)
            && *old == stamp
            && last.elapsed() < ATTRIBUTE_INTERVAL
        {
            return true;
        }

        let Some(mut known) = self
            .owner
            .upgrade()
            .and_then(|engine| engine.lock().ok()?.cache.indexed_children(path))
        else {
            return true;
        };
        let dir = Dir::from_std_file(file);
        let Ok(entries) = dir.entries() else {
            return true;
        };
        let mut changes = Vec::new();
        for entry in entries {
            let Ok(entry) = entry else { return true };
            let name = entry.file_name();
            let child = path.join(&name);
            let old = known.remove(name.to_string_lossy().as_ref());
            if fswalk::privacy::policy().blocks_entry(&child, rules.root_path)
                || rules.ignores(&child)
            {
                continue;
            }
            let Ok(kind) = entry.file_type() else {
                continue;
            };
            if exclusions.is_excluded(&child, kind.is_dir()) {
                continue;
            }
            let (node_type, flag) = if kind.is_dir() {
                if !fswalk::privacy::application(&child) && self.scheduled.insert(child.clone()) {
                    if self.hot.iter().any(|hot| hot == path)
                        && !name.as_encoded_bytes().starts_with(b".")
                    {
                        self.queue.push_front(child.clone());
                    } else {
                        self.queue.push_back(child.clone());
                    }
                }
                (NodeFileType::Dir, EventFlag::ItemIsDir)
            } else if kind.is_symlink() {
                (NodeFileType::Symlink, EventFlag::ItemIsSymlink)
            } else {
                (NodeFileType::File, EventFlag::ItemIsFile)
            };
            let change = match old {
                None => EventFlag::ItemCreated,
                Some(old) if old.is_some() && old.file_type_hint() != node_type => {
                    EventFlag::ItemRenamed
                }
                Some(old)
                    if old.as_ref().is_some_and(|m| {
                        !kind.is_dir() && differs(&dir, &name, m.size(), m.mtime().map(|v| v.get()))
                    }) =>
                {
                    EventFlag::ItemModified
                }
                _ => continue,
            };
            changes.push(FsEvent {
                path: child,
                flag: flag | change,
                id: 0,
            });
        }
        for (name, _) in known {
            changes.push(FsEvent {
                path: path.join(name),
                flag: EventFlag::ItemRemoved,
                id: 0,
            });
        }
        events.extend(changes);
        self.stamps.insert(path.to_owned(), (stamp, Instant::now()));
        true
    }
}

/// Pin the file itself without opening its contents. No ancestor or final
/// symlink may be followed, even if a directory was swapped after indexing.
fn file_attributes(path: &Path) -> Option<SlabNodeMetadataCompact> {
    let file = OpenOptions::new().read(true)
        .custom_flags(libc::O_EVTONLY | libc::O_NOFOLLOW_ANY | libc::O_NONBLOCK)
        .open(path).ok()?;
    let metadata = file.metadata().ok()?;
    metadata.is_file().then(|| SlabNodeMetadataCompact::some(metadata.into()))
}

fn differs(dir: &Dir, name: &OsStr, old_size: i64, old_time: Option<u32>) -> bool {
    let Ok(meta) = dir.symlink_metadata(name) else {
        return false;
    };
    let modified = meta
        .modified()
        .ok()
        .and_then(|v| v.into_std().duration_since(UNIX_EPOCH).ok())
        .and_then(|v| u32::try_from(v.as_secs()).ok());
    meta.len() as i64 != old_size || modified != old_time
}

/// Per-directory vnode notifications do not resolve descendant paths. Use a
/// bounded share of the process file descriptors and periodically reconcile the
/// remaining directories. A renamed descriptor is retired without reading it.
struct DirectorySignals {
    queue: Option<OwnedFd>,
    limit: usize,
    paths: HashSet<PathBuf>,
    descriptors: HashMap<i32, (PathBuf, File)>,
}

impl DirectorySignals {
    fn new() -> Self {
        let fd = unsafe { libc::kqueue() };
        let queue = (fd >= 0).then(|| unsafe { OwnedFd::from_raw_fd(fd) });
        let mut limits = libc::rlimit {
            rlim_cur: 0,
            rlim_max: 0,
        };
        unsafe { libc::getrlimit(libc::RLIMIT_NOFILE, &mut limits) };
        Self {
            queue,
            limit: (limits.rlim_cur / 4).min(1024) as usize,
            paths: HashSet::new(),
            descriptors: HashMap::new(),
        }
    }

    fn register(&mut self, path: &Path, meta: &std::fs::Metadata) {
        if self.paths.len() >= self.limit || self.paths.contains(path) {
            return;
        }
        let Some(queue) = &self.queue else { return };
        // An event-only descriptor does not prevent the containing volume from ejecting.
        let Ok(file) = OpenOptions::new().read(true)
            .custom_flags(libc::O_EVTONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW_ANY)
            .open(path)
        else { return };
        if !file.metadata().is_ok_and(|v| (v.dev(), v.ino()) == (meta.dev(), meta.ino())) {
            return;
        }
        let fd = file.as_raw_fd();
        let change = libc::kevent {
            ident: fd as usize,
            filter: libc::EVFILT_VNODE,
            flags: libc::EV_ADD | libc::EV_CLEAR,
            fflags: libc::NOTE_WRITE
                | libc::NOTE_DELETE
                | libc::NOTE_RENAME
                | libc::NOTE_REVOKE
                | libc::NOTE_ATTRIB,
            data: 0,
            udata: std::ptr::null_mut(),
        };
        let result = unsafe {
            libc::kevent(
                queue.as_raw_fd(),
                &change,
                1,
                std::ptr::null_mut(),
                0,
                std::ptr::null(),
            )
        };
        if result == 0 {
            self.paths.insert(path.to_owned());
            self.descriptors.insert(fd, (path.to_owned(), file));
        }
    }

    fn changed(&mut self) -> Vec<PathBuf> {
        let Some(queue) = &self.queue else {
            return Vec::new();
        };
        let mut batch: [libc::kevent; 48] = unsafe { std::mem::zeroed() };
        let timeout = libc::timespec {
            tv_sec: 0,
            tv_nsec: 0,
        };
        let count = unsafe {
            libc::kevent(
                queue.as_raw_fd(),
                std::ptr::null(),
                0,
                batch.as_mut_ptr(),
                batch.len() as i32,
                &timeout,
            )
        };
        let mut changed = Vec::new();
        for event in &batch[..count.max(0) as usize] {
            let fd = event.ident as i32;
            if let Some((path, _)) = self.descriptors.get(&fd) {
                changed.push(path.clone());
                if event.fflags & (libc::NOTE_DELETE | libc::NOTE_RENAME | libc::NOTE_REVOKE) != 0 {
                    self.paths.remove(path);
                    self.descriptors.remove(&fd);
                }
            }
        }
        changed
    }
}
