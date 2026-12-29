use super::*;

impl SearchCache {
    /// Even ASCII-only edits can become an operator, e.g. an → and → andy.
    /// Never seed or reuse a prefix with different parser semantics.
    pub fn can_refine_name(query: &str) -> bool {
        !query.is_empty()
            && query.len() <= 256
            && query
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-' | '一'..='鿿'))
            && everything_mac_syntax::parse_query(query).is_ok_and(
                |parsed| matches!(parsed.expr, Expr::Term(Term::Word(word)) if word == query),
            )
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
        Ok(self.narrow_names(previous, matcher, SegmentMatcherConcrete::matches, token))
    }

    /// A borrowed scope may also be the visible page. Preserve its order and
    /// never mutate it, including on cancellation. Parallel regex filters use
    /// local clones so workers do not contend for a shared matcher cache.
    pub(crate) fn narrow_names<M: Clone + Sync>(
        &self,
        base: &[SlabIndex],
        matcher: &M,
        matches: impl Fn(&M, &str) -> bool + Sync,
        token: CancellationToken,
    ) -> Option<Vec<SlabIndex>> {
        const CHUNK: usize = 4096;
        let collect = |matcher: &M, ids: &[SlabIndex]| {
            token.is_cancelled()?;
            let mut found = Vec::new();
            let mut previous = None;
            let mut hit = false;
            for &id in ids {
                let name = self.file_nodes[id].name();
                if previous.is_none_or(|last: &str| !std::ptr::eq(last, name)) {
                    hit = matches(matcher, name);
                    previous = Some(name);
                }
                if hit {
                    found.push(id);
                }
            }
            token.is_cancelled().map(|_| found)
        };
        if base.len() <= 2 * CHUNK {
            return collect(matcher, base);
        }
        let parts: Vec<_> = base
            .par_chunks(CHUNK)
            .map_init(|| matcher.clone(), |local, ids| collect(local, ids))
            .collect();
        token.is_cancelled()?;
        let mut found = Vec::with_capacity(parts.iter().flatten().map(Vec::len).sum());
        for part in parts {
            found.extend(part?);
        }
        token.is_cancelled().map(|_| found)
    }
}
