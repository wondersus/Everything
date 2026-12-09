//! Measure the incremental event planner while all index reads use an isolated fixture.
//! cargo run --release --locked -p search-cache --example event_plan_bench -- 4096 5
use everything_mac_sdk::{EventFlag, FsEvent};
use fswalk::NodeFileType;
use search_cache::SearchCache;
use std::{env, error::Error, fs, time::Instant};

fn main() -> Result<(), Box<dyn Error>> {
    let mut args = env::args().skip(1);
    let count: usize = args.next().unwrap_or_else(|| "4096".into()).parse()?;
    let repeats: usize = args.next().unwrap_or_else(|| "5".into()).parse()?;
    let fixture = tempfile::Builder::new().prefix("everything-events-").tempdir_in("/private/tmp")?;
    let root = fixture.path();
    let modified = |n| root.join(format!("changed-{n:08}"));
    let created = |n| root.join(format!("created-{n:08}"));
    // Also keep the small-batch cases on an index of at least 4096 files.
    for n in 0..count.max(4096) {
        fs::write(modified(n), b"x")?;
    }
    let mut cache = SearchCache::walk_fs(root);
    println!("repeat,events_per_kind,plan_us,retry_us");
    for sample in 0..repeats {
        let mut events = Vec::new();
        let mut attributes = Vec::new();
        let mut walks = Vec::new();
        for n in 0..count {
            let file = modified(n);
            let new_file = created(n);
            events.push(FsEvent {
                path: file.clone(), id: 1, flag: EventFlag::ItemModified | EventFlag::ItemIsFile,
            });
            events.push(FsEvent {
                path: new_file.clone(), id: 1, flag: EventFlag::ItemCreated | EventFlag::ItemIsFile,
            });
            attributes.push((file, NodeFileType::File));
            walks.push(new_file);
        }

        let retry_roots = walks.clone();
        let retry_attributes = attributes.clone();
        let start = Instant::now();
        let plan = cache.plan_fs_events(events).expect("incremental event plan");
        let plan_us = start.elapsed().as_micros();
        let start = Instant::now();
        let retry = cache.walk_again(retry_roots, retry_attributes).expect("retry plan");
        let retry_us = start.elapsed().as_micros();

        for scan in [plan, retry] {
            assert_eq!(scan.paths(), walks);
            let mut actual = scan.attribute_retries();
            actual.sort_by(|a, b| a.0.cmp(&b.0));
            assert_eq!(actual, attributes);
        }
        println!("{sample},{count},{plan_us},{retry_us}");
    }
    Ok(())
}
