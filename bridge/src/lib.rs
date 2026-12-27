//! Everything native engine ABI. The header is in Sources/CNative/include.
pub mod cli;
mod export;
mod ipc;
mod live;
mod logging;
mod metadata;
pub mod profile;
mod private_watch;
mod sort;

pub use ipc::{cn_ipc_bind, cn_ipc_start};
pub use live::{cn_checkpoint, cn_poll, cn_scan, cn_scan_request_new, cn_watch};

use search_cache::{FUZZY, SearchCache, SearchOptions, SlabIndex, read_cache_with_format};
use search_cancel::CancellationToken;
use serde::Serialize;
use serde_json::{Number, Value, json};
use std::{
    ffi::{CStr, c_char},
    panic::{AssertUnwindSafe, catch_unwind},
    path::Path,
    ptr,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicUsize},
    },
    time::Instant,
};

static STOP: AtomicBool = AtomicBool::new(false);
const MAX_PAGE: usize = 256;

/// Entry point for the bundled CLI, which shares this engine image with the app.
#[unsafe(no_mangle)]
pub extern "C" fn cn_cli_main() -> i32 {
    catch_unwind(cli::run_cli).unwrap_or(101)
}

pub struct Engine(Arc<Mutex<State>>);

struct LiteralSearch {
    query: String,
    flags: u8,
    case_sensitive: bool,
    sort_key: Option<sort::SortKeyPayload>,
    category: String,
    revision: (u64, u64),
}

struct State {
    cache: SearchCache,
    results: Vec<SlabIndex>,
    last_literal: Option<LiteralSearch>,
    // Small, already-ranked prefixes and the other mode of the current edit.
    prefixes: Vec<(String, u8, Vec<SlabIndex>)>,
    omissions: Vec<std::path::PathBuf>,
    generation: u64,
    root: std::path::PathBuf,
    watcher: Option<everything_mac_sdk::EventWatcher>,
    watch_owner: std::sync::Weak<Mutex<State>>,
    event_root: std::path::PathBuf,
    needs_rescan: bool,
    checkpoint: Option<std::path::PathBuf>,
    /// The checkpoint's folder as given and as FSEvents reports it, resolved; events
    /// for its files are the app's own writes. See `live::own_folders`.
    own_folders: Vec<std::path::PathBuf>,
    /// The saved index this state was opened from, unchanged until `dirty` is set.
    loaded_from: Option<std::path::PathBuf>,
    /// Indexed data changed since the index was opened or last saved.
    dirty: bool,
    /// Only the FSEvents position advanced; saved when quitting or switching indexes.
    events_dirty: bool,
    /// The newest events, newest first, for the Events tab.
    events: std::collections::VecDeque<live::LoggedEvent>,
    processed_events: u64,
    sort: Option<sort::SortStatePayload>,
    /// Selected nodes, comparable only while `selection_instance` is the cache's.
    selection: Vec<search_cache::NodeIdentity>,
    selection_instance: u64,
    /// Paths of small selections, or empty; see `live::PATH_FALLBACK_LIMIT`.
    selection_paths: Vec<std::path::PathBuf>,
    selection_positions: Vec<usize>,
    selection_generation: Option<u64>,
    metadata: metadata::Indexing,
    /// Newly accessible locations. The front remains here until its walk has
    /// been fully merged; checkpointing partway leaves it uncovered on disk.
    scope_paths: std::collections::VecDeque<std::path::PathBuf>,
    scope_unavailable: bool,
    /// Folders an event batch changed, being walked without the engine lock.
    walk: Option<live::PendingWalk>,
    /// What that walk found, being applied over several polls.
    applying: Option<search_cache::PendingChanges>,
    /// Walks that stopped reading, whose folders are walked again once they return;
    /// see `live::set_aside`.
    stalled: Vec<live::PendingWalk>,
    /// Earliest durable event cursor before any unresolved stalled walk; saved
    /// checkpoints stay behind this position until every stalled batch finishes
    /// retrying and applying.
    stalled_from: Option<u64>,
    /// Whether the active `walk`/`applying` is a retry scheduled by `live::walk_again`.
    retrying_stalled: bool,
    /// Paths `cn_remove_paths` removed during that walk or before it was applied,
    /// removed again after it.
    removed_during_walk: Vec<std::path::PathBuf>,
    /// Remove items on other volumes on the next poll; see `cn_watch`.
    prune_volumes: bool,
    /// The event a replay of dropped events started after, and how many replays ran
    /// since the history last finished replaying; see `live::replay_dropped`.
    replay_from: Option<u64>,
    replays: u32,
}
impl State {
    /// Sort orders are built on first use, so opening skips columns never sorted.
    fn new(cache: SearchCache, root: std::path::PathBuf) -> Self {
        Self {
            cache,
            root: root.clone(),
            event_root: root,
            watch_owner: std::sync::Weak::new(),
            results: vec![],
            last_literal: None,
            prefixes: vec![],
            omissions: vec![],
            generation: 0,
            watcher: None,
            needs_rescan: false,
            checkpoint: None,
            own_folders: vec![],
            loaded_from: None,
            dirty: true,
            events_dirty: false,
            events: Default::default(),
            processed_events: 0,
            sort: None,
            selection: vec![],
            selection_instance: 0,
            selection_paths: vec![],
            selection_positions: vec![],
            selection_generation: None,
            metadata: Default::default(),
            scope_paths: Default::default(),
            scope_unavailable: false,
            walk: None,
            applying: None,
            stalled: vec![],
            stalled_from: None,
            retrying_stalled: false,
            removed_during_walk: vec![],
            prune_volumes: false,
            replay_from: None,
            replays: 0,
        }
    }
}
pub struct Request(CancellationToken, Arc<AtomicUsize>);

/// UTF-8 JSON owned by Rust; release exactly once with cn_buffer_free.
#[repr(C)]
pub struct Buffer {
    pub data: *mut u8,
    pub len: usize,
}

#[unsafe(no_mangle)]
pub extern "C" fn cn_default_profile(support: *const c_char) -> Buffer {
    guarded(|| Ok(json!({"status": "ok", "root": profile::default_directory(Path::new(&unsafe { text(support)? }))})))
}

fn buffer_bytes(bytes: Vec<u8>) -> Buffer {
    let bytes = bytes.into_boxed_slice();
    let len = bytes.len();
    Buffer {
        data: Box::into_raw(bytes).cast::<u8>(),
        len,
    }
}

fn buffer(value: Value) -> Buffer {
    buffer_bytes(value.to_string().into_bytes())
}

fn guarded(f: impl FnOnce() -> Result<Value, String>) -> Buffer {
    guarded_with(f, buffer)
}

fn guarded_with<T>(f: impl FnOnce() -> Result<T, String>, encode: impl FnOnce(T) -> Buffer) -> Buffer {
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(value)) => encode(value),
        Ok(Err(error)) => buffer(json!({"status":"error", "error":error})),
        Err(payload) => buffer(json!({"status":"error", "error":format!(
            "Rust panicked ({}); reopen the index to reset the engine.",
            panic_message(&*payload)
        )})),
    }
}

/// The message a panic was raised with, for reports that would otherwise only
/// say that something panicked.
fn panic_message(payload: &(dyn std::any::Any + Send)) -> &str {
    payload
        .downcast_ref::<&str>()
        .copied()
        .or_else(|| payload.downcast_ref::<String>().map(String::as_str))
        .unwrap_or("no message")
}

unsafe fn text(pointer: *const c_char) -> Result<String, String> {
    if pointer.is_null() {
        return Err("Missing string argument".into());
    }
    unsafe { CStr::from_ptr(pointer) }
        .to_str()
        .map(str::to_owned)
        .map_err(|e| e.to_string())
}

/// # Safety
/// `path` must be a valid NUL-terminated UTF-8 string, and `out` writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_engine_open(path: *const c_char, out: *mut *mut Engine) -> Buffer {
    unsafe { cn_engine_open_scoped(path, false, out) }
}

/// # Safety
/// Same handle and string requirements as cn_engine_open.
/// For a live profile, incorporate newly authorized standard folders before its first query.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_engine_open_scoped(
    path: *const c_char,
    update_personal_scope: bool,
    out: *mut *mut Engine,
) -> Buffer {
    guarded(|| {
        if out.is_null() {
            return Err("Missing engine output".into());
        }
        unsafe {
            *out = ptr::null_mut();
        }
        let path = unsafe { text(path)? };
        let started = Instant::now();
        if Path::new(&path)
            .extension()
            .is_some_and(|e| e.eq_ignore_ascii_case("efu"))
        {
            let cache =
                SearchCache::open_catalog(Path::new(&path), &STOP).map_err(|e| format!("{e:#}"))?;
            let total = cache.get_total_files();
            let state = State::new(cache, path.clone().into());
            unsafe {
                *out = Box::into_raw(Box::new(Engine(Arc::new(Mutex::new(state)))));
            }
            return Ok(
                json!({"status":"ok","total":total,"root":path,"load_ms":started.elapsed().as_secs_f64()*1000.0}),
            );
        }
        let (storage, legacy) =
            read_cache_with_format(Path::new(&path)).map_err(|e| format!("{e:#}"))?;
        let root = storage.path.clone();
        let ignores = storage.ignore_paths.clone();
        let includes = storage.include_paths.clone();
        let patterns = storage.exclusion_patterns.clone();
        let (mut cache, scope_changed) = SearchCache::restore_snapshot(storage, &STOP);
        let pending = cache.missing_local_scope();
        let mut privacy_expanded = !pending.is_empty();
        let mut scope_paths = std::collections::VecDeque::new();
        let mut added = false;
        // A newly accessible scan root itself still requires full root semantics.
        if update_personal_scope && privacy_expanded && !pending.iter().any(|p| root.starts_with(p)) {
            if pending.len() == 1 && !fswalk::privacy::policy().local_volumes() {
                added = cache.add_local_folder(pending.into_iter().next().expect("one folder"));
                privacy_expanded = !added;
            } else {
                scope_paths = pending.into();
                privacy_expanded = false;
            }
        }
        let scope_updating = !scope_paths.is_empty();
        let total = cache.get_total_files();
        let mut state = State::new(cache, root.clone());
        // Checkpointing an unchanged index would rewrite the same file; legacy
        // formats are still upgraded by the next checkpoint.
        state.dirty = legacy || scope_changed || added;
        state.scope_paths = scope_paths;
        state.loaded_from = Some(path.into());
        let engine = Box::new(Engine(Arc::new(Mutex::new(state))));
        unsafe {
            *out = Box::into_raw(engine);
        }
        Ok(
            json!({"status":"ok", "total":total, "root":root, "ignores":ignores, "includes":includes, "exclusion_patterns":patterns, "privacy_expanded":privacy_expanded, "scope_updating":scope_updating, "load_ms":started.elapsed().as_secs_f64()*1000.0}),
        )
    })
}

/// # Safety
/// Engine must be live and no calls may be in flight. Null is permitted.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_engine_close(engine: *mut Engine) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !engine.is_null() {
            unsafe {
                drop(Box::from_raw(engine));
            }
        }
    }));
}

/// Allocate before enqueueing a search; immediately cancels older requests.
#[unsafe(no_mangle)]
pub extern "C" fn cn_request_new() -> *mut Request {
    Box::into_raw(Box::new(Request(
        CancellationToken::new_search(),
        Arc::default(),
    )))
}

#[unsafe(no_mangle)]
pub extern "C" fn cn_cancel() {
    let _ = CancellationToken::new_search();
}

/// # Safety
/// Request must be live and unused by any in-flight call. Null is permitted.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_request_free(request: *mut Request) {
    if !request.is_null() {
        unsafe {
            drop(Box::from_raw(request));
        }
    }
}

/// # Safety
/// Handles must be live; strings must be valid NUL-terminated UTF-8.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_search(
    engine: *mut Engine,
    request: *const Request,
    generation: u64,
    query: *const c_char,
    directory: *const c_char,
    case_sensitive: bool,
) -> Buffer {
    unsafe {
        cn_search_ex(
            engine,
            request,
            generation,
            query,
            directory,
            case_sensitive,
            0,
            c"".as_ptr(),
        )
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_search_ex(
    engine: *mut Engine,
    request: *const Request,
    generation: u64,
    query: *const c_char,
    directory: *const c_char,
    case_sensitive: bool,
    flags: u8,
    category: *const c_char,
) -> Buffer {
    guarded(|| {
        let engine = unsafe { engine.as_ref() }.ok_or("No index loaded")?;
        let token = unsafe { request.as_ref() }.ok_or("No request")?.0;
        let query = unsafe { text(query)? };
        let directory = unsafe { text(directory)? };
        let category = unsafe { text(category)? };
        let mut state = engine
            .0
            .lock()
            .map_err(|_| "Engine faulted; reopen index")?;
        if token.is_cancelled().is_none() {
            return Ok(json!({"status":"cancelled"}));
        }
        let sort_key = state.sort.map(|sort| sort.key);
        let sort = state.sort.and_then(|sort| {
            Some((
                sort.key.column()?,
                matches!(sort.direction, sort::SortDirectionPayload::Desc),
            ))
        });
        let options = SearchOptions {
            case_insensitive: !case_sensitive,
        };
        let started = Instant::now();
        let literal = sort.is_none()
            && matches!(flags, 0 | FUZZY)
            && (category.is_empty() || category == "folder:" || SearchCache::is_extension_category(&category))
            && directory.is_empty()
            && SearchCache::can_refine_name(&query);
        let same_scope = literal
            && state.generation != 0
            && state.last_literal.as_ref().is_some_and(|previous| {
                previous.case_sensitive == case_sensitive
                    && previous.sort_key == sort_key
                    && previous.category == category
                    && previous.revision == state.cache.name_revision()
            });
        let extending = same_scope && state.last_literal.as_ref().is_some_and(|previous| {
            flags == previous.flags && query.len() > previous.query.len() && query.starts_with(&previous.query)
        });
        let switching = same_scope && state.last_literal.as_ref().is_some_and(|previous| {
            flags != previous.flags && query == previous.query
        });
        let fuzzy_terms = if flags & FUZZY == 0 { vec![] }
            else if literal { vec![query.clone()] }
            else { search_cache::fuzzy_terms(&query) };
        let literal_highlights = || {
            if flags == FUZZY { vec![] } else { vec![query.to_ascii_lowercase()] }
        };
        let refine = extending && state.results.len() <= state.cache.get_total_files() / 8;
        // Each saved prefix is already filtered and ranked for that exact text.
        // Only move its buffer once we can publish the new generation.
        if same_scope && let Some(i) = state.prefixes.iter()
            .position(|(text, mode, _)| text == &query && *mode == flags)
        {
            if token.is_cancelled().is_none() {
                return Ok(json!({"status":"cancelled"}));
            }
            let (text, _, ids) = state.prefixes.remove(i);
            let previous = std::mem::replace(&mut state.results, ids);
            let last = state.last_literal.as_mut().unwrap();
            let old_mode = std::mem::replace(&mut last.flags, flags);
            last.query = text;
            state.prefixes.retain(|(text, _, _)| query.starts_with(text));
            if switching && previous.capacity() <= 4096 {
                state.prefixes.push((query.clone(), old_mode, previous));
            }
            state.generation = generation;
            let elapsed = started.elapsed().as_secs_f64() * 1000.0;
            return Ok(json!({"status":"ok", "generation":generation, "total":state.results.len(),
                "search_ms":elapsed, "search_and_sort_ms":elapsed, "highlights":literal_highlights(),
                "fuzzy_terms":fuzzy_terms}));
        }
        let (nodes, highlights, search_ms) = match sort {
            _ if refine => {
                let ids = if flags == FUZZY {
                    state.cache.match_fuzzy(Some(&state.results), &query, options, false, token)
                } else {
                    state.cache.refine_literal(&state.results, &query, options, token)
                        .map_err(|e| format!("{e:#}"))?
                };
                (
                    ids,
                    literal_highlights(),
                    started.elapsed().as_secs_f64() * 1000.0,
                )
            }
            // No matching pass. As for filtered searches, search_ms excludes sorting.
            Some((column, descending))
                if query.is_empty() && directory.is_empty() && category.is_empty() =>
            {
                (
                    state.cache.search_empty_sorted(column, descending, token),
                    vec![],
                    0.0,
                )
            }
            _ => {
                let outcome = state
                    .cache
                    .configured_search(
                        &query,
                        &directory,
                        &category,
                        flags,
                        options,
                        token,
                    )
                    .map_err(|e| format!("{e:#}"))?;
                let search_ms = started.elapsed().as_secs_f64() * 1000.0;
                let nodes = outcome.nodes.and_then(|mut ids| {
                    if let Some((column, descending)) = sort {
                        state
                            .cache
                            .sort_results(&mut ids, column, descending, token)?;
                    }
                    Some(ids)
                });
                (nodes, outcome.highlights, search_ms)
            }
        };
        if state.cache.take_metadata_loaded() {
            state.dirty = true;
        }
        let Some(mut results) = nodes.filter(|_| token.is_cancelled().is_some()) else {
            return Ok(json!({"status":"cancelled"}));
        };
        if !state.omissions.is_empty() {
            let mut excluded = std::collections::HashSet::new();
            for path in &state.omissions {
                if let Some(id) = state.cache.node_index_for_path(path) {
                    excluded.insert(id);
                    let Some(children) = state.cache.all_subnodes(id, token) else {
                        return Ok(json!({"status":"cancelled"}));
                    };
                    excluded.extend(children);
                }
            }
            results.retain(|id| !excluded.contains(id));
        }
        let ranked = match sort_key {
            Some(sort::SortKeyPayload::Relevance) => state.cache.sort_relevant(&mut results, &query, flags, options, token),
            Some(sort::SortKeyPayload::Automatic) => state.cache.promote_folders(&mut results, &query, flags, options, token),
            _ => token.is_cancelled(),
        };
        if ranked.is_none() {
            return Ok(json!({"status":"cancelled"}));
        }
        let previous = std::mem::replace(&mut state.results, results);
        if same_scope {
            state.prefixes.retain(|(text, _, _)| query.starts_with(text));
            // At most six 16 KiB buffers. Check capacity, since an exclusion
            // can leave a short list backed by a very large allocation.
            if (extending || switching) && previous.capacity() <= 4096 {
                if state.prefixes.len() == 6 {
                    state.prefixes.remove(0);
                }
                let last = state.last_literal.take().unwrap();
                state.prefixes.push((last.query, last.flags, previous));
            }
        } else {
            state.prefixes.clear();
        }
        state.last_literal = literal.then(|| LiteralSearch {
            query, flags, case_sensitive, sort_key, category, revision: state.cache.name_revision(),
        });
        state.generation = generation;
        let search_and_sort_ms = started.elapsed().as_secs_f64() * 1000.0;
        Ok(
            json!({"status":"ok", "generation":generation, "total":state.results.len(),
            "search_ms":search_ms, "search_and_sort_ms":search_and_sort_ms, "highlights":highlights,
            "fuzzy_terms":fuzzy_terms}),
        )
    })
}

#[derive(Serialize)]
struct ResultRow {
    index: usize,
    id: usize,
    path: String,
    size: Option<Number>,
    allocated_size: Option<i64>,
    modified: Option<u32>,
    created: Option<u32>,
    metadata_loaded: bool,
    is_directory: bool,
}

#[derive(Serialize)]
#[serde(tag = "status", rename_all = "lowercase")]
enum ResultPage {
    Ok { generation: u64, rows: Vec<ResultRow> },
    Stale,
}

/// # Safety
/// Engine must be live. Stale generations return status `stale`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_rows(
    engine: *mut Engine,
    generation: u64,
    start: usize,
    count: usize,
) -> Buffer {
    guarded_with(|| {
        let engine = unsafe { engine.as_ref() }.ok_or("No index loaded")?;
        let mut state = engine
            .0
            .lock()
            .map_err(|_| "Engine faulted; reopen index")?;
        if generation != state.generation {
            return Ok(ResultPage::Stale);
        }
        let end = start
            .saturating_add(count.min(MAX_PAGE))
            .min(state.results.len());
        let start = start.min(end);
        let State { cache, results, .. } = &mut *state;
        let ids = &results[start..end];
        let nodes = cache.expand_cached_file_nodes(ids);
        let rows: Vec<_> = nodes
            .into_iter()
            .zip(ids.iter().copied())
            .enumerate()
            .map(|(offset, (node, id))| {
                let metadata = node.metadata.as_ref();
                let catalog = cache.catalog_entry(id);
                let (size, allocated_size, is_directory) = match catalog {
                    Some(row) => (row.size.map(Number::from), None, row.directory),
                    None => (
                        metadata.as_ref().map(|m| Number::from(m.size())),
                        metadata.as_ref().map(|m| m.allocated_size()),
                        node.metadata.file_type_hint() as u8 == 1,
                    ),
                };
                ResultRow {
                    index: start + offset,
                    id: id.get(),
                    path: match catalog {
                        Some(entry) => entry.filename.clone(),
                        None => node.path.into_os_string().into_string()
                            .unwrap_or_else(|path| path.to_string_lossy().into_owned()),
                    },
                    size,
                    allocated_size,
                    modified: metadata.as_ref().and_then(|m| m.mtime()).map(|v| v.get()),
                    created: metadata.as_ref().and_then(|m| m.ctime()).map(|v| v.get()),
                    metadata_loaded: catalog.is_some() || !node.metadata.is_none(),
                    is_directory,
                }
            })
            .collect();
        Ok(ResultPage::Ok { generation, rows })
    }, |page| match serde_json::to_vec(&page) {
        Ok(bytes) => buffer_bytes(bytes),
        Err(error) => buffer(json!({"status":"error", "error":error.to_string()})),
    })
}

/// # Safety
/// Buffer must have been returned by this library and not previously freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_buffer_free(buffer: Buffer) {
    if !buffer.data.is_null() {
        unsafe {
            drop(Box::from_raw(ptr::slice_from_raw_parts_mut(
                buffer.data,
                buffer.len,
            )));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use search_cache::SearchQuery;
    use std::{ffi::CString, fs, path::PathBuf, sync::mpsc, time::Duration};
    static TEST_LOCK: Mutex<()> = Mutex::new(());

    type WalkGate = (PathBuf, Box<dyn FnOnce() + Send>);
    static WALK_GATES: Mutex<Vec<WalkGate>> = Mutex::new(Vec::new());

    /// Holds the next walk of paths below `folder` once it has read them: the
    /// receiver hears when that happens, and the walk finishes once the sender
    /// sends or is dropped.
    fn hold_walk(folder: &Path) -> (mpsc::Receiver<()>, mpsc::Sender<()>) {
        let (scanned, walked) = mpsc::channel();
        let (release, held) = mpsc::channel::<()>();
        let gate = Box::new(move || {
            let _ = scanned.send(());
            let _ = held.recv();
        });
        WALK_GATES.lock().unwrap().push((folder.to_owned(), gate));
        (walked, release)
    }

    /// How long a walk may read nothing in tests that set it, in milliseconds.
    static WALK_STALL_MS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

    pub(super) fn walk_stall() -> Option<Duration> {
        let ms = WALK_STALL_MS.load(std::sync::atomic::Ordering::Relaxed);
        (ms > 0).then(|| Duration::from_millis(ms))
    }

    /// Restores the usual stall limit when dropped.
    struct StallLimit;

    impl StallLimit {
        fn set(limit: Duration) -> Self {
            WALK_STALL_MS.store(
                limit.as_millis() as u64,
                std::sync::atomic::Ordering::Relaxed,
            );
            Self
        }
    }

    impl Drop for StallLimit {
        fn drop(&mut self) {
            WALK_STALL_MS.store(0, std::sync::atomic::Ordering::Relaxed);
        }
    }

    /// Run by a walk of `paths` after reading them.
    pub(super) fn walk_gate(paths: &[PathBuf]) -> Option<Box<dyn FnOnce() + Send>> {
        let mut gates = WALK_GATES.lock().unwrap();
        let held = gates
            .iter()
            .position(|(folder, _)| paths.iter().any(|path| path.starts_with(folder)))?;
        Some(gates.remove(held).1)
    }

    #[test]
    fn scan_count_is_readable_before_traversal_finishes() {
        use search_cache::WalkData;
        use std::sync::atomic::Ordering;
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        std::fs::write(temp.path().join("entry.txt"), b"file").unwrap();
        // A search token avoids invalidating other tests' active scan tokens.
        let request = Request(CancellationToken::new_search(), Arc::default());
        let observed = AtomicBool::new(false);
        let walk = WalkData::new(temp.path(), &[], &[], false, || {
            // Hold the actual walker at its first entry until progress is visible.
            let deadline = Instant::now() + std::time::Duration::from_secs(2);
            while unsafe { live::cn_scan_count(&request) } == 0 && Instant::now() < deadline {
                std::thread::sleep(std::time::Duration::from_millis(5));
            }
            observed.store(
                unsafe { live::cn_scan_count(&request) } > 0,
                Ordering::Relaxed,
            );
            false
        });
        let cache = live::with_scan_progress(&walk, &request.1, || {
            SearchCache::walk_fs_with_walk_data(&walk, &STOP)
        });
        assert!(cache.is_some());
        assert!(
            observed.load(Ordering::Relaxed),
            "scan count stayed zero until completion"
        );
    }

    #[test]
    fn scrolling_rows_do_not_wait_for_uncached_filesystem_metadata() {
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        fs::write(temp.path().join("scroll-target.txt"), b"contents").unwrap();
        let cache = SearchCache::walk_fs(temp.path());
        let results = vec![
            cache
                .node_index_for_path(&temp.path().join("scroll-target.txt"))
                .unwrap(),
        ];
        let mut state = State::new(cache, temp.path().to_path_buf());
        state.results = results;
        let engine = Box::into_raw(Box::new(Engine(Arc::new(Mutex::new(state)))));
        unsafe {
            let page = reply(cn_rows(engine, 0, 0, 128));
            assert_eq!(page["rows"].as_array().unwrap().len(), 1);
            assert!(
                page["rows"][0]["path"]
                    .as_str()
                    .unwrap()
                    .ends_with("scroll-target.txt")
            );
            assert!(
                page["rows"][0]["size"].is_null(),
                "Paging must not fetch filesystem metadata before returning filenames"
            );
            assert_eq!(page["rows"][0]["metadata_loaded"], false);
            {
                let mut state = (*engine).0.lock().unwrap();
                let ids = state.results.clone();
                state.cache.expand_file_nodes(&ids);
            }
            let cached = reply(cn_rows(engine, 0, 0, 128));
            assert_eq!(cached["rows"][0]["size"], 8);
            assert_eq!(cached["rows"][0]["metadata_loaded"], true);
            cn_engine_close(engine);
        }
    }

    #[test]
    fn disk_size_rows_and_sort_use_allocation_while_size_queries_stay_logical() {
        use std::os::unix::fs::MetadataExt;
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let sparse = temp.path().join("sparse.raw");
        let regular = temp.path().join("regular.bin");
        fs::File::create(&sparse).unwrap().set_len(1 << 30).unwrap();
        fs::write(&regular, vec![1u8; 65536]).unwrap();
        let actual = fs::symlink_metadata(&sparse).unwrap().blocks() * 512;
        assert!(actual < fs::symlink_metadata(&regular).unwrap().blocks() * 512);
        let mut cache = SearchCache::walk_fs(temp.path());
        let sparse_id = cache.node_index_for_path(&sparse).unwrap();
        let regular_id = cache.node_index_for_path(&regular).unwrap();
        cache.expand_file_nodes(&[sparse_id, regular_id]);
        assert_eq!(
            cache
                .search_query_with_options(
                    SearchQuery {
                        query: Some("size:>100mb".into()),
                        directory_query: None
                    },
                    SearchOptions {
                        case_insensitive: true
                    },
                    CancellationToken::noop()
                )
                .unwrap()
                .nodes
                .unwrap(),
            vec![sparse_id]
        );
        let mut state = State::new(cache, temp.path().into());
        state.results = vec![regular_id, sparse_id];
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        unsafe {
            let rows = reply(cn_rows(&mut engine, 0, 0, 10));
            assert_eq!(rows["rows"][1]["size"], 1 << 30);
            assert_eq!(rows["rows"][1]["allocated_size"], actual);
            assert_eq!(rows["rows"][1]["metadata_loaded"], true);
        }
        let mut state = engine.0.lock().unwrap();
        let mut ids = state.results.clone();
        state
            .cache
            .sort_results(
                &mut ids,
                search_cache::SortColumn::AllocatedSize,
                false,
                CancellationToken::noop(),
            )
            .unwrap();
        assert_eq!(ids, vec![sparse_id, regular_id]);
        state
            .cache
            .sort_results(
                &mut ids,
                search_cache::SortColumn::AllocatedSize,
                true,
                CancellationToken::noop(),
            )
            .unwrap();
        assert_eq!(ids, vec![regular_id, sparse_id]);
    }

    #[test]
    fn size_search_that_reads_metadata_marks_index_unsaved() {
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        fs::write(temp.path().join("sized.bin"), b"12345").unwrap();
        let mut state = State::new(SearchCache::walk_fs(temp.path()), temp.path().into());
        state.dirty = false;
        let engine = Box::into_raw(Box::new(Engine(Arc::new(Mutex::new(state)))));
        let query = CString::new("sized size:5").unwrap();
        let empty = CString::new("").unwrap();
        unsafe {
            for (generation, loads) in [(1, true), (2, false)] {
                let request = cn_request_new();
                let result = reply(cn_search(
                    engine,
                    request,
                    generation,
                    query.as_ptr(),
                    empty.as_ptr(),
                    false,
                ));
                cn_request_free(request);
                assert_eq!(result["total"], 1);
                let mut state = (*engine).0.lock().unwrap();
                assert_eq!(state.dirty, loads, "search {generation}");
                state.dirty = false;
            }
            cn_engine_close(engine);
        }
    }

    #[test]
    fn panics_while_updating_ask_for_a_rescan_instead_of_faulting_the_engine() {
        use super::live::*;
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        fs::write(temp.path().join("kept.txt"), b"x").unwrap();
        let mut state = State::new(SearchCache::walk_fs(temp.path()), temp.path().into());
        assert_eq!(contain(&mut state, |_| 7), Some(7));
        assert_eq!(
            contain(&mut state, |_| -> () { panic!("growing the index failed") }),
            None
        );
        assert!(state.needs_rescan && state.watcher.is_none() && state.walk.is_none());

        let engine = Box::into_raw(Box::new(Engine(Arc::new(Mutex::new(State::new(
            SearchCache::walk_fs(temp.path()),
            temp.path().into(),
        ))))));
        unsafe {
            let shared = (*engine).0.clone();
            let _ = std::thread::spawn(move || {
                let _state = shared.lock().unwrap();
                panic!("a search panicked");
            })
            .join();
            assert!((*engine).0.is_poisoned());
            let polled = reply(cn_poll(engine, 0, false));
            assert_eq!(polled["status"], "ok");
            assert_eq!(polled["needs_rescan"], true);
            assert!(!(*engine).0.is_poisoned());
            let query = CString::new("kept").unwrap();
            let empty = CString::new("").unwrap();
            let request = cn_request_new();
            let searched = reply(cn_search(
                engine,
                request,
                1,
                query.as_ptr(),
                empty.as_ptr(),
                false,
            ));
            cn_request_free(request);
            assert_eq!(searched["total"], 1);
            let checkpoint = temp.path().join("state/index.db");
            (*engine).0.lock().unwrap().checkpoint = Some(checkpoint.clone());
            assert_eq!(reply(cn_checkpoint(engine, true))["status"], "error");
            assert!(
                !checkpoint.exists(),
                "an index needing a rescan is not saved"
            );
            cn_engine_close(engine);
        }
    }

    #[test]
    fn poll_includes_events_only_when_requested_and_changed() {
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let mut state = State::new(SearchCache::walk_fs(temp.path()), temp.path().into());
        let created = everything_mac_sdk::FsEvent {
            path: "/a".into(),
            id: 1,
            flag: everything_mac_sdk::EventFlag::ItemCreated,
        };
        live::log_events(&mut state.events, &[created]);
        state.processed_events = 1;
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        unsafe {
            let hidden = reply(live::cn_poll(&mut engine, 0, false));
            assert_eq!(hidden["processed_events"], 1);
            assert!(hidden.get("events").is_none());
            let changed = reply(live::cn_poll(&mut engine, 0, true));
            assert_eq!(changed["events"].as_array().unwrap().len(), 1);
            let unchanged = reply(live::cn_poll(&mut engine, 1, true));
            assert!(unchanged.get("events").is_none());
        }
    }

    #[test]
    fn event_log_keeps_the_newest_events_raw_until_listed() {
        use everything_mac_sdk::{EventFlag, FsEvent};
        use std::{ffi::OsStr, os::unix::ffi::OsStrExt};
        let flag = EventFlag::ItemCreated | EventFlag::ItemIsFile;
        let event = |id: u64| FsEvent {
            path: format!("/folder/file{id}").into(),
            id,
            flag,
        };
        let mut log = std::collections::VecDeque::new();
        live::log_events(&mut log, &(1..=1200).map(event).collect::<Vec<_>>());
        live::log_events(&mut log, &(1201..=1203).map(event).collect::<Vec<_>>());
        let ids: Vec<u64> = log.iter().map(|logged| logged.id).collect();
        assert_eq!(ids, (704..=1203).rev().collect::<Vec<_>>());
        // Listed exactly as entries were built before they were kept raw.
        let listed = log[0].to_json();
        let time = listed["time"].as_f64().unwrap();
        assert!(time > 1.7e9);
        assert_eq!(
            listed,
            json!({"id":1203, "path":"/folder/file1203", "flags":format!("{flag:?}"), "time":time})
        );
        let unreadable = FsEvent {
            path: OsStr::from_bytes(b"/bad\xff").into(),
            id: 1204,
            flag: EventFlag::ItemRemoved,
        };
        live::log_events(&mut log, &[unreadable]);
        assert_eq!(log[0].to_json()["path"], "/bad\u{FFFD}");
        assert_eq!(log.len(), 500);
    }

    unsafe fn reply(buffer: Buffer) -> Value {
        let value =
            serde_json::from_slice(unsafe { std::slice::from_raw_parts(buffer.data, buffer.len) })
                .unwrap();
        unsafe {
            cn_buffer_free(buffer);
        }
        value
    }

    #[test]
    fn catalog_rows_and_selections_use_the_source_spelling() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("foreign.efu");
        let expected = r"C:\Demo\图片\Coast.heic";
        fs::write(&source, format!("Filename,Attributes\n{expected},32\n")).unwrap();
        static STOP_TEST: AtomicBool = AtomicBool::new(false);
        let cache = SearchCache::open_catalog(&source, &STOP_TEST).unwrap();
        let mut engine = Engine(Arc::new(Mutex::new(State::new(cache, source))));
        unsafe {
            let request = cn_request_new();
            let result = reply(cn_search(&mut engine, request, 7, c"Coast".as_ptr(), c"".as_ptr(), false));
            cn_request_free(request);
            assert_eq!(result["total"], 1);
            assert_eq!(reply(cn_rows(&mut engine, 7, 0, 1))["rows"][0]["path"], expected);
            let selected = reply(live::cn_select(&mut engine, 7, c"[[0,1]]".as_ptr(), c"null".as_ptr()));
            assert_eq!(selected["paths"], json!([expected]));
            assert_eq!(reply(live::cn_selected(&mut engine, 7, false))["paths"], json!([expected]));
            assert_eq!(reply(live::cn_selection_paths(&mut engine, 0))["paths"], json!([expected]));
        }
    }

    #[test]
    fn sorted_all_files_and_filtered_searches_respect_their_scope() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let folder = root.join("gallery");
        let photo = folder.join("photo.jpg");
        let other = root.join("other.txt");
        fs::create_dir(&folder).unwrap();
        fs::write(&photo, "").unwrap();
        fs::write(&other, "").unwrap();
        let state = State::new(SearchCache::walk_fs(&root), root.clone());
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let request = Request(CancellationToken::noop(), Arc::default());
        unsafe {
            let descriptor = c"{\"key\":\"fullPath\",\"direction\":\"asc\"}";
            assert_eq!(
                reply(live::cn_sort(&mut engine, descriptor.as_ptr()))["status"],
                "ok"
            );
            for (query, directory, expected) in [
                (c"", c"", vec![&root, &folder, &photo, &other]),
                (c"photo", c"", vec![&photo]),
                (c"", c"gallery", vec![&folder]),
                (c"other", c"gallery", vec![]),
            ] {
                let result = reply(cn_search(
                    &mut engine,
                    &request,
                    1,
                    query.as_ptr(),
                    directory.as_ptr(),
                    false,
                ));
                assert_eq!(result["status"], "ok");
                assert_eq!(result["total"], expected.len());
                assert!(
                    result["search_and_sort_ms"].as_f64().unwrap()
                        >= result["search_ms"].as_f64().unwrap()
                );
                if query.is_empty() && directory.is_empty() {
                    assert_eq!(result["search_ms"], 0.0);
                    assert!(result["search_and_sort_ms"].as_f64().unwrap() > 0.0);
                }
                let page = reply(cn_rows(&mut engine, 1, 0, 10));
                let paths: Vec<_> = page["rows"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|row| &row["path"])
                    .collect();
                assert_eq!(json!(paths), json!(expected));
            }
        }
    }

    #[test]
    fn folder_filter_and_automatic_order_keep_case_insensitive_exact_matches() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        for relative in ["a-precoding", "content/Coding", "z-coding-backup"] {
            fs::create_dir_all(root.join(relative)).unwrap();
        }
        fs::write(root.join("CODING"), "").unwrap();
        for index in 0..64 {
            fs::write(root.join(format!("other-{index:03}.txt")), "").unwrap();
        }
        let mut engine = Engine(Arc::new(Mutex::new(State::new(
            SearchCache::walk_fs(&root),
            root.clone(),
        ))));
        let request = Request(CancellationToken::noop(), Arc::default());
        unsafe {
            let sort = c"{\"key\":\"automatic\",\"direction\":\"desc\"}";
            assert_eq!(reply(live::cn_sort(&mut engine, sort.as_ptr()))["status"], "ok");
            for (generation, query, category, expected_total) in [
                (1, c"coding", c"", 4),
                (2, c"cod", c"folder:", 3),
                (3, c"coding", c"folder:", 3),
                (4, c"codin", c"folder:", 3),
                (5, c"coding", c"", 4),
            ] {
                let result = reply(cn_search_ex(
                    &mut engine, &request, generation, query.as_ptr(), c"".as_ptr(),
                    false, 0, category.as_ptr(),
                ));
                assert_eq!(result["total"], expected_total);
                if query == c"coding" {
                    let rows = reply(cn_rows(&mut engine, generation, 0, 16));
                    assert_eq!(rows["rows"][0]["path"], json!(root.join("content/Coding")));
                    assert_eq!(rows["rows"][0]["is_directory"], true);
                }
            }
        }
    }

    #[test]
    fn fuzzy_toggle_and_backspace_never_mix_modes_or_hidden_paths() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        for name in ["evth.txt", "Everything.md", "ev-t-h.txt", "海岸笔记.md", "海记.md"] {
            fs::write(root.join(name), "").unwrap();
        }
        for i in 0..64 { fs::write(root.join(format!("other-{i}")), "").unwrap(); }
        let mut engine = Engine(Arc::new(Mutex::new(State::new(
            SearchCache::walk_fs(&root), root.clone(),
        ))));
        let request = Request(CancellationToken::noop(), Arc::default());
        unsafe { reply(live::cn_sort(&mut engine, c"{\"key\":\"relevance\",\"direction\":\"desc\"}".as_ptr())); }
        let mut generation = 0;
        let mut run = |engine: &mut Engine, text: &str, flags: u8| {
            generation += 1;
            let input = CString::new(text).unwrap();
            unsafe {
                let data = reply(cn_search_ex(engine, &request, generation, input.as_ptr(),
                    c"".as_ptr(), false, flags, c"".as_ptr()));
                assert_eq!(data["status"], "ok");
                assert_eq!(data["fuzzy_terms"], if flags == FUZZY { json!([text]) } else { json!([]) });
                if flags == FUZZY { assert_eq!(data["highlights"], json!([])); }
                let page = reply(cn_rows(engine, generation, 0, 128));
                assert_eq!(reply(cn_rows(engine, generation - 1, 0, 1))["status"], "stale");
                page["rows"].as_array().unwrap().iter().map(|r| r["path"].clone()).collect::<Vec<_>>()
            }
        };
        let plain = run(&mut engine, "evth", 0);
        let fuzzy = run(&mut engine, "evth", FUZZY);
        assert_eq!(plain.len(), 1);
        assert_eq!(fuzzy.len(), 3);
        assert_eq!(run(&mut engine, "evth", 0), plain);
        assert_eq!(run(&mut engine, "evth", FUZZY), fuzzy);
        assert_eq!(run(&mut engine, "evthi", FUZZY).len(), 1);
        assert_eq!(run(&mut engine, "evth", FUZZY), fuzzy);
        assert_eq!(run(&mut engine, "evth", 0), plain);
        let omitted = CString::new(json!([root.join("Everything.md")]).to_string()).unwrap();
        unsafe { reply(export::cn_set_omissions(&mut engine, omitted.as_ptr())); }
        assert_eq!(run(&mut engine, "evth", FUZZY).len(), 2);
        assert_eq!(run(&mut engine, "海记", 0).len(), 1);
        assert_eq!(run(&mut engine, "海记", FUZZY).len(), 2);
    }

    #[test]
    fn operator_edits_never_use_or_seed_filename_candidates() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        for name in ["andy.md", "notes.md", "a-n-d.md", "n-o-t.md"] {
            fs::write(root.join(name), "").unwrap();
        }
        for i in 0..64 {
            fs::write(root.join(format!("file-{i}")), "").unwrap();
        }
        let mut engine = Engine(Arc::new(Mutex::new(State::new(
            SearchCache::walk_fs(&root), root.clone(),
        ))));
        let request = Request(CancellationToken::noop(), Arc::default());
        let mut generation = 0;
        for mode in [0, FUZZY] {
            let mut run = |query: &CStr| {
                generation += 1;
                let data = unsafe {
                    reply(cn_search_ex(&mut engine, &request, generation, query.as_ptr(),
                        c"".as_ptr(), false, mode, c"doc:".as_ptr()))
                };
                assert_eq!(data["status"], "ok");
                data["total"].as_u64().unwrap()
            };
            for (prefix, operator, word) in [(c"an", c"aNd", c"andy"), (c"no", c"not", c"notes")] {
                run(c"");
                let expected = run(operator);
                run(prefix);
                assert_eq!(run(operator), expected);
                assert_eq!(run(word), 1);
            }
        }
    }

    #[test]
    fn backspacing_restores_only_compatible_current_prefixes() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        for name in ["年度", "年度报告.pdf", "年度计划.txt", "年度表.swift", "Report.md"] {
            fs::write(root.join(name), "").unwrap();
        }
        for i in 0..64 {
            fs::write(root.join(format!("other-{i}")), "").unwrap();
        }
        let mut engine = Engine(Arc::new(Mutex::new(State::new(
            SearchCache::walk_fs(&root), root.clone(),
        ))));
        let request = Request(CancellationToken::noop(), Arc::default());
        let mut generation = 0;
        let mut run = |engine: &mut Engine, query: &str, category: &CStr| {
            generation += 1;
            let query = CString::new(query).unwrap();
            unsafe {
                let response = reply(cn_search_ex(
                    engine, &request, generation, query.as_ptr(), c"".as_ptr(), false, 0,
                    category.as_ptr(),
                ));
                assert_eq!(response["status"], "ok");
                assert_eq!(reply(cn_rows(engine, generation - 1, 0, 1))["status"], "stale");
                let page = reply(cn_rows(engine, generation, 0, 128));
                (response["highlights"].clone(), page["rows"].clone())
            }
        };
        unsafe {
            reply(live::cn_sort(&mut engine, c"{\"key\":\"relevance\",\"direction\":\"desc\"}".as_ptr()));
        }
        let full = run(&mut engine, "年度", c"");
        assert_eq!(full.1.as_array().unwrap().len(), 4);
        run(&mut engine, "年度报", c"");
        run(&mut engine, "年度报告", c"");
        assert_eq!(engine.0.lock().unwrap().prefixes.len(), 2);
        assert_eq!(run(&mut engine, "年度", c""), full);
        assert!(engine.0.lock().unwrap().prefixes.is_empty());
        run(&mut engine, "年度报", c"");
        assert_eq!(run(&mut engine, "年度", c"doc:").1.as_array().unwrap().len(), 2);
        run(&mut engine, "年度表", c"doc:");
        assert_eq!(run(&mut engine, "年度", c""), full);
        run(&mut engine, "年度报", c"");
        let paths = CString::new(json!([root.join("年度报告.pdf")]).to_string()).unwrap();
        unsafe { reply(export::cn_set_omissions(&mut engine, paths.as_ptr())); }
        assert_eq!(run(&mut engine, "年度", c"").1.as_array().unwrap().len(), 3);
        unsafe { reply(export::cn_set_omissions(&mut engine, c"[]".as_ptr())); }
        assert_eq!(run(&mut engine, "年度", c""), full);
        run(&mut engine, "年度报", c"");
        {
            let mut state = engine.0.lock().unwrap();
            let path = root.join("年度计划.txt");
            fs::remove_file(&path).unwrap();
            let id = state.cache.last_event_id() + 1;
            assert!(state.cache.handle_fs_events(vec![everything_mac_sdk::FsEvent {
                path, id, flag: everything_mac_sdk::EventFlag::ItemRemoved,
            }]).unwrap());
        }
        let after = run(&mut engine, "年度", c"");
        assert_eq!(after.1.as_array().unwrap().len(), 3);
        assert!(!after.1.to_string().contains("年度计划"));
        run(&mut engine, "Rep", c"");
        assert_eq!(run(&mut engine, "Report", c"").0, json!(["report"]));
    }

    #[test]
    fn relevance_uses_the_current_query_and_preserves_the_matched_set() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        fs::create_dir(root.join("预算目录")).unwrap();
        fs::create_dir(root.join("copies")).unwrap();
        for name in [
            "预算", "预算.xlsx", "预算-草稿.txt", "汇总 预算.txt", "旧预算表.txt",
            "预算目录/无关.txt", "rep-2026-report.txt", "report", "report.xlsx",
            "copies/report.xlsx", "annual report.txt", "report annual.txt",
            "old annual report.txt", "xannualreport.txt", "résumé.pdf", "resume-final.pdf",
        ] {
            fs::write(root.join(name), "").unwrap();
        }
        // Keep the first literal selective enough for the incremental fast path.
        for index in 0..120 {
            fs::write(root.join(format!("item-{index:03}.bin")), "").unwrap();
        }
        let state = State::new(SearchCache::walk_fs(&root), root.clone());
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let request = Request(CancellationToken::noop(), Arc::default());
        let mut generation = 0;
        let mut search = |engine: &mut Engine, query: &str, flags: u8| {
            generation += 1;
            let query = CString::new(query).unwrap();
            let result = unsafe {
                reply(cn_search_ex(
                    engine, &request, generation, query.as_ptr(), c"".as_ptr(), false, flags,
                    c"".as_ptr(),
                ))
            };
            assert_eq!(result["status"], "ok", "{result}");
            let page = unsafe { reply(cn_rows(engine, generation, 0, 256)) };
            page["rows"].as_array().unwrap().iter().map(|row| {
                Path::new(row["path"].as_str().unwrap())
                    .strip_prefix(&root).unwrap().to_str().unwrap().to_owned()
            }).collect::<Vec<_>>()
        };
        let sort = |engine: &mut Engine, descriptor: &CStr| {
            assert_eq!(unsafe { reply(live::cn_sort(engine, descriptor.as_ptr())) }["status"], "ok");
        };
        let relevance = c"{\"key\":\"relevance\",\"direction\":\"desc\"}";
        sort(&mut engine, relevance);
        assert_eq!(search(&mut engine, "rep", 0)[0], "rep-2026-report.txt");
        let refined = search(&mut engine, "report", 0);
        assert_eq!(&refined[..1], ["report"]);
        assert_eq!(refined, search(&mut engine, "report", 0));
        let chinese = search(&mut engine, "(年度|预算) !草稿", 0);
        assert_eq!(chinese[..2], ["预算", "预算.xlsx"]);
        assert!(chinese.iter().all(|path| !path.contains("草稿")));
        assert_eq!(
            search(&mut engine, "预算 ext:txt", 1),
            ["预算-草稿.txt", "汇总 预算.txt", "旧预算表.txt", "预算目录/无关.txt"],
        );
        assert_eq!(
            search(&mut engine, "annual report", 0),
            ["annual report.txt", "old annual report.txt", "report annual.txt", "xannualreport.txt"],
        );
        let folded = search(&mut engine, "RESUME", 8);
        assert_eq!(folded.len(), 2);
        assert_eq!(folded[1], "resume-final.pdf");

        sort(&mut engine, c"null");
        let mut baseline = search(&mut engine, "report", 0);
        let filters_only = search(&mut engine, "ext:txt", 0);
        let unfiltered = search(&mut engine, "", 0);
        let regex = search(&mut engine, "report", 4);
        sort(&mut engine, relevance);
        let mut ranked = refined;
        baseline.sort_unstable();
        ranked.sort_unstable();
        assert_eq!(ranked, baseline);
        assert_eq!(search(&mut engine, "ext:txt", 0), filters_only);
        assert_eq!(search(&mut engine, "", 0), unfiltered);
        assert_eq!(search(&mut engine, "report", 4), regex);
    }

    #[test]
    fn sorting_applies_to_every_result_above_the_former_limit() {
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        const COUNT: usize = 20_001;
        for i in 0..COUNT {
            fs::File::create(temp.path().join(format!("item-{i:05}.unlimited-sort"))).unwrap();
        }
        let root = temp.path().canonicalize().unwrap();
        let cache = SearchCache::walk_fs(&root);
        let engine = Box::into_raw(Box::new(Engine(Arc::new(Mutex::new(State::new(
            cache, root,
        ))))));
        let query = CString::new(".unlimited-sort").unwrap();
        let empty = CString::new("").unwrap();
        unsafe {
            for (i, descriptor) in [
                r#"{"key":"filename","direction":"desc"}"#,
                r#"{"key":"filename","direction":"asc"}"#,
                "null",
            ]
            .into_iter()
            .enumerate()
            {
                let sort = CString::new(descriptor).unwrap();
                assert_eq!(reply(live::cn_sort(engine, sort.as_ptr()))["status"], "ok");
                let request = cn_request_new();
                let generation = i as u64 + 1;
                let result = reply(cn_search(
                    engine,
                    request,
                    generation,
                    query.as_ptr(),
                    empty.as_ptr(),
                    false,
                ));
                cn_request_free(request);
                assert_eq!(result["total"], COUNT);
                for position in [0, COUNT - 1] {
                    let row = reply(cn_rows(engine, generation, position, 1));
                    let name = if i == 0 {
                        COUNT - 1 - position
                    } else {
                        position
                    };
                    assert!(
                        row["rows"][0]["path"]
                            .as_str()
                            .unwrap()
                            .ends_with(&format!("/item-{name:05}.unlimited-sort"))
                    );
                }
            }
            cn_engine_close(engine);
        }
    }

    #[test]
    fn checkpoint_rewrites_only_changed_or_relocated_indexes() {
        use std::os::unix::fs::MetadataExt;
        use std::time::Duration;
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        // An empty root has no pending file metadata, so nothing backfills.
        let root = temp.path().join("files");
        fs::create_dir(&root).unwrap();
        let index = temp.path().join("index.db");
        SearchCache::walk_fs(&root)
            .flush_snapshot_to_file(&index)
            .unwrap();
        let relocated = temp.path().join("relocated.db");
        fs::copy(&index, &relocated).unwrap();
        let inode = |path: &Path| fs::metadata(path).unwrap().ino();
        let (index_inode, relocated_inode) = (inode(&index), inode(&relocated));
        let index_c = CString::new(index.to_str().unwrap()).unwrap();
        let relocated_c = CString::new(relocated.to_str().unwrap()).unwrap();
        unsafe {
            let mut engine = ptr::null_mut();
            assert_eq!(
                reply(cn_engine_open(index_c.as_ptr(), &mut engine))["status"],
                "ok"
            );
            assert_eq!(
                reply(live::cn_watch(engine, false, index_c.as_ptr()))["status"],
                "ok"
            );
            let started = Instant::now();
            while reply(live::cn_poll(engine, 0, false))["metadata_indexing"] != false {
                assert!(started.elapsed() < Duration::from_secs(3));
                std::thread::sleep(Duration::from_millis(5));
            }
            assert_eq!(reply(live::cn_checkpoint(engine, true))["status"], "ok");
            assert_eq!(inode(&index), index_inode, "unchanged index was rewritten");
            // Progress through FSEvents alone waits for a save that includes events.
            (*engine).0.lock().unwrap().events_dirty = true;
            assert_eq!(reply(live::cn_checkpoint(engine, false))["status"], "ok");
            assert_eq!(
                inode(&index),
                index_inode,
                "periodic save wrote event progress"
            );
            assert_eq!(reply(live::cn_checkpoint(engine, true))["status"], "ok");
            let index_inode = inode(&index);
            assert_eq!(reply(live::cn_checkpoint(engine, true))["status"], "ok");
            assert_eq!(
                inode(&index),
                index_inode,
                "saved event progress was written again"
            );
            // A different checkpoint must receive the loaded index.
            assert_eq!(
                reply(live::cn_watch(engine, false, relocated_c.as_ptr()))["status"],
                "ok"
            );
            assert_eq!(reply(live::cn_checkpoint(engine, false))["status"], "ok");
            assert_ne!(inode(&relocated), relocated_inode);
            assert_eq!(inode(&index), index_inode);
            cn_engine_close(engine);
        }
    }

    #[test]
    fn indexes_from_another_event_history_are_rebuilt() {
        use everything_mac_sdk::{current_event_id, event_history_id};
        use search_cache::{read_cache_from_file, write_cache_to_file};
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        // An empty root has no pending file metadata, so nothing backfills.
        let root = temp.path().join("files");
        fs::create_dir(&root).unwrap();
        let history = event_history_id(&root).unwrap();
        let cache = SearchCache::walk_fs(&root);
        assert_eq!(cache.event_history(), Some(history));
        let index = temp.path().join("index.db");
        cache.flush_snapshot_to_file(&index).unwrap();
        let scanned = read_cache_from_file(&index).unwrap();
        assert_eq!(scanned.event_history, Some(history));
        let ahead = current_event_id() + (1 << 40);
        // Saved history and last event, whether the index must be rebuilt, and the
        // reason logged for it.
        for (saved, last_event_id, rebuilt, reason) in [
            (Some(history), scanned.last_event_id, false, String::new()),
            (None, scanned.last_event_id, false, String::new()),
            (
                Some(history ^ 1),
                scanned.last_event_id,
                true,
                "the volume's event history was replaced".to_string(),
            ),
            (
                None,
                ahead,
                true,
                format!("the index's last event {ahead} is newer than this Mac's"),
            ),
        ] {
            let reason = format!("Full rescan needed: {reason}");
            let logged = logging::tests::logged(&reason).len();
            let mut storage = read_cache_from_file(&index).unwrap();
            storage.event_history = saved;
            storage.last_event_id = last_event_id;
            let path = temp.path().join("case.db");
            write_cache_to_file(&path, &storage).unwrap();
            let path = CString::new(path.to_str().unwrap()).unwrap();
            let case = format!("{saved:?} at {last_event_id}");
            unsafe {
                let mut engine = ptr::null_mut();
                assert_eq!(
                    reply(cn_engine_open(path.as_ptr(), &mut engine))["status"],
                    "ok"
                );
                (*engine).0.lock().unwrap().dirty = false;
                assert_eq!(
                    reply(live::cn_watch(engine, true, path.as_ptr()))["status"],
                    "ok"
                );
                let polled = reply(live::cn_poll(engine, 0, false));
                assert_eq!(polled["needs_rescan"], rebuilt, "{case}");
                if rebuilt {
                    let now = logging::tests::logged(&reason).len();
                    assert_eq!(now, logged + 1, "{case}");
                }
                let state = (*engine).0.lock().unwrap();
                assert_eq!(state.watcher.is_none(), rebuilt, "{case}");
                // An index saved before histories were recorded keeps the current one.
                assert_eq!(state.dirty, !rebuilt && saved.is_none(), "{case}");
                if !rebuilt {
                    assert_eq!(state.cache.event_history(), Some(history), "{case}");
                }
                drop(state);
                let saved = reply(live::cn_checkpoint(engine, true));
                assert_eq!(saved["status"] == "ok", !rebuilt, "{case}: {saved}");
                cn_engine_close(engine);
            }
            if !rebuilt {
                let path = temp.path().join("case.db");
                assert_eq!(
                    read_cache_from_file(&path).unwrap().event_history,
                    Some(history)
                );
            }
        }
    }

    #[test]
    fn removed_paths_leave_the_index_before_their_events() {
        use everything_mac_sdk::{EventFlag, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let tmp = tempfile::tempdir().unwrap();
        let gone = tmp.path().join("gone.txt");
        let kept = tmp.path().join("kept.txt");
        fs::write(&gone, b"g").unwrap();
        fs::write(&kept, b"k").unwrap();
        let cache = SearchCache::walk_fs(tmp.path());
        let ids = [&gone, &kept].map(|path| cache.node_index_for_path(path).unwrap());
        let mut state = State::new(cache, tmp.path().to_owned());
        state.results = ids.to_vec();
        state.generation = 1;
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        fs::remove_file(&gone).unwrap();
        let paths = CString::new(json!([gone, kept]).to_string()).unwrap();
        unsafe {
            let removed = reply(live::cn_remove_paths(&mut engine, paths.as_ptr()));
            assert_eq!(removed["changed"], true);
            assert_eq!(reply(cn_rows(&mut engine, 1, 0, 10))["status"], "stale");
        }
        let mut state = engine.0.lock().unwrap();
        assert!(state.cache.node_index_for_path(&gone).is_none());
        // A path that still exists is scanned again rather than dropped.
        assert!(state.cache.node_index_for_path(&kept).is_some());
        // The event confirming the removal arrives later and changes nothing.
        let id = state.cache.last_event_id() + 1;
        let flag = EventFlag::ItemRemoved | EventFlag::ItemIsFile;
        let confirmation = vec![FsEvent {
            path: gone.clone(),
            id,
            flag,
        }];
        assert!(!state.cache.handle_fs_events(confirmation).unwrap());
    }

    #[test]
    fn folder_walks_run_without_the_engine_lock_and_hold_back_later_events() {
        use everything_mac_sdk::{EventFlag, EventWatcher, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().to_path_buf();
        let mut state = State::new(SearchCache::walk_fs(&root), root.clone());
        let (events, watcher) = EventWatcher::manual();
        state.watcher = Some(watcher);
        let id = state.cache.last_event_id();
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let folder = root.join("folder");
        fs::create_dir(&folder).unwrap();
        fs::write(folder.join("a.txt"), "a").unwrap();
        fs::write(folder.join("b.txt"), "b").unwrap();
        let later = root.join("later.txt");
        fs::write(&later, "l").unwrap();
        let (walked, release) = hold_walk(&folder);
        let dir = EventFlag::ItemCreated | EventFlag::ItemIsDir;
        let file = EventFlag::ItemCreated | EventFlag::ItemIsFile;
        events
            .send(vec![FsEvent {
                path: folder.clone(),
                id: id + 1,
                flag: dir,
            }])
            .unwrap();
        events
            .send(vec![FsEvent {
                path: later.clone(),
                id: id + 2,
                flag: file,
            }])
            .unwrap();
        unsafe {
            let polled = reply(live::cn_poll(&mut engine, 0, false));
            assert_eq!(polled["walking"], true);
            assert_eq!(polled["changed"], false);
            // The next batch may depend on the folder, so it waits for the walk.
            assert_eq!(polled["processed_events"], 1);
        }
        walked.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(
            engine.0.try_lock().is_ok(),
            "Searches must not wait for folder walks"
        );
        // The app trashes a file that the walk has already read.
        let trashed = folder.join("a.txt");
        fs::remove_file(&trashed).unwrap();
        let paths = CString::new(json!([trashed]).to_string()).unwrap();
        unsafe {
            assert_eq!(
                reply(live::cn_remove_paths(&mut engine, paths.as_ptr()))["changed"],
                false
            );
            assert_eq!(reply(live::cn_poll(&mut engine, 0, false))["walking"], true);
        }
        drop(release);
        let started = Instant::now();
        let mut changed = false;
        loop {
            let polled = unsafe { reply(live::cn_poll(&mut engine, 0, false)) };
            changed |= polled["changed"] == true;
            if polled["walking"] == false && polled["processed_events"] == 2 {
                break;
            }
            assert!(started.elapsed() < Duration::from_secs(5));
            std::thread::sleep(Duration::from_millis(5));
        }
        assert!(changed);
        let mut state = engine.0.lock().unwrap();
        assert!(
            state
                .cache
                .node_index_for_path(&folder.join("b.txt"))
                .is_some()
        );
        assert!(
            state.cache.node_index_for_path(&trashed).is_none(),
            "Removals made during the walk are applied again after it"
        );
        assert!(state.cache.node_index_for_path(&later).is_some());
        assert_eq!(state.cache.last_event_id(), id + 2);
        assert!(state.events_dirty && state.walk.is_none());
    }

    #[test]
    fn stalled_walks_are_set_aside_and_walked_again() {
        use everything_mac_sdk::{EventFlag, EventWatcher, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let _limit = StallLimit::set(Duration::from_millis(100));
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let mut state = State::new(SearchCache::walk_fs(&root), root.clone());
        let (events, watcher) = EventWatcher::manual();
        state.watcher = Some(watcher);
        let id = state.cache.last_event_id();
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let folder = root.join("folder");
        fs::create_dir(&folder).unwrap();
        fs::write(folder.join("a.txt"), "a").unwrap();
        let later = root.join("later.txt");
        fs::write(&later, "l").unwrap();
        // The walk stops reading, as one waiting on a cloud folder that hangs.
        let (walked, release) = hold_walk(&folder);
        let send = |path: &Path, id: u64, flag: EventFlag| {
            events
                .send(vec![FsEvent {
                    path: path.to_owned(),
                    id,
                    flag,
                }])
                .unwrap();
        };
        send(
            &folder,
            id + 1,
            EventFlag::ItemCreated | EventFlag::ItemIsDir,
        );
        send(
            &later,
            id + 2,
            EventFlag::ItemCreated | EventFlag::ItemIsFile,
        );
        let poll = |engine: &mut Engine| unsafe { reply(live::cn_poll(engine, 0, false)) };
        assert_eq!(poll(&mut engine)["walking"], true);
        walked.recv_timeout(Duration::from_secs(5)).unwrap();
        // Changes made while it waits are read when the folder is walked again.
        fs::write(folder.join("b.txt"), "b").unwrap();
        let indexed = |engine: &Engine, path: &Path| {
            engine
                .0
                .lock()
                .unwrap()
                .cache
                .node_index_for_path(path)
                .is_some()
        };
        let started = Instant::now();
        while !indexed(&engine, &later) {
            assert!(
                started.elapsed() < Duration::from_secs(5),
                "later events wait"
            );
            poll(&mut engine);
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(
            !indexed(&engine, &folder),
            "the stalled walk is never applied"
        );
        assert_eq!(poll(&mut engine)["walking"], false);
        {
            let mut state = engine.0.lock().unwrap();
            assert_eq!(state.stalled.len(), 1);
            assert_eq!(state.cache.last_event_id(), id + 2);
        }
        drop(release);
        let started = Instant::now();
        while !indexed(&engine, &folder.join("b.txt")) {
            assert!(
                started.elapsed() < Duration::from_secs(5),
                "folder walked again"
            );
            poll(&mut engine);
            std::thread::sleep(Duration::from_millis(10));
        }
        let mut state = engine.0.lock().unwrap();
        assert!(
            state
                .cache
                .node_index_for_path(&folder.join("a.txt"))
                .is_some()
        );
        assert!(state.stalled.is_empty() && state.walk.is_none());
        assert_eq!(state.cache.last_event_id(), id + 2);
    }

    #[test]
    fn large_walks_are_applied_over_several_polls() {
        use everything_mac_sdk::{EventFlag, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let mut state = State::new(SearchCache::walk_fs(&root), root.clone());
        let initial = state.cache.get_total_files();
        let id = state.cache.last_event_id() + 1;
        let folder = root.join("folder");
        for d in 0..3 {
            let dir = folder.join(format!("d{d}"));
            fs::create_dir_all(&dir).unwrap();
            for f in 0..2000 {
                fs::write(dir.join(format!("f{f}.txt")), "").unwrap();
            }
        }
        let flag = EventFlag::ItemCreated | EventFlag::ItemIsDir;
        let scan = state
            .cache
            .plan_fs_events(vec![FsEvent {
                path: folder.clone(),
                id,
                flag,
            }])
            .unwrap();
        state.walk = Some(live::start_walk(scan));
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let mut changed = false;
        let step = |engine: &Engine, changed: &mut bool| {
            let mut state = engine.0.lock().unwrap();
            // Each call runs one step: the deadline has passed.
            let wait = Instant::now() + Duration::from_secs(10);
            live::finish_walk(&mut state, wait, Instant::now(), changed)
        };
        assert!(!step(&engine, &mut changed), "more steps remain");
        {
            let mut state = engine.0.lock().unwrap();
            assert!(state.walk.is_none() && state.applying.is_some());
            assert!(state.cache.node_index_for_path(&folder).is_some());
            assert_ne!(state.cache.last_event_id(), id);
        }
        // The app trashes a file the walk read before it is applied.
        let trashed = folder.join("d2/f5.txt");
        fs::remove_file(&trashed).unwrap();
        let paths = CString::new(json!([trashed]).to_string()).unwrap();
        unsafe {
            assert_eq!(
                reply(live::cn_remove_paths(&mut engine, paths.as_ptr()))["changed"],
                false
            );
        }
        let mut steps = 1;
        while !step(&engine, &mut changed) {
            steps += 1;
            let state = engine.0.lock().unwrap();
            // Searches run between steps on an index that is whole.
            let found = state.cache.search_empty(CancellationToken::noop()).unwrap();
            assert_eq!(found.len(), state.cache.get_total_files());
            assert!(
                found
                    .iter()
                    .all(|&index| state.cache.node_path(index).is_some())
            );
        }
        assert!(changed && steps > 3, "applied in {steps} steps");
        let polled = unsafe { reply(live::cn_poll(&mut engine, 0, false)) };
        assert_eq!(polled["walking"], false);
        assert_eq!(polled["applying"], false);
        assert_eq!(polled["total"], initial + 1 + 3 + 6000 - 1);
        let mut state = engine.0.lock().unwrap();
        assert!(
            state.cache.node_index_for_path(&trashed).is_none(),
            "Removals made before the walk was applied are applied again"
        );
        assert_eq!(state.cache.last_event_id(), id);
        assert!(state.events_dirty && state.applying.is_none());
        for d in 0..3 {
            let path = folder.join(format!("d{d}/f1999.txt"));
            assert!(state.cache.node_index_for_path(&path).is_some());
        }
    }

    #[test]
    fn closing_the_engine_does_not_wait_for_a_folder_walk() {
        use everything_mac_sdk::{EventFlag, EventWatcher, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().to_path_buf();
        let mut state = State::new(SearchCache::walk_fs(&root), root.clone());
        let (events, watcher) = EventWatcher::manual();
        state.watcher = Some(watcher);
        let id = state.cache.last_event_id() + 1;
        let engine = Box::into_raw(Box::new(Engine(Arc::new(Mutex::new(state)))));
        let folder = root.join("folder");
        fs::create_dir(&folder).unwrap();
        let (walked, release) = hold_walk(&folder);
        let flag = EventFlag::ItemCreated | EventFlag::ItemIsDir;
        events
            .send(vec![FsEvent {
                path: folder,
                id,
                flag,
            }])
            .unwrap();
        unsafe {
            assert_eq!(reply(live::cn_poll(engine, 0, false))["walking"], true);
            walked.recv_timeout(Duration::from_secs(5)).unwrap();
            let started = Instant::now();
            cn_engine_close(engine);
            assert!(started.elapsed() < Duration::from_secs(1));
        }
        drop(release);
    }

    #[test]
    fn attribute_events_keep_results_and_report_metadata() {
        use everything_mac_sdk::{EventFlag, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().join("files");
        fs::create_dir(&root).unwrap();
        let file = root.join("kept.txt");
        fs::write(&file, "short").unwrap();
        let index = temp.path().join("index.db");
        SearchCache::walk_fs(&root)
            .flush_snapshot_to_file(&index)
            .unwrap();
        let index = CString::new(index.to_str().unwrap()).unwrap();
        let query = CString::new("kept").unwrap();
        let empty = CString::new("").unwrap();
        unsafe {
            let mut engine = ptr::null_mut();
            assert_eq!(
                reply(cn_engine_open(index.as_ptr(), &mut engine))["status"],
                "ok"
            );
            let request = cn_request_new();
            let searched = reply(cn_search(
                engine,
                request,
                1,
                query.as_ptr(),
                empty.as_ptr(),
                false,
            ));
            cn_request_free(request);
            assert_eq!(searched["total"], 1);
            fs::write(&file, "longer contents").unwrap();
            {
                let mut state = (*engine).0.lock().unwrap();
                let id = state.cache.last_event_id() + 1;
                let flag = EventFlag::ItemModified | EventFlag::ItemIsFile;
                let events = vec![FsEvent {
                    path: file.clone(),
                    id,
                    flag,
                }];
                assert!(!state.cache.handle_fs_events(events).unwrap());
            }
            let polled = reply(live::cn_poll(engine, 0, false));
            assert_eq!(polled["changed"], false);
            assert_eq!(polled["metadata_changed"], true);
            // The displayed generation stays valid and shows the new size.
            let rows = reply(cn_rows(engine, 1, 0, 128));
            assert_eq!(rows["status"], "ok");
            assert_eq!(rows["rows"][0]["size"], 15);
            assert_eq!(
                reply(live::cn_poll(engine, 0, false))["metadata_changed"],
                false
            );
            cn_engine_close(engine);
        }
    }

    #[test]
    fn date_index_backfills_legacy_snapshots_persists_and_tracks_events() {
        use everything_mac_sdk::{EventFlag, FsEvent};
        use std::time::{Duration, UNIX_EPOCH};
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().join("files");
        fs::create_dir(&root).unwrap();
        let file = root.join("date-target.txt");
        fs::write(&file, "original").unwrap();
        fs::File::options()
            .write(true)
            .open(&file)
            .unwrap()
            .set_times(
                fs::FileTimes::new().set_modified(UNIX_EPOCH + Duration::from_secs(1_600_000_000)),
            )
            .unwrap();
        let created = fs::symlink_metadata(&file)
            .unwrap()
            .created()
            .unwrap()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_secs();
        let old = temp.path().join("legacy.db");
        SearchCache::walk_fs(&root)
            .flush_snapshot_to_file(&old)
            .unwrap();
        let old_bytes = fs::read(&old).unwrap();
        let source = CString::new(old.to_str().unwrap()).unwrap();
        let destination = CString::new(temp.path().join("native.db").to_str().unwrap()).unwrap();
        let query = CString::new("date-target").unwrap();
        let empty = CString::new("").unwrap();
        unsafe {
            let mut engine = ptr::null_mut();
            assert_eq!(
                reply(cn_engine_open(source.as_ptr(), &mut engine))["status"],
                "ok"
            );
            let search = |generation| {
                let request = cn_request_new();
                assert_eq!(
                    reply(cn_search(
                        engine,
                        request,
                        generation,
                        query.as_ptr(),
                        empty.as_ptr(),
                        false
                    ))["total"],
                    1
                );
                cn_request_free(request);
                reply(cn_rows(engine, generation, 0, 128))["rows"][0].clone()
            };
            // All five sorts must leave unindexed metadata alone, including dates.
            for (i, key) in ["filename", "fullPath", "size", "mtime", "ctime"]
                .iter()
                .enumerate()
            {
                let sort = CString::new(format!(r#"{{"key":"{key}","direction":"asc"}}"#)).unwrap();
                assert_eq!(reply(live::cn_sort(engine, sort.as_ptr()))["status"], "ok");
                assert_eq!(search(i as u64 + 1)["metadata_loaded"], false);
            }
            // Backfill also works with FSEvents paused; no watcher is needed for migration.
            assert_eq!(
                reply(live::cn_watch(engine, false, destination.as_ptr()))["status"],
                "ok"
            );
            let started = Instant::now();
            let mut metadata_changed = false;
            loop {
                let polled = reply(live::cn_poll(engine, 0, false));
                // Backfilled dates must not invalidate the displayed results.
                assert_eq!(polled["changed"], false);
                metadata_changed |= polled["metadata_changed"] == true;
                if polled["metadata_indexing"] == false {
                    break;
                }
                assert!(started.elapsed() < Duration::from_secs(3));
                std::thread::sleep(Duration::from_millis(5));
            }
            assert!(metadata_changed);
            let rows = reply(cn_rows(engine, 5, 0, 128));
            assert_eq!(rows["status"], "ok");
            assert_eq!(rows["rows"][0]["modified"], 1_600_000_000_u64);
            let row = search(10);
            assert_eq!(row["modified"], 1_600_000_000_u64);
            assert_eq!(row["created"], created);
            let (identity, stale_metadata) = {
                let mut state = (*engine).0.lock().unwrap();
                let id = state.cache.node_index_for_path(&file).unwrap();
                (
                    state.cache.node_identity(id).unwrap(),
                    state.cache.expand_cached_file_nodes(&[id])[0].metadata,
                )
            };
            fs::write(&file, "modified contents").unwrap();
            fs::File::options()
                .write(true)
                .open(&file)
                .unwrap()
                .set_times(
                    fs::FileTimes::new()
                        .set_modified(UNIX_EPOCH + Duration::from_secs(1_700_000_000)),
                )
                .unwrap();
            {
                let mut state = (*engine).0.lock().unwrap();
                let event_id = state.cache.last_event_id() + 1;
                state
                    .cache
                    .handle_fs_events(vec![FsEvent {
                        path: file.clone(),
                        id: event_id,
                        flag: EventFlag::ItemModified,
                    }])
                    .unwrap();
                assert!(
                    !state
                        .cache
                        .store_indexed_metadata(&[(identity, stale_metadata)]),
                    "A late background read must not overwrite a newer event"
                );
                state.dirty = true;
            }
            let updated = search(11);
            assert_eq!(updated["modified"], 1_700_000_000_u64);
            assert_eq!(updated["created"], created);
            assert_eq!(reply(live::cn_checkpoint(engine, true))["status"], "ok");
            cn_engine_close(engine);
            assert_eq!(fs::read(&old).unwrap(), old_bytes);
            fs::remove_file(&file).unwrap();
            let mut reopened = ptr::null_mut();
            assert_eq!(
                reply(cn_engine_open(destination.as_ptr(), &mut reopened))["status"],
                "ok"
            );
            let sort = CString::new(r#"{"key":"ctime","direction":"asc"}"#).unwrap();
            assert_eq!(
                reply(live::cn_sort(reopened, sort.as_ptr()))["status"],
                "ok"
            );
            let request = cn_request_new();
            assert_eq!(
                reply(cn_search(
                    reopened,
                    request,
                    1,
                    query.as_ptr(),
                    empty.as_ptr(),
                    false
                ))["total"],
                1
            );
            cn_request_free(request);
            let restored = reply(cn_rows(reopened, 1, 0, 128))["rows"][0].clone();
            assert_eq!(restored["created"], created);
            assert_eq!(restored["modified"], 1_700_000_000_u64);
            assert!(
                (*reopened)
                    .0
                    .lock()
                    .unwrap()
                    .cache
                    .pending_metadata_ids()
                    .is_empty()
            );
            cn_engine_close(reopened);
        }
    }

    #[test]
    fn scan_cancellation_returns_while_filesystem_work_is_blocked() {
        let _lock = TEST_LOCK.lock().unwrap();
        let token = CancellationToken::new_scan();
        let (started, ready) = std::sync::mpsc::channel();
        let (release, blocked) = std::sync::mpsc::channel();
        let (done, result) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let answer = live::cancellable_scan(token, move || {
                started.send(()).unwrap();
                blocked.recv().unwrap();
                42
            });
            done.send(answer).unwrap();
        });
        ready
            .recv_timeout(std::time::Duration::from_secs(2))
            .unwrap();
        live::cn_cancel_scan();
        assert_eq!(
            result
                .recv_timeout(std::time::Duration::from_secs(2))
                .unwrap()
                .unwrap(),
            None
        );
        let current = CancellationToken::new_scan();
        assert!(live::cancellable_scan(current, || 0).is_err());
        release.send(()).unwrap();
        let start = Instant::now();
        loop {
            if let Ok(value) = live::cancellable_scan(current, || 7) {
                assert_eq!(value, Some(7));
                break;
            }
            assert!(start.elapsed() < std::time::Duration::from_secs(2));
            std::thread::yield_now();
        }
    }

    #[test]
    fn selection_remap_keeps_sparse_matches_in_new_result_order() {
        let _lock = TEST_LOCK.lock().unwrap();
        let tmp = tempfile::tempdir().unwrap();
        let paths = ["a", "b", "c", "d", "e"].map(|name| tmp.path().join(name));
        for path in &paths {
            fs::write(path, []).unwrap();
        }
        let cache = SearchCache::walk_fs(tmp.path());
        let ids = paths
            .each_ref()
            .map(|path| cache.node_index_for_path(path).unwrap());
        let mut state = State::new(cache, tmp.path().to_owned());
        state.generation = 1;
        state.results = ids.to_vec();
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        unsafe {
            let selected = reply(live::cn_select(
                &mut engine,
                1,
                c"[[0,1],[2,3],[4,5]]".as_ptr(),
                c"null".as_ptr(),
            ));
            assert_eq!(selected["selection_count"], 3);
            // The new query hides a, and moves e and c past unselected rows.
            {
                let mut state = engine.0.lock().unwrap();
                state.results = vec![ids[1], ids[4], ids[3], ids[2]];
                state.generation = 2;
            }
            let restored = reply(live::cn_selected(&mut engine, 2, true));
            assert_eq!(restored["ranges"], json!([[1, 2], [3, 4]]));
            assert_eq!(restored["paths"], json!([paths[4], paths[2]]));
        }
    }

    #[test]
    fn selection_remap_tracks_ids_but_rejects_reused_nodes() {
        use everything_mac_sdk::{EventFlag, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let tmp = tempfile::tempdir().unwrap();
        let a = tmp.path().join("a.txt");
        let b = tmp.path().join("b.txt");
        fs::write(&a, b"a").unwrap();
        fs::write(&b, b"b").unwrap();
        let cache = SearchCache::walk_fs(tmp.path());
        let a_id = cache.node_index_for_path(&a).unwrap();
        let b_id = cache.node_index_for_path(&b).unwrap();
        let mut state = State::new(cache, tmp.path().to_owned());
        state.results = vec![a_id, b_id];
        state.generation = 1;
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let ranges = CString::new("[[0,1]]").unwrap();
        let cached = CString::new("null").unwrap();
        unsafe {
            assert_eq!(
                reply(live::cn_select(
                    &mut engine,
                    1,
                    ranges.as_ptr(),
                    cached.as_ptr()
                ))["selection_count"],
                1
            );
            {
                let mut state = engine.0.lock().unwrap();
                state.results.reverse();
                state.generation = 2;
            }
            let restored = reply(live::cn_selected(&mut engine, 2, true));
            assert_eq!(restored["ranges"], json!([[1, 2]]));
            assert_eq!(restored["paths"], json!([a]));
            // Delete the selected file; a new file then reuses its slab slot.
            fs::remove_file(&a).unwrap();
            let c = tmp.path().join("c.txt");
            fs::write(&c, b"c").unwrap();
            {
                let mut state = engine.0.lock().unwrap();
                let id = state.cache.last_event_id() + 1;
                // Separate batches: one batch frees removed slots after adding.
                for (path, id, flag) in [
                    (&a, id, EventFlag::ItemRemoved),
                    (&c, id + 1, EventFlag::ItemCreated),
                ] {
                    let events = vec![FsEvent {
                        path: path.clone(),
                        id,
                        flag: flag | EventFlag::ItemIsFile,
                    }];
                    state.cache.handle_fs_events(events).unwrap();
                }
                let c_id = state.cache.node_index_for_path(&c).unwrap();
                assert_eq!(c_id, a_id, "the new file reuses the selected slot");
                state.results = vec![c_id, b_id];
                state.generation = 3;
            }
            // Neither an action nor the remap targets the file in the reused slot.
            assert_eq!(
                reply(live::cn_selection_paths(&mut engine, 0))["status"],
                "error"
            );
            let restored = reply(live::cn_selected(&mut engine, 3, true));
            assert_eq!(restored["selection_count"], 0);
            assert_eq!(restored["ranges"], json!([]));
            assert_eq!(
                reply(live::cn_selection_paths(&mut engine, 0))["paths"],
                json!([])
            );
        }
    }

    #[test]
    fn small_selections_survive_folder_rescans_and_transfer_only_found_files() {
        use everything_mac_sdk::{EventFlag, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let tmp = tempfile::tempdir().unwrap();
        let dir = tmp.path().join("dir");
        fs::create_dir(&dir).unwrap();
        let a = dir.join("a.txt");
        let b = dir.join("b.txt");
        fs::write(&a, b"a").unwrap();
        fs::write(&b, b"b").unwrap();
        let cache = SearchCache::walk_fs(tmp.path());
        let a_id = cache.node_index_for_path(&a).unwrap();
        let mut state = State::new(cache, tmp.path().to_owned());
        state.results = vec![a_id];
        state.generation = 1;
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let ranges = CString::new("[[0,1]]").unwrap();
        let cached = CString::new("null").unwrap();
        unsafe {
            let selected = reply(live::cn_select(
                &mut engine,
                1,
                ranges.as_ptr(),
                cached.as_ptr(),
            ));
            assert_eq!(selected["selection_count"], 1);
            // A structural event re-creates the folder's nodes in new slots.
            {
                let mut state = engine.0.lock().unwrap();
                let id = state.cache.last_event_id() + 1;
                let flag = EventFlag::ItemCreated | EventFlag::ItemIsDir;
                let events = vec![FsEvent {
                    path: dir.clone(),
                    id,
                    flag,
                }];
                state.cache.handle_fs_events(events).unwrap();
                let a_now = state.cache.node_index_for_path(&a).unwrap();
                let b_now = state.cache.node_index_for_path(&b).unwrap();
                state.results = vec![b_now, a_now];
                state.generation = 2;
            }
            let restored = reply(live::cn_selected(&mut engine, 2, true));
            assert_eq!(restored["ranges"], json!([[1, 2]]));
            assert_eq!(restored["paths"], json!([a]));
            assert_eq!(
                reply(live::cn_selection_paths(&mut engine, 0))["paths"],
                json!([a])
            );
            // A rescan that no longer finds the file transfers an empty selection
            // instead of one that fails every action.
            fs::remove_file(&a).unwrap();
            let replacement = State::new(SearchCache::walk_fs(tmp.path()), tmp.path().to_owned());
            let mut replacement = Engine(Arc::new(Mutex::new(replacement)));
            assert_eq!(
                reply(live::cn_transfer_selection(&mut engine, &mut replacement))["status"],
                "ok"
            );
            let transferred = reply(live::cn_selection_paths(&mut replacement, 0));
            assert_eq!(transferred["status"], "ok");
            assert_eq!(transferred["paths"], json!([]));
        }
    }

    #[test]
    fn a_rescan_replaces_a_faulted_engine_without_its_selection() {
        let _lock = TEST_LOCK.lock().unwrap();
        let tmp = tempfile::tempdir().unwrap();
        let a = tmp.path().join("a.txt");
        fs::write(&a, b"a").unwrap();
        let cache = SearchCache::walk_fs(tmp.path());
        let a_id = cache.node_index_for_path(&a).unwrap();
        let mut state = State::new(cache, tmp.path().to_owned());
        state.results = vec![a_id];
        state.generation = 1;
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let ranges = CString::new("[[0,1]]").unwrap();
        let cached = CString::new("null").unwrap();
        unsafe {
            let selected = reply(live::cn_select(
                &mut engine,
                1,
                ranges.as_ptr(),
                cached.as_ptr(),
            ));
            assert_eq!(selected["selection_count"], 1);
            // Polls stop during a rescan, so nothing recovers the engine before the
            // finished rescan replaces it.
            let shared = engine.0.clone();
            let _ = std::thread::spawn(move || {
                let _state = shared.lock().unwrap();
                panic!("a search panicked during the rescan");
            })
            .join();
            assert!(engine.0.is_poisoned());
            let replacement = State::new(SearchCache::walk_fs(tmp.path()), tmp.path().to_owned());
            let mut replacement = Engine(Arc::new(Mutex::new(replacement)));
            assert_eq!(
                reply(live::cn_transfer_selection(&mut engine, &mut replacement))["status"],
                "ok"
            );
            let transferred = reply(live::cn_selection_paths(&mut replacement, 0));
            assert_eq!(transferred["status"], "ok");
            assert_eq!(transferred["paths"], json!([]));
        }
    }

    #[test]
    fn the_apps_own_saves_are_not_indexed_through_a_symlinked_folder() {
        use everything_mac_sdk::{EventFlag, EventWatcher, FsEvent, current_event_id};
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let real = root.join("real");
        fs::create_dir(&real).unwrap();
        std::os::unix::fs::symlink(&real, root.join("link")).unwrap();
        let mut engine = Engine(Arc::new(Mutex::new(State::new(
            SearchCache::walk_fs(&root),
            root.clone(),
        ))));
        let checkpoint = CString::new(root.join("link/index.db").to_str().unwrap()).unwrap();
        unsafe {
            assert_eq!(
                reply(live::cn_watch(&mut engine, false, checkpoint.as_ptr()))["status"],
                "ok"
            );
        }
        // FSEvents reports a save under the folder's resolved path.
        let saved = real.join("index.db");
        fs::write(&saved, "x").unwrap();
        let (events, watcher) = EventWatcher::manual();
        engine.0.lock().unwrap().watcher = Some(watcher);
        let created = EventFlag::ItemCreated | EventFlag::ItemIsFile;
        events
            .send(vec![FsEvent {
                path: saved.clone(),
                id: current_event_id(),
                flag: created,
            }])
            .unwrap();
        let polled = unsafe { reply(live::cn_poll(&mut engine, 0, false)) };
        assert_eq!(polled["changed"], false);
        // Folders inside it, such as an indexed folder, are not the app's own.
        let nested = real.join("files");
        fs::create_dir(&nested).unwrap();
        fs::write(nested.join("user.txt"), "x").unwrap();
        events
            .send(vec![FsEvent {
                path: nested.join("user.txt"),
                id: current_event_id(),
                flag: created,
            }])
            .unwrap();
        let polled = unsafe { reply(live::cn_poll(&mut engine, 0, false)) };
        assert_eq!(polled["changed"], true);
        assert!(
            engine
                .0
                .lock()
                .unwrap()
                .cache
                .node_index_for_path(&saved)
                .is_none()
        );
    }

    #[test]
    fn trash_gets_selected_items_that_no_selected_folder_holds() {
        let _lock = TEST_LOCK.lock().unwrap();
        let tmp = tempfile::tempdir().unwrap();
        let folder = tmp.path().join("folder");
        let sub = folder.join("sub");
        fs::create_dir_all(&sub).unwrap();
        let inside = folder.join("inside.txt");
        let deeper = sub.join("deeper.txt");
        let other = tmp.path().join("other.txt");
        for file in [&inside, &deeper, &other] {
            fs::write(file, "x").unwrap();
        }
        let cache = SearchCache::walk_fs(tmp.path());
        let ids = [&deeper, &folder, &other, &sub, &inside]
            .map(|path| cache.node_index_for_path(path).unwrap());
        let mut state = State::new(cache, tmp.path().to_owned());
        state.results = ids.to_vec();
        state.generation = 1;
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let ranges = CString::new("[[0,5]]").unwrap();
        let cached = CString::new("null").unwrap();
        unsafe {
            let selected = reply(live::cn_select(
                &mut engine,
                1,
                ranges.as_ptr(),
                cached.as_ptr(),
            ));
            assert_eq!(selected["selection_count"], 5);
            let top = reply(live::cn_selection_top_paths(&mut engine, 0));
            assert_eq!(top["status"], "ok");
            assert_eq!(top["paths"], json!([folder, other]));
            assert_eq!(top["selection_count"], 2);
            // A limit below the top-level count returns only the count so callers can confirm first.
            let limited = reply(live::cn_selection_top_paths(&mut engine, 1));
            assert_eq!(limited["status"], "ok");
            assert_eq!(limited["selection_count"], 2);
            assert!(limited.get("paths").is_none());
            // Other actions still get every selected item.
            assert_eq!(
                reply(live::cn_selection_paths(&mut engine, 0))["paths"]
                    .as_array()
                    .unwrap()
                    .len(),
                5
            );
        }
    }

    #[test]
    fn dropped_events_are_replayed_from_the_history_unless_replays_stall() {
        use everything_mac_sdk::{EventFlag, EventWatcher, FsEvent, current_event_id};
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let kept = root.join("kept.txt");
        fs::write(&kept, "x").unwrap();
        let mut engine = Engine(Arc::new(Mutex::new(State::new(
            SearchCache::walk_fs(&root),
            root.clone(),
        ))));
        // Events the test sends itself, in place of the watcher a replay starts.
        let inject = |engine: &mut Engine, batches: Vec<Vec<FsEvent>>| {
            let (sender, watcher) = EventWatcher::manual();
            engine.0.lock().unwrap().watcher = Some(watcher);
            for batch in batches {
                sender.send(batch).unwrap();
            }
            let polled = unsafe { reply(live::cn_poll(engine, 0, false)) };
            assert_eq!(polled["status"], "ok");
            // A replay replaces the watcher, closing the test's channel.
            (polled["needs_rescan"] == true, sender.send(vec![]).is_err())
        };
        let dropped = || FsEvent {
            path: root.clone(),
            id: current_event_id(),
            flag: EventFlag::UserDropped | EventFlag::MustScanSubDirs,
        };
        // An applied change moves the history position on; its ID must exist.
        let progress = |engine: &mut Engine| {
            let last = engine.0.lock().unwrap().cache.last_event_id();
            let started = Instant::now();
            while current_event_id() <= last {
                assert!(started.elapsed() < Duration::from_secs(10));
                fs::write(&kept, "y").unwrap();
                std::thread::sleep(Duration::from_millis(20));
            }
            vec![FsEvent {
                path: kept.clone(),
                id: current_event_id(),
                flag: EventFlag::ItemModified | EventFlag::ItemIsFile,
            }]
        };
        let from = engine.0.lock().unwrap().cache.last_event_id();
        assert_eq!(inject(&mut engine, vec![vec![dropped()]]), (false, true));
        {
            let state = engine.0.lock().unwrap();
            assert_eq!((state.replay_from, state.replays), (Some(from), 1));
            assert!(state.watcher.is_some());
        }
        // A replay that applies events and then drops some again replays again.
        let applied = progress(&mut engine);
        assert_eq!(
            inject(&mut engine, vec![applied, vec![dropped()]]),
            (false, true)
        );
        assert_eq!(engine.0.lock().unwrap().replays, 2);
        // Finishing the replayed history allows later bursts their own replays.
        let history_done = vec![FsEvent {
            path: root.clone(),
            id: 0,
            flag: EventFlag::HistoryDone,
        }];
        assert_eq!(inject(&mut engine, vec![history_done]), (false, false));
        assert_eq!(engine.0.lock().unwrap().replays, 0);
        // Dropping again before applying anything means the replay is not keeping up.
        let applied = progress(&mut engine);
        assert_eq!(
            inject(&mut engine, vec![applied, vec![dropped()]]),
            (false, true)
        );
        assert!(inject(&mut engine, vec![vec![dropped()]]).0);
        let state = engine.0.lock().unwrap();
        assert!(state.needs_rescan && state.watcher.is_none());
    }

    #[test]
    #[ignore = "set EVERYTHING_MAC_SELECTION_INDEX to a read-only snapshot for timing"]
    fn selection_refresh_probe() {
        let _lock = TEST_LOCK.lock().unwrap();
        let path = CString::new(std::env::var("EVERYTHING_MAC_SELECTION_INDEX").unwrap()).unwrap();
        let empty = CString::new("").unwrap();
        let ranges = CString::new("[[0,1]]").unwrap();
        let cached = CString::new("null").unwrap();
        unsafe {
            let mut engine = ptr::null_mut();
            assert_eq!(
                reply(cn_engine_open(path.as_ptr(), &mut engine))["status"],
                "ok"
            );
            for generation in 1..=6 {
                let request = cn_request_new();
                let result = reply(cn_search(
                    engine,
                    request,
                    generation,
                    empty.as_ptr(),
                    empty.as_ptr(),
                    false,
                ));
                cn_request_free(request);
                assert_eq!(result["status"], "ok");
                if generation == 1 {
                    assert_eq!(
                        reply(live::cn_select(
                            engine,
                            generation,
                            ranges.as_ptr(),
                            cached.as_ptr()
                        ))["selection_count"],
                        1
                    );
                } else {
                    let start = Instant::now();
                    let selected = reply(live::cn_selected(engine, generation, false));
                    let elapsed = start.elapsed();
                    assert_eq!(selected["selection_count"], 1);
                    println!(
                        "results={}, selection_refresh_ms={:.3}",
                        result["total"],
                        elapsed.as_secs_f64() * 1000.0
                    );
                }
            }
            cn_engine_close(engine);
        }
    }

    #[test]
    fn bridge_owns_buffers_pages_results_and_rejects_stale_work() {
        let _lock = TEST_LOCK.lock().unwrap();
        let tmp = tempfile::tempdir().unwrap();
        for i in 0..300 {
            fs::write(tmp.path().join(format!("résumé-{i}.txt")), b"x").unwrap();
        }
        let path = tmp.path().join("snapshot");
        SearchCache::walk_fs(tmp.path())
            .flush_snapshot_to_file(&path)
            .unwrap();
        let before = fs::read(&path).unwrap();
        let cpath = CString::new(path.to_str().unwrap()).unwrap();
        let query = CString::new("résumé").unwrap();
        let empty = CString::new("").unwrap();
        unsafe {
            let mut engine = ptr::null_mut();
            assert_eq!(
                reply(cn_engine_open(cpath.as_ptr(), &mut engine))["status"],
                "ok"
            );
            let old = cn_request_new();
            let current = cn_request_new();
            assert_eq!(
                reply(cn_search(
                    engine,
                    old,
                    1,
                    query.as_ptr(),
                    empty.as_ptr(),
                    false
                ))["status"],
                "cancelled"
            );
            let result = reply(cn_search(
                engine,
                current,
                2,
                query.as_ptr(),
                empty.as_ptr(),
                false,
            ));
            assert_eq!(result["total"], 300);
            assert_eq!(reply(cn_rows(engine, 1, 0, 10))["status"], "stale");
            let page = reply(cn_rows(engine, 2, 0, usize::MAX));
            assert_eq!(page["rows"].as_array().unwrap().len(), 256);
            assert_eq!(
                reply(cn_rows(engine, 2, 290, 128))["rows"]
                    .as_array()
                    .unwrap()
                    .len(),
                10
            );
            assert!(
                reply(cn_rows(engine, 2, usize::MAX, 128))["rows"]
                    .as_array()
                    .unwrap()
                    .is_empty()
            );
            let ranges = CString::new("[[0,300]]").unwrap();
            let no_paths = CString::new("null").unwrap();
            // C clients may supply overlaps, duplicates, empty and unordered ranges.
            // The selected identities and sampled paths must match the sorted union.
            let select = |ranges: &str| {
                let ranges = CString::new(ranges).unwrap();
                reply(live::cn_select(engine, 2, ranges.as_ptr(), no_paths.as_ptr()))
            };
            let canonical = select("[[0,5],[9,12],[298,300]]");
            assert_eq!(canonical["selection_count"], 10);
            assert_eq!(
                select("[[298,300],[10,12],[4,4],[1,4],[0,2],[9,11],[3,5],[1,4],[300,300]]"),
                canonical
            );
            assert_eq!(
                reply(live::cn_selected(engine, 2, false))["ranges"],
                json!([[0, 5], [9, 12], [298, 300]])
            );
            for invalid in ["[[8,3]]".to_owned(), format!("[[0,{}]]", usize::MAX)] {
                assert_eq!(select(&invalid)["status"], "error");
                assert_eq!(reply(live::cn_selection_paths(engine, 0))["paths"], json!([]));
            }
            let selected = reply(live::cn_select(
                engine,
                2,
                ranges.as_ptr(),
                no_paths.as_ptr(),
            ));
            assert_eq!(selected["selection_count"], 300);
            assert_eq!(selected["paths"].as_array().unwrap().len(), 128);
            let restored = reply(live::cn_selected(engine, 2, false));
            assert_eq!(restored["ranges"], json!([[0, 300]]));
            assert_eq!(restored["selection_count"], 300);
            assert_eq!(restored["paths"].as_array().unwrap().len(), 128);
            // A removed result is pruned during restoration, without a second
            // cn_select round trip or resurrecting it when it appears again.
            let removed = {
                let mut state = (*engine).0.lock().unwrap();
                state.generation = 3;
                state.results.remove(0)
            };
            assert_eq!(
                reply(live::cn_selected(engine, 3, false))["selection_count"],
                299
            );
            {
                let mut state = (*engine).0.lock().unwrap();
                state.generation = 4;
                state.results.insert(0, removed);
            }
            assert_eq!(
                reply(live::cn_selected(engine, 4, false))["selection_count"],
                299
            );
            // A queued filesystem poll may invalidate rows before a selection lookup.
            {
                let mut state = (*engine).0.lock().unwrap();
                state.generation = 0;
                state.results.clear();
            }
            let action = reply(live::cn_selection_paths(engine, 0));
            assert_eq!(action["status"], "ok");
            assert_eq!(action["paths"].as_array().unwrap().len(), 299);
            assert_eq!(
                reply(live::cn_selection_paths(engine, 5))["paths"]
                    .as_array()
                    .unwrap()
                    .len(),
                5
            );
            // Identities that cannot be verified (from another cache, without a
            // path to fall back on) never become action targets.
            let saved = {
                let mut state = (*engine).0.lock().unwrap();
                state.selection_instance = 0;
                std::mem::take(&mut state.selection_paths)
            };
            assert_eq!(
                reply(live::cn_selection_paths(engine, 0))["status"],
                "error"
            );
            {
                let mut state = (*engine).0.lock().unwrap();
                state.selection_instance = state.cache.instance();
                state.selection_paths = saved;
            }
            let mut replacement = ptr::null_mut();
            assert_eq!(
                reply(cn_engine_open(cpath.as_ptr(), &mut replacement))["status"],
                "ok"
            );
            assert_eq!(
                reply(live::cn_transfer_selection(engine, replacement))["status"],
                "ok"
            );
            assert_eq!(
                reply(live::cn_selection_paths(replacement, 0))["paths"]
                    .as_array()
                    .unwrap()
                    .len(),
                299
            );
            assert!(
                reply(live::cn_selection_paths(engine, 0))["paths"]
                    .as_array()
                    .unwrap()
                    .is_empty()
            );
            assert_eq!(
                reply(live::cn_transfer_selection(replacement, engine))["status"],
                "ok"
            );
            cn_engine_close(replacement);
            assert_eq!(
                reply(live::cn_select(
                    engine,
                    2,
                    ranges.as_ptr(),
                    no_paths.as_ptr()
                ))["status"],
                "stale"
            );
            assert!(
                reply(live::cn_selected(engine, 0, true))["paths"]
                    .as_array()
                    .unwrap()
                    .is_empty()
            );
            assert!(
                reply(live::cn_selection_paths(engine, 0))["paths"]
                    .as_array()
                    .unwrap()
                    .is_empty()
            );
            cn_cancel();
            assert_eq!(
                reply(cn_search(
                    engine,
                    current,
                    3,
                    query.as_ptr(),
                    empty.as_ptr(),
                    false
                ))["status"],
                "cancelled"
            );
            cn_request_free(old);
            cn_request_free(current);
            cn_engine_close(engine);
            let mut invalid = ptr::null_mut();
            let missing = CString::new(tmp.path().join("missing").to_str().unwrap()).unwrap();
            assert_eq!(
                reply(cn_engine_open(missing.as_ptr(), &mut invalid))["status"],
                "error"
            );
            assert!(invalid.is_null());
        }
        assert_eq!(fs::read(&path).unwrap(), before);
        let panic = guarded(|| panic!("contained test panic"));
        unsafe {
            let panic = reply(panic);
            assert_eq!(panic["status"], "error");
            assert!(
                panic["error"]
                    .as_str()
                    .unwrap()
                    .contains("(contained test panic)")
            );
        }
    }
    #[test]
    fn scan_sort_selection_and_checkpoint_preserve_source_and_reject_cancelled_scan() {
        use super::live::*;
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().join("files");
        fs::create_dir(&root).unwrap();
        fs::write(root.join("alpha.txt"), b"short").unwrap();
        fs::write(root.join("beta.txt"), b"longer file").unwrap();
        let root = root.canonicalize().unwrap();
        let croot = CString::new(root.to_str().unwrap()).unwrap();
        let empty_array = CString::new("[]").unwrap();
        let source = temp.path().join("original.db");
        SearchCache::walk_fs(&root)
            .flush_snapshot_to_file(&source)
            .unwrap();
        let before = fs::read(&source).unwrap();
        unsafe {
            let mut engine = ptr::null_mut();
            let old = cn_scan_request_new();
            cn_cancel_scan();
            assert_eq!(
                reply(cn_scan(
                    croot.as_ptr(),
                    empty_array.as_ptr(),
                    empty_array.as_ptr(),
                    empty_array.as_ptr(),
                    old,
                    &mut engine
                ))["status"],
                "cancelled"
            );
            assert!(engine.is_null());
            cn_request_free(old);
            let request = cn_scan_request_new();
            assert_eq!(
                reply(cn_scan(
                    croot.as_ptr(),
                    empty_array.as_ptr(),
                    empty_array.as_ptr(),
                    empty_array.as_ptr(),
                    request,
                    &mut engine
                ))["status"],
                "ok"
            );
            cn_request_free(request);
            let sort = CString::new(r#"{"key":"size","direction":"desc"}"#).unwrap();
            assert_eq!(reply(cn_sort(engine, sort.as_ptr()))["status"], "ok");
            let query = CString::new(".txt").unwrap();
            let empty = CString::new("").unwrap();
            let request = cn_request_new();
            assert_eq!(
                reply(cn_search(
                    engine,
                    request,
                    7,
                    query.as_ptr(),
                    empty.as_ptr(),
                    false
                ))["total"],
                2
            );
            cn_request_free(request);
            let page = reply(cn_rows(engine, 7, 0, 128));
            assert!(
                page["rows"][0]["path"]
                    .as_str()
                    .unwrap()
                    .ends_with("beta.txt")
            );
            let ranges = CString::new("[[0,1]]").unwrap();
            let null_cached = CString::new("null").unwrap();
            let selected = reply(cn_select(engine, 7, ranges.as_ptr(), null_cached.as_ptr()));
            assert_eq!(selected["status"], "ok");
            assert_eq!(selected["selection_count"], 1);
            let mapped = reply(cn_selected(engine, 7, false));
            assert_eq!(mapped["ranges"], json!([[0, 1]]));
            let paths = reply(cn_selection_paths(engine, 0));
            assert_eq!(paths["paths"], selected["paths"]);
            assert_eq!(
                reply(cn_select(engine, 6, ranges.as_ptr(), null_cached.as_ptr()))["status"],
                "stale"
            );
            assert_eq!(reply(cn_selected(engine, 6, false))["status"], "stale");
            let checkpoint = temp.path().join("native/index.db");
            let destination = CString::new(checkpoint.to_str().unwrap()).unwrap();
            assert_eq!(
                reply(cn_watch(engine, false, destination.as_ptr()))["status"],
                "ok"
            );
            assert_eq!(reply(cn_checkpoint(engine, true))["status"], "ok");
            cn_engine_close(engine);
            assert_eq!(fs::read(&source).unwrap(), before);
            let mut reopened = ptr::null_mut();
            assert_eq!(
                reply(cn_engine_open(destination.as_ptr(), &mut reopened))["status"],
                "ok"
            );
            cn_engine_close(reopened);
        }
    }

    #[test]
    fn checkpoint_stays_behind_stalled_walks_until_retries_finish() {
        use everything_mac_sdk::{EventFlag, EventWatcher, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let _limit = StallLimit::set(Duration::from_millis(80));
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let checkpoint = temp.path().join("state/index.db");
        let mut state = State::new(SearchCache::walk_fs(&root), root.clone());
        let (events, watcher) = EventWatcher::manual();
        state.watcher = Some(watcher);
        state.checkpoint = Some(checkpoint.clone());
        let id = state.cache.last_event_id();
        let mut engine = Engine(Arc::new(Mutex::new(state)));

        let folder1 = root.join("folder1");
        let folder2 = root.join("folder2");
        let later = root.join("later.txt");
        fs::create_dir(&folder1).unwrap();
        fs::write(folder1.join("a.txt"), "a").unwrap();
        fs::create_dir(&folder2).unwrap();
        fs::write(folder2.join("b.txt"), "b").unwrap();
        fs::write(&later, "later").unwrap();

        let (walked1, release1) = hold_walk(&folder1);
        let send = |path: &Path, event_id: u64, flag: EventFlag| {
            events
                .send(vec![FsEvent {
                    path: path.to_owned(),
                    id: event_id,
                    flag,
                }])
                .unwrap();
        };
        send(
            &folder1,
            id + 1,
            EventFlag::ItemCreated | EventFlag::ItemIsDir,
        );
        send(
            &later,
            id + 2,
            EventFlag::ItemCreated | EventFlag::ItemIsFile,
        );
        let poll = |engine: &mut Engine| unsafe { reply(live::cn_poll(engine, 0, false)) };
        assert_eq!(poll(&mut engine)["walking"], true);
        walked1.recv_timeout(Duration::from_secs(5)).unwrap();

        let indexed = |engine: &Engine, path: &Path| {
            engine
                .0
                .lock()
                .unwrap()
                .cache
                .node_index_for_path(path)
                .is_some()
        };
        let started = Instant::now();
        while !indexed(&engine, &later) {
            assert!(started.elapsed() < Duration::from_secs(5));
            poll(&mut engine);
            std::thread::sleep(Duration::from_millis(10));
        }

        // Stall a second folder after cursor has already moved to id + 2.
        let (walked2, release2) = hold_walk(&folder2);
        send(
            &folder2,
            id + 3,
            EventFlag::ItemCreated | EventFlag::ItemIsDir,
        );
        assert_eq!(poll(&mut engine)["walking"], true);
        walked2.recv_timeout(Duration::from_secs(5)).unwrap();
        let started = Instant::now();
        while engine.0.lock().unwrap().stalled.len() < 2 {
            assert!(started.elapsed() < Duration::from_secs(5));
            poll(&mut engine);
            std::thread::sleep(Duration::from_millis(10));
        }

        // Checkpoint while stalled: later.txt is persisted, but cursor stays at `id`.
        assert_eq!(
            unsafe { reply(live::cn_checkpoint(&mut engine, true)) }["status"],
            "ok"
        );
        let saved = search_cache::read_cache_from_file(&checkpoint).unwrap();
        assert_eq!(saved.last_event_id, id);

        // Release only folder1; folder2 is still stalled so cursor must STILL stay at `id`.
        drop(release1);
        let started = Instant::now();
        while !indexed(&engine, &folder1.join("a.txt")) {
            assert!(started.elapsed() < Duration::from_secs(5));
            poll(&mut engine);
            std::thread::sleep(Duration::from_millis(10));
        }
        assert_eq!(
            unsafe { reply(live::cn_checkpoint(&mut engine, true)) }["status"],
            "ok"
        );
        let saved = search_cache::read_cache_from_file(&checkpoint).unwrap();
        assert_eq!(saved.last_event_id, id);

        // Release folder2 and hold its retry walk to prove cursor stays at `id` during retry too.
        let (retry2, release_retry2) = hold_walk(&folder2);
        drop(release2);
        let started = Instant::now();
        while retry2.try_recv().is_err() {
            assert!(started.elapsed() < Duration::from_secs(5));
            poll(&mut engine);
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(engine.0.lock().unwrap().stalled.is_empty());
        assert_eq!(
            unsafe { reply(live::cn_checkpoint(&mut engine, true)) }["status"],
            "ok"
        );
        let saved = search_cache::read_cache_from_file(&checkpoint).unwrap();
        assert_eq!(
            saved.last_event_id, id,
            "cursor must stay clamped while retry walk is still running"
        );

        // Once folder2 finishes applying, the next checkpoint advances to id + 2.
        drop(release_retry2);
        let started = Instant::now();
        while !indexed(&engine, &folder2.join("b.txt")) {
            assert!(started.elapsed() < Duration::from_secs(5));
            poll(&mut engine);
            std::thread::sleep(Duration::from_millis(10));
        }
        assert_eq!(
            unsafe { reply(live::cn_checkpoint(&mut engine, true)) }["status"],
            "ok"
        );
        let saved = search_cache::read_cache_from_file(&checkpoint).unwrap();
        assert_eq!(saved.last_event_id, id + 2);
    }

    #[test]
    fn attribute_events_read_off_lock_and_discard_stale_removed_nodes() {
        use everything_mac_sdk::{EventFlag, EventWatcher, FsEvent};
        let _lock = TEST_LOCK.lock().unwrap();
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let target = root.join("target.txt");
        let sibling = root.join("sibling.txt");
        fs::write(&target, "1").unwrap();
        fs::write(&sibling, "ok").unwrap();
        let mut state = State::new(SearchCache::walk_fs(&root), root.clone());
        let (events, watcher) = EventWatcher::manual();
        state.watcher = Some(watcher);
        let id = state.cache.last_event_id();
        let mut engine = Engine(Arc::new(Mutex::new(state)));

        fs::write(&target, "0123456789").unwrap();
        let (walked, release) = hold_walk(&target);
        events
            .send(vec![FsEvent {
                path: target.clone(),
                id: id + 1,
                flag: EventFlag::ItemModified | EventFlag::ItemIsFile,
            }])
            .unwrap();

        // Poll starts the attribute read on WALK_POOL and returns without blocking on it.
        let polled = unsafe { reply(live::cn_poll(&mut engine, 0, false)) };
        assert_eq!(polled["status"], "ok");
        assert_eq!(polled["walking"], true);
        walked.recv_timeout(Duration::from_secs(5)).unwrap();

        // While the attribute read is blocked, search and row reads succeed immediately.
        let request = cn_request_new();
        let query = CString::new("sibling").unwrap();
        let empty = CString::default();
        unsafe {
            let searched = reply(cn_search(
                &mut engine,
                request,
                1,
                query.as_ptr(),
                empty.as_ptr(),
                false,
            ));
            assert_eq!(searched["status"], "ok");
            assert_eq!(searched["total"], 1);
            let rows = reply(cn_rows(&mut engine, 1, 0, 10));
            assert_eq!(rows["status"], "ok");
            assert_eq!(rows["rows"].as_array().unwrap().len(), 1);
            cn_request_free(request);
        }

        // Remove the target while its attribute read is still pending.
        fs::remove_file(&target).unwrap();
        let removed_json = CString::new(json!([target]).to_string()).unwrap();
        assert_eq!(
            unsafe { reply(live::cn_remove_paths(&mut engine, removed_json.as_ptr())) }["status"],
            "ok"
        );
        drop(release);

        let started = Instant::now();
        loop {
            let polled = unsafe { reply(live::cn_poll(&mut engine, 0, false)) };
            assert_eq!(polled["status"], "ok");
            if polled["walking"] == false {
                break;
            }
            assert!(started.elapsed() < Duration::from_secs(5));
            std::thread::sleep(Duration::from_millis(10));
        }
        // Stale attribute read did not resurrect the removed node or crash.
        let mut state = engine.0.lock().unwrap();
        assert!(state.cache.node_index_for_path(&target).is_none());
        assert_eq!(state.cache.last_event_id(), id + 1);
    }

    #[test]
    fn selection_rejects_strict_ancestors_of_custom_root() {
        let temp = tempfile::tempdir().unwrap();
        let nested = temp.path().canonicalize().unwrap().join("a/b/c");
        fs::create_dir_all(&nested).unwrap();
        let file = nested.join("keep.txt");
        fs::write(&file, "x").unwrap();

        let state = State::new(SearchCache::walk_fs(&nested), nested.clone());
        let mut engine = Engine(Arc::new(Mutex::new(state)));
        let ranges = CString::new("[]").unwrap();
        let cached =
            CString::new(json!([PathBuf::from("/"), nested.parent().unwrap(), &file]).to_string())
                .unwrap();
        unsafe {
            let selected = reply(live::cn_select(
                &mut engine,
                99,
                ranges.as_ptr(),
                cached.as_ptr(),
            ));
            assert_eq!(selected["status"], "ok");
            assert_eq!(selected["selection_count"], 1);
            let paths = reply(live::cn_selection_paths(&mut engine, 0));
            assert_eq!(paths["paths"], json!([file]));
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn cn_full_disk_access_status() -> i32 {
    catch_unwind(search_cache::full_disk_access_status).unwrap_or(-1)
}

#[unsafe(no_mangle)]
pub extern "C" fn cn_configure_local_folders(enabled: bool) -> Buffer {
    guarded(|| Ok(json!({ "status": "ok", "local_search": search_cache::configure_local_folders(enabled) })))
}

#[unsafe(no_mangle)]
pub extern "C" fn cn_configure_local_folders_with_grants(enabled: bool, grants: u8) -> Buffer {
    guarded(|| Ok(json!({
        "status": "ok",
        "local_search": search_cache::configure_local_folders_with_grants(enabled, grants)
    })))
}

/// Run only after the user selects a standard folder in the application.
#[unsafe(no_mangle)]
pub extern "C" fn cn_request_personal_folder(folder: u8) -> i32 {
    catch_unwind(|| search_cache::request_personal_folder(folder)).unwrap_or(3)
}

#[unsafe(no_mangle)]
pub extern "C" fn cn_activate_personal_folder(folder: u8) -> i32 {
    catch_unwind(|| search_cache::activate_personal_folder(folder)).unwrap_or(3)
}
