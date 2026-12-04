use search_cache::{SearchCache, SearchOptions};
use search_cancel::CancellationToken;
use std::fs;

fn names(cache: &mut SearchCache, query: &str) -> Vec<String> {
    let outcome = cache
        .search_with_options(
            query,
            SearchOptions {
                case_insensitive: true,
            },
            CancellationToken::noop(),
        )
        .unwrap();
    let mut result: Vec<_> = outcome
        .nodes
        .unwrap()
        .into_iter()
        .map(|id| {
            cache
                .node_path(id)
                .unwrap()
                .file_name()
                .unwrap()
                .to_string_lossy()
                .into_owned()
        })
        .collect();
    result.sort();
    result
}

#[test]
fn predicates_run_against_the_same_index_and_narrow_before_content_io() {
    let root = tempfile::tempdir().unwrap();
    fs::create_dir(root.path().join("second")).unwrap();
    fs::create_dir(root.path().join("vacant")).unwrap();
    let mut bytes = vec![b'x'; 65534];
    bytes.extend_from_slice("PRIVATE会议纪要".as_bytes());
    fs::write(root.path().join("Notes.txt"), &bytes).unwrap();
    fs::write(root.path().join("second/notes.txt"), &bytes).unwrap();
    fs::write(root.path().join("secret.bin"), b"unrelated").unwrap();
    fs::write(root.path().join(".hidden"), b"hidden").unwrap();
    let mut cache = SearchCache::walk_fs(root.path());
    assert_eq!(
        names(&mut cache, "content:private会议 ext:txt"),
        ["Notes.txt", "notes.txt"]
    );
    assert_eq!(
        names(&mut cache, "ext:txt dupe:size;sha256"),
        ["Notes.txt", "notes.txt"]
    );
    assert_eq!(
        names(&mut cache, "file: dupe:name"),
        ["Notes.txt", "notes.txt"]
    );
    assert_eq!(names(&mut cache, "ext:txt distinct:name").len(), 1);
    assert_eq!(names(&mut cache, "empty:"), ["vacant"]);
    assert_eq!(names(&mut cache, "file: attrib:h"), [".hidden"]);
    assert_eq!(names(&mut cache, "file: noext:"), [".hidden"]);
    assert_eq!(names(&mut cache, "case:Notes"), ["Notes.txt"]);
    assert_eq!(
        names(&mut cache, "wholeword:notes path:second"),
        ["notes.txt"]
    );
    assert_eq!(names(&mut cache, "folder: childfilecount:1"), ["second"]);
    assert_eq!(names(&mut cache, "file: len:9"), ["Notes.txt", "notes.txt"]);
}
