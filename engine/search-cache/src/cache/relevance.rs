use super::{fuzzy::{FUZZY, Pattern, fuzzy_terms}, modes::{FOLD, REGEX, WORD, fold}};
use crate::{
    SearchCache, SearchOptions, SlabIndex,
    query_preprocessor::{expand_query_home_dirs, strip_query_quotes},
    segment::{decomposed_name, is_ascii_or_han, literal_name_matcher},
};
use everything_mac_syntax::{Expr, ExtendedFilter, FilterKind, Term, parse_query};
use fswalk::NodeFileType;
use rayon::prelude::*;
use regex::{Regex, RegexBuilder};
use search_cancel::CancellationToken;
use std::{borrow::Cow, cmp::Reverse};
use unicode_normalization::char::is_combining_mark;

const PARALLEL_CHUNK: usize = 16 * 1024;
const SCORE_CANCEL_INTERVAL: usize = 1024;
const FOLDER_SCORES: usize = fswalk::privacy::PERSONAL_FOLDERS.len() + 2;
const LITERAL_SCORES: usize = 8 * FOLDER_SCORES;
const _: () = assert!(LITERAL_SCORES <= 256);

#[derive(Clone, Copy, Default, Eq, Ord, PartialEq, PartialOrd)]
struct Score {
    matched_terms: u32,
    phrase: u8,
    strength: u32,
}

impl SearchCache {
    /// Rank the results of configured_search with the same query and match flags.
    /// The query decides membership. Ranking reads only the indexed filenames.
    pub fn sort_relevant(
        &self,
        results: &mut [SlabIndex],
        query: &str,
        flags: u8,
        options: SearchOptions,
        token: CancellationToken,
    ) -> Option<()> {
        token.is_cancelled()?;
        if results.len() < 2 || query.trim().is_empty() || flags & REGEX != 0 {
            return Some(());
        }
        if flags & FUZZY != 0 {
            let terms: Vec<_> = fuzzy_terms(query).iter()
                .map(|s| Pattern::new(s, options, flags & FOLD != 0)).collect();
            if !terms.is_empty() {
                return self.rank_bounded(results, Some(240), token, || Pattern::scorer(&terms));
            }
        }
        let Ok(parsed) = parse_query(query) else {
            return Some(());
        };
        let expr = strip_query_quotes(expand_query_home_dirs(parsed)).expr;
        let mut terms = Vec::new();
        collect_terms(&expr, flags, options.case_insensitive, &mut terms);
        if terms.is_empty() {
            return Some(());
        }
        if let Some(needle) = simple_name(&expr) {
            let literal = (is_ascii_or_han(needle) && flags & WORD == 0).then_some(needle);
            return self.rank_single_literal(
                results,
                literal,
                &terms[0],
                flags,
                options,
                token,
            );
        }
        let phrase = query_phrase(&expr, flags, options.case_insensitive);
        // A phrase can score only after *all* positive terms match. Thus
        // (matched + phrase, strength) has the same lexicographic order as
        // (matched, phrase, strength). At three terms the largest key is
        // (3 + 7) * (3 * 7 + 1) + 21 = 241, still one byte per result.
        if terms.len() <= 3 {
            let stride = terms.len() * 7 + 1;
            return self.rank_bounded(results, None, token, || {
                let terms = terms.clone();
                let phrase = phrase.clone();
                move |name: &str| {
                    let score = score_name(name, &terms, phrase.as_ref(), flags);
                    ((score.matched_terms as usize + usize::from(score.phrase)) * stride
                        + score.strength as usize) as u8
                }
            });
        }
        let score_batch = |ids: &[SlabIndex],
                           ranked: &mut [(Reverse<Score>, SlabIndex)],
                           terms: &[Regex],
                           phrase: Option<&Regex>| {
            let mut previous: Option<&str> = None;
            let mut score = Score::default();
            for (offset, (&id, rank)) in ids.iter().zip(ranked).enumerate() {
                if offset.is_multiple_of(SCORE_CANCEL_INTERVAL) {
                    token.is_cancelled()?;
                }
                let name = self.file_nodes[id].name();
                // Consecutive postings often share the exact same interned name.
                if previous.is_none_or(|last| !std::ptr::eq(last, name)) {
                    score = score_name(name, terms, phrase, flags);
                    previous = Some(name);
                }
                // Index IDs break ties consistently after an incremental search.
                *rank = (Reverse(score), id);
            }
            Some(())
        };
        let mut ranked = vec![(Reverse(Score::default()), results[0]); results.len()];
        if results.len() <= PARALLEL_CHUNK {
            score_batch(results, &mut ranked, &terms, phrase.as_ref())?;
            token.is_cancelled()?;
            ranked.sort_unstable();
        } else {
            results
                .par_chunks(PARALLEL_CHUNK)
                .zip(ranked.par_chunks_mut(PARALLEL_CHUNK))
                .try_for_each_init(
                    || (terms.clone(), phrase.clone()),
                    |(terms, phrase), (ids, ranks)| score_batch(ids, ranks, terms, phrase.as_ref()),
                )?;
            token.is_cancelled()?;
            ranked.par_sort_unstable();
        }
        token.is_cancelled()?;
        for (id, (_, ranked_id)) in results.iter_mut().zip(ranked) {
            *id = ranked_id;
        }
        token.is_cancelled()
    }

    fn rank_single_literal(
        &self,
        results: &mut [SlabIndex],
        literal: Option<&str>,
        pattern: &Regex,
        flags: u8,
        options: SearchOptions,
        token: CancellationToken,
    ) -> Option<()> {
        let exact = (7 * FOLDER_SCORES) as u8;
        self.rank_bounded(results, Some(exact), token, || {
            let pattern = pattern.clone();
            move |name: &str| {
                let strength = literal
                    .and_then(|text| literal_strength(name, text, options.case_insensitive))
                    .unwrap_or_else(|| {
                        score_name(name, std::slice::from_ref(&pattern), None, flags).strength as u8
                    });
                strength * FOLDER_SCORES as u8
            }
        })
    }

    /// For bounded scores, store one byte per row. Workers reuse matchers and
    /// score an interned name once per run. Folder priority is per node, not name.
    fn rank_bounded<S: FnMut(&str) -> u8>(
        &self,
        results: &mut [SlabIndex],
        exact: Option<u8>,
        token: CancellationToken,
        make_scorer: impl Fn() -> S + Send + Sync,
    ) -> Option<()> {
        let parents = exact.map(|_| self.preferred_folder_parents()).unwrap_or_default();
        let mut ranks = vec![0u8; results.len()];
        let fill = |scorer: &mut S, (ids, ranks): (&[SlabIndex], &mut [u8])| {
            let mut previous = None;
            let mut score = 0;
            for (i, (&id, rank)) in ids.iter().zip(ranks).enumerate() {
                if i.is_multiple_of(SCORE_CANCEL_INTERVAL) {
                    token.is_cancelled()?;
                }
                let name = self.file_nodes[id].name();
                if previous.is_none_or(|last: &str| !std::ptr::eq(last, name)) {
                    score = scorer(name);
                    previous = Some(name);
                }
                *rank = if Some(score) == exact {
                    score + self.exact_folder_priority(id, &parents)
                } else {
                    score
                };
            }
            Some(())
        };
        if results.len() <= PARALLEL_CHUNK {
            fill(&mut make_scorer(), (results, &mut ranks))?;
        } else {
            results
                .par_chunks(PARALLEL_CHUNK)
                .zip(ranks.par_chunks_mut(PARALLEL_CHUNK))
                .try_for_each_init(make_scorer, fill)?;
        }
        order_literal_results::<256>(results, ranks, token)
    }

    /// Keep the natural order of ordinary results and move exact folders to the front.
    pub fn promote_folders(
        &self,
        results: &mut [SlabIndex],
        query: &str,
        flags: u8,
        options: SearchOptions,
        token: CancellationToken,
    ) -> Option<()> {
        if results.len() < 2 || query.trim().len() < 2 || flags & REGEX != 0 {
            return token.is_cancelled();
        }
        let Ok(parsed) = parse_query(query) else {
            return token.is_cancelled();
        };
        let expr = strip_query_quotes(parsed).expr;
        let Some(name) = simple_name(&expr) else {
            return token.is_cancelled();
        };
        let name = normalized_text(name, flags);
        let matches = literal_name_matcher(&name, options.case_insensitive);
        let local_parents = self.preferred_folder_parents();
        let mut matches_by_position = Vec::new();
        for (position, &id) in results.iter().enumerate() {
            token.is_cancelled_sparse(position)?;
            let priority = self.exact_folder_priority(id, &local_parents);
            if priority > 0 && matches(&normalized_text(self.file_nodes[id].name(), flags)) {
                matches_by_position.push((position, Reverse(priority), id));
            }
        }
        if matches_by_position.is_empty() {
            return token.is_cancelled();
        }
        // Move intact spans backwards so the rest of the results keep their order.
        let mut end = results.len();
        let mut destination = end;
        for &(position, _, _) in matches_by_position.iter().rev() {
            destination -= end - position - 1;
            results.copy_within(position + 1..end, destination);
            end = position;
        }
        results.copy_within(..end, matches_by_position.len());
        matches_by_position.sort_unstable_by_key(|&(position, priority, _)| (priority, position));
        for (result, (_, _, id)) in results.iter_mut().zip(matches_by_position) {
            *result = id;
        }
        token.is_cancelled()
    }

    fn preferred_folder_parents(&self) -> Vec<SlabIndex> {
        // Keep the grant order, with Desktop, Documents and Downloads ahead of media folders.
        fswalk::privacy::policy()
            .personal()
            .filter_map(|path| self.find_exact_path(path))
            .collect()
    }

    fn exact_folder_priority(&self, id: SlabIndex, local_parents: &[SlabIndex]) -> u8 {
        let node = &self.file_nodes[id];
        if node.file_type_hint() != NodeFileType::Dir {
            return 0;
        }
        local_parents
            .iter()
            .position(|&parent| Some(parent) == node.parent())
            .map_or(1, |position| (local_parents.len() + 1 - position) as u8)
    }
}

/// The best possible prefix placements need no regular-expression iteration.
/// An unbounded word prefix can still be outranked by a later whole-word hit.
fn ascii_prefix_strength(name: &str, needle: &str, insensitive: bool) -> Option<u8> {
    if !name.is_ascii() {
        return None;
    }
    let end = needle.len();
    let prefix = name.get(..end)?;
    if !(if insensitive {
        prefix.eq_ignore_ascii_case(needle)
    } else {
        prefix == needle
    }) {
        return None;
    }
    match name.as_bytes().get(end) {
        None => Some(7),
        Some(b'.') if !name[end + 1..].contains('.') => Some(6),
        Some(byte) if !byte.is_ascii_alphanumeric() => Some(5),
        _ => None,
    }
}

/// Regex iteration is costly for short literal queries with thousands of hits.
/// Retain its leftmost, non-overlapping spans and the same word-boundary scorer.
/// The caller has established an ASCII/Han literal. Restrict the same way on
/// the name side to preserve non-ASCII case equivalents and normalization.
fn literal_strength(name: &str, needle: &str, insensitive: bool) -> Option<u8> {
    if let Some(prefix) = ascii_prefix_strength(name, needle, insensitive) {
        return Some(prefix);
    }
    // Bound repeated prefix comparisons when a large pattern was pasted.
    if needle.len() > 32 || !is_ascii_or_han(name) {
        return None;
    }
    let bytes = name.as_bytes();
    let needle = needle.as_bytes();
    let first = *needle.first()?;
    let mut cursor = 0;
    let hits = std::iter::from_fn(|| {
        while cursor + needle.len() <= bytes.len() {
            let remaining = &bytes[cursor..];
            let start = cursor + if insensitive && first.is_ascii_alphabetic() {
                memchr::memchr2(first.to_ascii_uppercase(), first.to_ascii_lowercase(), remaining)?
            } else {
                memchr::memchr(first, remaining)?
            };
            let end = start + needle.len();
            let candidate = bytes.get(start..end)?;
            let matches = if insensitive {
                candidate.eq_ignore_ascii_case(needle)
            } else {
                candidate == needle
            };
            if matches {
                cursor = end;
                return Some(start..end);
            }
            cursor = start + 1;
        }
        None
    });
    Some(score_spans(name, hits))
}

/// Descending score, then ascending slab ID, independent of the previous sort.
fn order_literal_results<const N: usize>(
    results: &mut [SlabIndex],
    ranks: Vec<u8>,
    token: CancellationToken,
) -> Option<()> {
    let mut ends = [0; N];
    let (mut low, mut high) = (usize::MAX, 0);
    for (i, (&id, &rank)) in results.iter().zip(&ranks).enumerate() {
        token.is_cancelled_sparse(i)?;
        low = low.min(id.get());
        high = high.max(id.get());
        ends[usize::from(rank)] += 1;
    }
    let single_score = ends.contains(&results.len());
    if single_score && results.is_sorted() {
        return token.is_cancelled();
    }
    let mut current = 0;
    for count in ends.iter_mut().rev() {
        let start = current;
        current += *count;
        *count = start;
    }
    // With dense IDs, iterate by ID instead of comparing thousands of ties.
    // Limit scratch to two bytes per result even if the slab has large holes.
    // Repeated IDs or any use of the sentinel keep the general path below.
    if results.len() >= 4096 && high - low < 2 * results.len() {
        let mut by_id = vec![u8::MAX; high - low + 1];
        let unique = results.iter().zip(&ranks).all(|(id, &rank)| {
            let slot = &mut by_id[id.get() - low];
            rank != u8::MAX && std::mem::replace(slot, rank) == u8::MAX
        });
        token.is_cancelled()?;
        if unique {
            // Publish only complete permutations, including when cancelled.
            for (offset, rank) in by_id.into_iter().enumerate() {
                if rank != u8::MAX {
                    let next = &mut ends[usize::from(rank)];
                    results[*next] = SlabIndex::new(low + offset);
                    *next += 1;
                }
            }
            return token.is_cancelled();
        }
    }
    if single_score {
        token.is_cancelled()?;
        if results.len() <= PARALLEL_CHUNK {
            results.sort_unstable();
        } else {
            results.par_sort_unstable();
        }
        return token.is_cancelled();
    }
    let mut ordered = vec![results[0]; results.len()];
    for (i, (&id, rank)) in results.iter().zip(ranks).enumerate() {
        token.is_cancelled_sparse(i)?;
        let end = &mut ends[usize::from(rank)];
        ordered[*end] = id;
        *end += 1;
    }
    let mut start = 0;
    for end in ends.into_iter().rev() {
        token.is_cancelled()?;
        let tied = &mut ordered[start..end];
        if tied.len() <= PARALLEL_CHUNK {
            tied.sort_unstable();
        } else {
            tied.par_sort_unstable();
        }
        start = end;
    }
    token.is_cancelled()?;
    results.copy_from_slice(&ordered);
    Some(())
}

fn score_name(name: &str, terms: &[Regex], phrase: Option<&Regex>, flags: u8) -> Score {
    let normalized = normalized_text(name, flags);
    let mut score = Score::default();
    for term in terms {
        let strength = match_strength(term, &normalized);
        score.matched_terms += u32::from(strength != 0);
        score.strength += u32::from(strength);
    }
    if let Some(phrase) = phrase
        && score.matched_terms as usize == terms.len()
    {
        score.phrase = match_strength(phrase, &normalized);
    }
    score
}

fn normalized_text(text: &str, flags: u8) -> Cow<'_, str> {
    if text.is_ascii() {
        Cow::Borrowed(text)
    } else if flags & FOLD != 0 {
        Cow::Owned(fold(text))
    } else {
        decomposed_name(text)
    }
}

fn plain(text: &str) -> bool {
    !text.is_empty() && !text.contains(['*', '?', '/'])
}

fn simple_name(expr: &Expr) -> Option<&str> {
    match expr {
        Expr::Term(Term::Word(name)) if plain(name) => Some(name),
        _ => None,
    }
}

fn matcher(
    text: &str,
    flags: u8,
    insensitive: bool,
    kind: Option<ExtendedFilter>,
) -> Option<Regex> {
    use ExtendedFilter as Kind;
    let text = normalized_text(text, flags);
    if text.is_empty() {
        return None;
    }
    let literal = regex::escape(&text);
    let pattern = match kind {
        Some(Kind::Start) => format!("^{literal}"),
        Some(Kind::End) => format!("{literal}$"),
        Some(Kind::Exact) => format!("^{literal}$"),
        Some(Kind::WholeWord) => format!(r"\b{literal}\b"),
        None if flags & WORD != 0 => format!(r"\b{literal}\b"),
        _ => literal,
    };
    let insensitive = match kind {
        Some(Kind::Case) => false,
        Some(Kind::NoCase) => true,
        _ => insensitive,
    };
    RegexBuilder::new(&pattern)
        .case_insensitive(insensitive)
        .build()
        .ok()
}

fn collect_terms(expr: &Expr, flags: u8, insensitive: bool, terms: &mut Vec<Regex>) {
    use ExtendedFilter as Kind;
    let (text, flags, kind) = match expr {
        Expr::And(parts) | Expr::Or(parts) => {
            for part in parts {
                collect_terms(part, flags, insensitive, terms);
            }
            return;
        }
        Expr::Term(Term::Word(text)) => (text.as_str(), flags, None),
        Expr::Term(Term::Filter(filter)) => {
            let Some(argument) = &filter.argument else {
                return;
            };
            let kind = match filter.kind {
                FilterKind::File | FilterKind::Folder => None,
                FilterKind::Extended(
                    kind @ (Kind::Path
                    | Kind::WholeWord
                    | Kind::Start
                    | Kind::End
                    | Kind::Exact
                    | Kind::Case
                    | Kind::NoCase),
                ) => Some(kind),
                _ => return,
            };
            (argument.raw.as_str(), flags & !WORD, kind)
        }
        // Negated predicates and arbitrary regexes provide no positive name evidence.
        _ => return,
    };
    let name = text.trim_end_matches('/').rsplit('/').next().unwrap_or("");
    if plain(name)
        && let Some(pattern) = matcher(name, flags, insensitive, kind)
    {
        terms.push(pattern);
    }
}

fn query_phrase(expr: &Expr, flags: u8, insensitive: bool) -> Option<Regex> {
    let Expr::And(parts) = expr else { return None };
    let words = parts
        .iter()
        .map(|part| match part {
            Expr::Term(Term::Word(word)) if plain(word) => Some(word.as_str()),
            _ => None,
        })
        .collect::<Option<Vec<_>>>()?;
    matcher(&words.join(" "), flags, insensitive, None)
}

fn match_strength(pattern: &Regex, name: &str) -> u8 {
    score_spans(name, pattern.find_iter(name).map(|hit| hit.range()))
}

fn score_spans(name: &str, hits: impl Iterator<Item = std::ops::Range<usize>>) -> u8 {
    let is_word = |c: char| c.is_alphanumeric() || !c.is_ascii() && is_combining_mark(c);
    let mut best = 0;
    for hit in hits {
        let ends_word = !name[hit.end..].chars().next().is_some_and(is_word);
        if hit.start == 0 {
            if hit.end == name.len() {
                return 7;
            }
            if hit.end > 0 && name.as_bytes()[hit.end] == b'.' && !name[hit.end + 1..].contains('.') {
                return 6;
            }
            if ends_word {
                return 5;
            }
            best = 3;
        } else if !name[..hit.start].chars().next_back().is_some_and(is_word) {
            if ends_word {
                return 4;
            }
            best = best.max(2);
        } else {
            best = best.max(1);
        }
    }
    best
}

#[cfg(test)]
mod literal_ranking_tests {
    use super::*;

    #[test]
    fn compact_literal_ranking_keeps_unicode_and_whole_word_scores() {
        let temp = tempdir::TempDir::new("literal_relevance").unwrap();
        for name in ["海岸", "Café", "report"] {
            std::fs::create_dir(temp.path().join(name)).unwrap();
        }
        for name in [
            "海岸.txt",
            "海岸 2026",
            "编辑·海岸.md",
            "旧海岸",
            "海岸线 海岸",
            "Log Cafe\u{301} 2026",
            "cafe.txt",
            "cafe Café.txt",
            "report.txt",
            "reports report.txt",
            "old report",
        ] {
            std::fs::write(temp.path().join(name), b"").unwrap();
        }
        let cache = SearchCache::walk_fs(temp.path());
        let token = CancellationToken::noop();
        let options = SearchOptions {
            case_insensitive: true,
        };
        let parents = cache.preferred_folder_parents();
        for (query, flags) in [
            ("海岸", 0),
            ("海岸", WORD),
            ("Café", FOLD),
            ("report", WORD),
        ] {
            let mut ids = cache.search_empty(token).unwrap();
            ids.reverse();
            let mut expected = ids.clone();
            let pattern = matcher(query, flags, options.case_insensitive, None).unwrap();
            expected.sort_unstable_by_key(|&id| {
                let score = score_name(
                    cache.file_nodes[id].name(),
                    std::slice::from_ref(&pattern),
                    None,
                    flags,
                );
                let folder = if score.strength == 7 {
                    cache.exact_folder_priority(id, &parents)
                } else {
                    0
                };
                (Reverse(score), Reverse(folder), id)
            });
            cache
                .sort_relevant(&mut ids, query, flags, options, token)
                .unwrap();
            assert_eq!(ids, expected, "{query} flags={flags}");
        }
    }

    #[test]
    fn direct_ascii_prefix_scores_match_the_regex_scores() {
        for insensitive in [false, true] {
            for needle in ["report", "Report", "log.r", "k", "a"] {
                let pattern = matcher(needle, 0, insensitive, None).unwrap();
                for name in [
                    "report",
                    "report.txt",
                    "report.txt.zip",
                    "Report-2026",
                    "report_2026",
                    "report.é",
                    "reports report.txt",
                    "old report",
                    "log.r.zip",
                    "K",
                    "k.meta",
                    "abcdef.a",
                    "A-1",
                ] {
                    if let Some(fast) = ascii_prefix_strength(name, needle, insensitive) {
                        assert_eq!(
                            u32::from(fast),
                            score_name(name, std::slice::from_ref(&pattern), None, 0).strength
                        );
                    }
                }
            }
        }
        assert_eq!(
            ascii_prefix_strength("reports report.txt", "report", true),
            None
        );
        assert_eq!(ascii_prefix_strength("K", "k", true), None);
    }

    #[test]
    fn counting_scores_keeps_the_full_relevance_order_including_ties() {
        let mut results: Vec<_> = (0..PARALLEL_CHUNK + 300)
            .rev()
            .map(SlabIndex::new)
            .collect();
        let ranks: Vec<_> = results
            .iter()
            .map(|id| ((id.get() / 7) % LITERAL_SCORES) as u8)
            .collect();
        let mut expected: Vec<_> = ranks
            .iter()
            .copied()
            .map(Reverse)
            .zip(results.iter().copied())
            .collect();
        expected.sort_unstable();
        order_literal_results::<LITERAL_SCORES>(&mut results, ranks, CancellationToken::noop()).unwrap();
        assert!(
            results
                .into_iter()
                .eq(expected.into_iter().map(|(_, id)| id))
        );

        let mut tied: Vec<_> = (0..PARALLEL_CHUNK + 30).rev().map(SlabIndex::new).collect();
        let ranks = vec![1; tied.len()];
        order_literal_results::<LITERAL_SCORES>(&mut tied, ranks, CancellationToken::noop()).unwrap();
        assert!(tied.windows(2).all(|pair| pair[0] < pair[1]));
    }
}
