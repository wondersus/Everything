use super::*;

impl SearchCache {
    /// Even ASCII-only edits can become an operator, e.g. an → and → andy.
    /// Never seed or reuse a prefix with different parser semantics.
    pub fn can_refine_name(query: &str) -> bool {
        !query.is_empty()
            && query.len() <= 256
            && query.chars().all(|c| {
                c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-' | '一'..='鿿')
            })
            && everything_mac_syntax::parse_query(query).is_ok_and(|parsed| {
                matches!(parsed.expr, Expr::Term(Term::Word(word)) if word == query)
            })
    }

    /// A longer simple substring can only remove IDs. Preserve the incoming order.
    /// The caller establishes the same scope and index generation and reapplies any
    /// query-dependent sort.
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
