use super::*;
use crate::{Engine, cn_buffer_free, cn_poll, cn_watch_visible};
use search_cache::{SearchCache, SearchOptions};
use std::{fs, os::unix::fs::symlink, sync::mpsc};

struct Fixture {
    _temp: tempfile::TempDir,
    _events: Sender<Vec<FsEvent>>,
    root: PathBuf,
    engine: Engine,
    observer: Observer,
    signal: Arc<AtomicBool>,
}

impl Fixture {
    fn new(count: usize) -> Self {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let files: Vec<_> = (0..count).map(|i| root.join(format!("{i}.txt"))).collect();
        for path in &files {
            fs::write(path, "a").unwrap();
        }
        let mut cache = SearchCache::walk_fs(&root);
        let ids: Vec<_> = files
            .iter()
            .map(|p| cache.node_index_for_path(p).unwrap())
            .collect();
        cache.expand_file_nodes(&ids);
        let mut state = State::new(cache, root.clone());
        let (events, watcher) = EventWatcher::manual();
        state.watcher = Some(watcher);
        state.generation = 7;
        state.results = ids;
        state.dirty = false;
        let signal = Arc::clone(&state.viewport.ready);
        let engine = Engine(Arc::new(Mutex::new(state)));
        let observer = Observer::new(Arc::downgrade(&engine.0), &root, &[], vec![]);
        Self {
            _temp: temp,
            _events: events,
            root,
            engine,
            observer,
            signal,
        }
    }

    fn request(&mut self, start: usize, count: usize) {
        unsafe { cn_watch_visible(&mut self.engine, 7, start, count) };
    }

    fn tick(&self, read: impl FnMut(&Path) -> Option<SlabNodeMetadataCompact>) {
        let rules = WalkData::new(&self.root, &[], &[], false, || false);
        self.observer
            .check_visible(&self.signal, &rules, &Exclusions::default(), read);
    }

    fn poll(&mut self) -> serde_json::Value {
        unsafe {
            let buffer = cn_poll(&mut self.engine, 0, true);
            let value = serde_json::from_slice(std::slice::from_raw_parts(buffer.data, buffer.len));
            cn_buffer_free(buffer);
            value.unwrap()
        }
    }
}

#[test]
fn only_the_latest_visible_range_is_consumed_once_even_at_integer_limits() {
    let mut f = Fixture::new(40);
    for start in [0, 1, 7, 39, 40, usize::MAX] {
        for count in [0, 1, 9, 32, 33, usize::MAX] {
            f.request(1, 2);
            f.request(start, count);
            unsafe { cn_watch_visible(&mut f.engine, 6, 3, 5) };
            let mut seen = vec![];
            f.tick(|path| {
                assert!(f.engine.0.try_lock().is_ok(), "I/O with engine locked");
                seen.push(path.to_owned());
                None
            });
            let expected: Vec<_> = (0..40)
                .skip(start)
                .take(count)
                .take(32)
                .map(|i| f.root.join(format!("{i}.txt")))
                .collect();
            assert_eq!(seen, expected);
            f.tick(|_| panic!("repeated an old viewport"));
        }
    }
    assert_eq!(f.poll()["metadata_changed"], false);
}

#[test]
fn repeated_in_place_edits_update_size_filters_without_invalidating_rows() {
    let mut f = Fixture::new(2);
    let directory_time = fs::metadata(&f.root).unwrap().modified().unwrap();
    for (i, size) in [201, 8, 4096].into_iter().enumerate() {
        fs::write(f.root.join("0.txt"), vec![0; size]).unwrap();
        assert_eq!(
            fs::metadata(&f.root).unwrap().modified().unwrap(),
            directory_time
        );
        f.request(0, 1);
        f.tick(file_attributes);
        let poll = f.poll();
        assert_eq!(poll["changed"], false);
        assert_eq!(poll["metadata_changed"], true);
        assert_eq!(poll["processed_events"], i + 1);
        let mut state = f.engine.0.lock().unwrap();
        assert_eq!(state.generation, 7);
        assert_eq!(state.results.len(), 2);
        let found = state
            .cache
            .search_with_options(
                "size:>200",
                SearchOptions::default(),
                search_cancel::CancellationToken::noop(),
            )
            .unwrap()
            .nodes
            .unwrap();
        assert_eq!(found, state.results[..usize::from(size > 200)]);
        drop(state);
        f.request(0, 1);
        f.tick(file_attributes);
        let idle = f.poll();
        assert_eq!(idle["metadata_changed"], false);
        assert_eq!(idle["processed_events"], i + 1);
    }
}

#[test]
fn hiding_a_window_cancels_in_flight_reads_and_discards_late_updates() {
    let mut f = Fixture::new(3);
    fs::write(f.root.join("0.txt"), "new contents").unwrap();
    f.request(0, 3);
    let mut handle = Engine(Arc::clone(&f.engine.0));
    let (entered, waiting) = mpsc::channel();
    let (release, resume) = mpsc::channel();
    std::thread::scope(|threads| {
        let fixture = &f;
        threads.spawn(move || {
            fixture.tick(|path| {
                assert_eq!(path, fixture.root.join("0.txt"));
                entered.send(()).unwrap();
                resume.recv_timeout(Duration::from_secs(5)).unwrap();
                file_attributes(path)
            });
        });
        waiting.recv_timeout(Duration::from_secs(5)).unwrap();
        unsafe { cn_watch_visible(&mut handle, 0, 0, 0) };
        release.send(()).unwrap();
    });
    f.tick(|_| panic!("hidden viewport read"));
    let poll = f.poll();
    assert_eq!(poll["metadata_changed"], false);
    assert_eq!(poll["processed_events"], 0);
}

#[test]
fn disabling_the_watcher_stops_the_current_batch_and_rejects_new_requests() {
    let mut f = Fixture::new(2);
    let mut handle = Engine(Arc::clone(&f.engine.0));
    let checkpoint =
        std::ffi::CString::new(f.root.join("snapshot").as_os_str().as_encoded_bytes()).unwrap();
    f.request(0, 2);
    f.tick(|path| {
        assert_eq!(path, f.root.join("0.txt"));
        unsafe {
            let buffer = crate::cn_watch(&mut handle, false, checkpoint.as_ptr());
            cn_buffer_free(buffer);
        }
        file_attributes(path)
    });
    assert!(f.engine.0.lock().unwrap().watcher.is_none());
    f.request(0, 2);
    f.tick(|_| panic!("disabled watcher touched a file"));
}

#[test]
fn generation_change_and_newer_index_values_win_over_late_reads() {
    let mut f = Fixture::new(1);
    fs::write(f.root.join("0.txt"), "longer").unwrap();
    f.request(0, 1);
    f.tick(|path| {
        let old = file_attributes(path);
        f.engine.0.lock().unwrap().generation += 1;
        old
    });
    assert_eq!(f.poll()["metadata_changed"], false);
    f.engine.0.lock().unwrap().generation = 7;
    f.request(0, 1);
    f.tick(|path| {
        let old = file_attributes(path);
        fs::write(path, "latest size").unwrap();
        let newest = file_attributes(path).unwrap();
        let mut state = f.engine.0.lock().unwrap();
        let identity = state.cache.node_identity(state.results[0]).unwrap();
        state
            .cache
            .apply_fs_events(ScannedEvents::attributes(vec![(identity, newest)]));
        old
    });
    let mut state = f.engine.0.lock().unwrap();
    assert_eq!(state.processed_events, 0);
    let id = state.results[0];
    let row = state.cache.expand_cached_file_nodes(&[id]);
    assert_eq!(row[0].metadata.as_ref().unwrap().size(), 11);
}

#[test]
fn excluded_ignored_owned_and_unavailable_mounts_are_filtered_before_reading() {
    let mut f = Fixture::new(4);
    f.observer.own.push(f.root.join("0.txt"));
    let ignored = [f.root.join("1.txt")];
    let exclusions = Exclusions::compile(&f.root, &["2.txt".to_string()]).unwrap();
    let volumes = fswalk::OtherVolumes::new(&f.root, &[], [f.root.join("3.txt")]);
    let rules = WalkData::new(&f.root, &ignored, &[], false, || false).with_volumes(&volumes);
    unsafe { cn_watch_visible(&mut f.engine, 7, 0, 4) };
    f.observer
        .check_visible(&f.signal, &rules, &exclusions, |_| {
            panic!("excluded file read")
        });
}

#[test]
fn no_final_or_ancestor_symlink_is_followed_after_a_swap() {
    let f = Fixture::new(1);
    let private = f.root.join("Album.photoslibrary");
    fs::create_dir(&private).unwrap();
    fs::write(private.join("target"), "do not follow").unwrap();
    let file = f.root.join("0.txt");
    fs::remove_file(&file).unwrap();
    symlink(private.join("target"), &file).unwrap();
    symlink(&private, f.root.join("alias")).unwrap();
    assert!(file_attributes(&file).is_none());
    assert!(file_attributes(&f.root.join("alias/target")).is_none());
}

#[test]
fn tall_windows_cover_every_row_without_reading_beyond_the_viewport() {
    let mut view = Viewport::default();
    for start in [0, 7, 100, usize::MAX - 130] {
        for count in [1, 31, 32, 33, 64, 65, 119, usize::MAX] {
            let end = start.saturating_add(count).min(start + 130);
            let mut cursor = start;
            while cursor < end {
                view.request(9, start, count, start + 130);
                view.request(9, start, count, start + 130);
                let (generation, batch) = view.take().unwrap();
                assert_eq!(generation, 9);
                assert_eq!(batch.start, cursor);
                assert_eq!(batch.end, cursor.saturating_add(32).min(end));
                cursor = batch.end;
                assert!(view.take().is_none());
            }
        }
    }
    for (gen_id, start) in [(1, 0), (1, 5), (2, 5), (3, 5)] {
        view.request(gen_id, start, 80, 100);
        assert_eq!(view.take().unwrap().1.start, start);
    }
    view.clear();
    view.request(3, 5, 80, 100);
    assert_eq!(view.take().unwrap().1, 5..37);
}
