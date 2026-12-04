//! Content searches inspect bytes. Unknown filter names remain literal filename terms.

use search_cache::{SearchCache, SearchOptions};
use search_cancel::CancellationToken;
use std::fs;
use tempdir::TempDir;

fn names(cache: &mut SearchCache, query: &str) -> Vec<String> {
    let indices = cache
        .search_with_options(query, SearchOptions::default(), CancellationToken::noop())
        .expect("search should succeed")
        .nodes
        .expect("noop token should not cancel");
    cache
        .expand_file_nodes(&indices)
        .into_iter()
        .map(|node| {
            node.path
                .file_name()
                .unwrap()
                .to_string_lossy()
                .into_owned()
        })
        .collect()
}

#[test]
fn known_content_predicate_and_literal_unknown_filter() {
    let temp_dir = TempDir::new("names_only").unwrap();
    let dir = temp_dir.path();
    fs::write(dir.join("body.txt"), b"needle work").unwrap();
    // A colon is valid in a POSIX file name (Finder shows it as a slash).
    fs::write(dir.join("content:needle.txt"), b"").unwrap();
    fs::write(dir.join("proj:work.txt"), b"").unwrap();

    let mut cache = SearchCache::walk_fs(dir);
    assert_eq!(names(&mut cache, "content:needle"), ["body.txt"]);
    assert_eq!(names(&mut cache, "proj:work"), ["proj:work.txt"]);
    assert!(names(&mut cache, "custom:someone").is_empty());
    assert!(names(&mut cache, "content:missing ext:txt").is_empty());
}
