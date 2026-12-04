use super::*;

impl SearchCache {
    /// Previous IDs already have name/postings order. A longer simple substring can only
    /// remove IDs. The caller establishes identical scope and a live, unsorted generation.
    pub fn refine_literal(
        &self,
        previous: &[SlabIndex],
        text: &str,
        options: SearchOptions,
        token: CancellationToken,
    ) -> Result<Option<Vec<SlabIndex>>> {
        let segments = query_segmentation(text);
        let matchers = build_segment_matchers(&segments, options)?;
        let [SegmentMatcher::Concrete(matcher)] = matchers.as_slice() else {
            bail!("Expected one filename term");
        };
        let mut found = Vec::with_capacity(previous.len().min(4096));
        for (i, &id) in previous.iter().enumerate() {
            if token.is_cancelled_sparse(i).is_none() {
                return Ok(None);
            }
            if matcher.matches(self.file_nodes[id].name()) {
                found.push(id);
            }
        }
        Ok(token.is_cancelled().map(|_| found))
    }
}
