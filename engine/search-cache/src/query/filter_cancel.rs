use super::*;
use std::sync::atomic::{AtomicUsize, Ordering};

#[test]
fn cancellation_during_a_property_read_prevents_the_next_read() {
    // Use a separate generation counter from concurrent query unit tests.
    // The predicate models a blocking file property lookup without timing I/O.
    let token = CancellationToken::new_scan();
    let reads = AtomicUsize::new(0);
    let nodes = (0..512).map(SlabIndex::new).collect();
    let result = filter_nodes(nodes, token, |_| {
        if reads.fetch_add(1, Ordering::Relaxed) == 0 {
            let _cancel = CancellationToken::new_scan();
        }
        true
    });
    assert!(result.is_none());
    assert_eq!(reads.load(Ordering::Relaxed), 1);
}
