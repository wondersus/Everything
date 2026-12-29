use regex::RegexBuilder;
use search_cache::{FUZZY, SearchCache, SearchOptions, SlabIndex};
use search_cancel::CancellationToken;
use std::{cmp::Reverse, collections::HashSet, io::Write, sync::atomic::AtomicBool};
use unicode_normalization::{UnicodeNormalization, char::is_combining_mark};

static RUNNING: AtomicBool = AtomicBool::new(false);

#[test]
fn basic_han_prefilter_preserves_normalized_ideographs() {
    // The fast rejection bound must agree with the bundled Unicode tables.
    // Higher values include compatibility forms such as 神, which normalizes to 神.
    for c in '\0'..='鿿' {
        let mut bytes = [0; 4];
        let text: &str = c.encode_utf8(&mut bytes);
        let han = |c: &char| ('一'..='鿿').contains(c);
        assert!(text.nfd().filter(han).eq(text.chars().filter(han)), "{c:?}");
    }
    assert_eq!("神".nfd().collect::<String>(), "神");
}

// A fixed generator mixes repeated paths, namesakes, overlapping literals,
// mixed case, combining marks and punctuation without using the host's files.
fn catalog(count: usize, distinct: usize) -> SearchCache {
    let mut file = tempfile::Builder::new().suffix(".efu").tempfile().unwrap();
    writeln!(file, "Filename,Attributes").unwrap();
    let words = [
        "a", "A", "_", "ab", "ba", ".", "-", "ss", "s", "k", "海", "é", "e\u{301}", "K", "ſ",
    ];
    let mut seed = 20261229u32;
    let mut names = vec![
        "a".to_owned(),
        "a.a".to_owned(),
        "aaaaa-a".to_owned(),
        "ababa_ab.aba".to_owned(),
        "abx ab.txt".to_owned(),
        "ab.a.txt".to_owned(),
        "a b".to_owned(),
        "b a".to_owned(),
        "a b s".to_owned(),
        "a_b s".to_owned(),
        "报告-A.md".to_owned(),
        "ſea.txt".to_owned(),
        "K.txt".to_owned(),
        "报告.txt".to_owned(),
        "海岸报告".to_owned(),
        "报告 海图.pdf".to_owned(),
        "報告-海-🔍.pdf".to_owned(),
        "A海.A海".to_owned(),
        "a海报A海".to_owned(),
        "神話.txt".to_owned(),
        "神-神".to_owned(),
        "A-\u{0131}.txt".to_owned(),
    ];
    while names.len() < distinct {
        let mut name = String::new();
        for _ in 0..7 {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            name.push_str(words[(seed as usize >> 12) % words.len()]);
        }
        names.push(format!("{name}-{:06}.txt", names.len()));
    }
    for i in 0..count {
        let parent = i / distinct;
        let attr = if i % 19 == 0 { 16 } else { 32 };
        writeln!(
            file,
            "C:\\Fixtures\\group{parent}\\{},{attr}",
            names[i % distinct]
        )
        .unwrap();
    }
    file.flush().unwrap();
    SearchCache::open_catalog(file.path(), &RUNNING).unwrap()
}

fn query(
    cache: &mut SearchCache,
    term: &str,
    scope: &str,
    options: SearchOptions,
) -> Vec<SlabIndex> {
    cache
        .configured_search(term, "", scope, 0, options, CancellationToken::noop())
        .unwrap()
        .nodes
        .unwrap()
}

#[test]
fn scoped_name_predicates_are_ordered_intersections() {
    for mut cache in [catalog(812, 97), catalog(20_500, 20_500)] {
        for case_insensitive in [true, false] {
            let options = SearchOptions { case_insensitive };
            for scope in [
                "folder:",
                "doc:",
                "海 | s | ab",
                "startswith:k | startswith:a",
                "missing",
                "1",
            ] {
                let allowed: HashSet<_> =
                    query(&mut cache, scope, "", options).into_iter().collect();
                for term in [
                    "a",
                    "ab",
                    "k",
                    "s",
                    "0",
                    "海",
                    "é",
                    "a*.txt",
                    "regex:.*",
                    "regex:[a-z]",
                ] {
                    let mut expected = query(&mut cache, term, "", options);
                    expected.retain(|id| allowed.contains(id));
                    assert_eq!(
                        query(&mut cache, term, scope, options),
                        expected,
                        "scope={scope} term={term} insensitive={case_insensitive}"
                    );
                }
            }
        }
    }
}

#[test]
fn literal_ranking_matches_nonoverlapping_unicode_regex_for_every_row() {
    let cache = catalog(1003, 337);
    let ids = cache.search_empty(CancellationToken::noop()).unwrap();
    for case_insensitive in [true, false] {
        let options = SearchOptions { case_insensitive };
        for term in [
            "a", "A", "ab", "a.a", ".", "0", "aba", "aa", "k", "s", "海", "报告", "é", "absent",
            "A海", "海岸", "报告-", "神", "🔍", "i",
        ] {
            let re = RegexBuilder::new(&regex::escape(&term.nfd().collect::<String>()))
                .case_insensitive(case_insensitive)
                .build()
                .unwrap();
            let mut expected = ids.clone();
            expected.sort_by_cached_key(|&id| {
                let item = cache.catalog_entry(id).unwrap();
                let name = item
                    .filename
                    .rsplit('\\')
                    .next()
                    .unwrap()
                    .nfd()
                    .collect::<String>();
                let strength = reference_strength(&name, &re);
                (
                    Reverse(strength),
                    Reverse(item.directory && strength == 7),
                    id,
                )
            });
            let mut actual = ids.clone();
            actual.reverse();
            cache
                .sort_relevant(&mut actual, term, 0, options, CancellationToken::noop())
                .unwrap();
            assert_eq!(
                actual, expected,
                "term={term}, insensitive={case_insensitive}"
            );
        }
    }
}

#[test]
fn fuzzy_scope_and_refinement_match_an_nfc_subsequence_scan() {
    let mut cache = catalog(4321, 1333);
    let token = CancellationToken::noop();
    let all = cache.search_empty(token).unwrap();
    let names: Vec<_> = all
        .iter()
        .map(|&id| {
            let path = &cache.catalog_entry(id).unwrap().filename;
            path.rsplit('\\').next().unwrap().nfc().collect::<String>()
        })
        .collect();
    for case_insensitive in [true, false] {
        let options = SearchOptions { case_insensitive };
        for term in [
            "a海",
            "海报",
            "ab",
            "a",
            "s",
            "K",
            "é",
            "e\u{301}",
            "神",
            "🔍",
            "不存在",
        ] {
            let expected: HashSet<_> = all
                .iter()
                .copied()
                .zip(&names)
                .filter_map(|(id, name)| {
                    let mut chars = name.chars();
                    term.nfc()
                        .all(|ch| {
                            chars.any(|c| {
                                ch == c
                                    || case_insensitive
                                        && (ch.to_lowercase().eq(c.to_lowercase())
                                            || ch.to_uppercase().eq(c.to_uppercase()))
                            })
                        })
                        .then_some(id)
                })
                .collect();
            let mut matched = cache
                .configured_search(term, "", "", FUZZY, options, token)
                .unwrap()
                .nodes
                .unwrap();
            assert_eq!(matched.len(), expected.len(), "{term}");
            assert!(matched.iter().all(|id| expected.contains(id)), "{term}");
            let mut refined = cache
                .match_fuzzy(Some(&all), term, options, false, token)
                .unwrap();
            refined.reverse();
            for rows in [&mut matched, &mut refined] {
                cache
                    .sort_relevant(rows, term, FUZZY, options, token)
                    .unwrap();
            }
            assert_eq!(matched, refined, "{term}");
        }
    }
}

#[test]
fn density_and_repeated_ids_cannot_change_ties_or_drop_rows() {
    let cache = catalog(17_321, 89);
    let ids = cache.search_empty(CancellationToken::noop()).unwrap();
    for stride in [1, 2, 3, 8] {
        let mut actual: Vec<_> = ids.iter().step_by(stride).copied().collect();
        actual.extend_from_within(0..27);
        let mut expected = actual.clone();
        expected.sort_unstable();
        actual.rotate_left(701);
        cache
            .sort_relevant(
                &mut actual,
                "absent",
                0,
                SearchOptions::default(),
                CancellationToken::noop(),
            )
            .unwrap();
        assert_eq!(actual, expected);
    }
}

#[test]
fn chunked_filters_preserve_their_input_order_and_respect_cancellation() {
    let mut cache = catalog(35_013, 231);
    let token = CancellationToken::noop();
    let options = SearchOptions {
        case_insensitive: true,
    };
    let mut scope = cache.search_empty(token).unwrap();
    let excluded: HashSet<_> = query(&mut cache, "a | 海", "", options)
        .into_iter()
        .collect();
    for (filter, directory) in [("file:", false), ("folder:", true)] {
        let mut expected: Vec<_> = scope
            .iter()
            .copied()
            .filter(|&id| cache.catalog_entry(id).unwrap().directory == directory)
            .collect();
        assert_eq!(query(&mut cache, filter, "", options), expected);
        expected.retain(|id| !excluded.contains(id));
        assert_eq!(
            query(&mut cache, &format!("{filter} !a !海"), "", options),
            expected
        );
    }
    scope.rotate_left(743);
    scope.reverse();
    scope.extend_from_within(0..31);
    for term in ["海", "ab", "é", "missing"] {
        let literal = query(&mut cache, term, "", options);
        let fuzzy = cache
            .match_fuzzy(None, term, options, false, token)
            .unwrap();
        for (expected, actual) in [
            (
                literal,
                cache
                    .refine_literal(&scope, term, options, token)
                    .unwrap()
                    .unwrap(),
            ),
            (
                fuzzy,
                cache
                    .match_fuzzy(Some(&scope), term, options, false, token)
                    .unwrap(),
            ),
        ] {
            let accepted: HashSet<_> = expected.into_iter().collect();
            assert!(
                actual
                    .iter()
                    .eq(scope.iter().filter(|&id| accepted.contains(id)))
            );
        }
    }
    let cancelled = CancellationToken::new_search();
    let _next = CancellationToken::new_search();
    assert!(
        cache
            .refine_literal(&scope, "ab", options, cancelled)
            .unwrap()
            .is_none()
    );
    assert!(
        cache
            .match_fuzzy(Some(&scope), "ab", options, false, cancelled)
            .is_none()
    );
    let before = scope.clone();
    assert!(
        cache
            .sort_relevant(&mut scope, "ab", 0, options, cancelled)
            .is_none()
    );
    assert_eq!(scope, before);
}

fn reference_strength(name: &str, re: &regex::Regex) -> u8 {
    let word = |c: char| c.is_alphanumeric() || is_combining_mark(c);
    let stem = name.rfind('.').filter(|&pos| pos != 0);
    re.find_iter(name)
        .map(|hit| {
            let start = hit.start() == 0;
            let left = !name[..hit.start()].chars().next_back().is_some_and(word);
            let right = !name[hit.end()..].chars().next().is_some_and(word);
            match (start, left, right) {
                (true, _, _) if hit.end() == name.len() => 7,
                (true, _, _) if stem == Some(hit.end()) => 6,
                (true, _, true) => 5,
                (_, true, true) => 4,
                (true, _, _) => 3,
                (_, true, _) => 2,
                _ => 1,
            }
        })
        .max()
        .unwrap_or(0)
}

#[test]
fn compound_ranking_preserves_all_ties_and_full_phrase_order() {
    let cache = catalog(1029, 353);
    let token = CancellationToken::noop();
    let ids = cache.search_empty(token).unwrap();
    let options = SearchOptions {
        case_insensitive: true,
    };
    let literal = |s: &str| {
        RegexBuilder::new(&regex::escape(s))
            .case_insensitive(true)
            .build()
            .unwrap()
    };
    for query in [
        "a b",
        "a b s",
        "a b s k",
        "a | b | s",
        "abx ab",
        "海 s",
        "报告 海图",
    ] {
        let terms: Vec<_> = query
            .split_whitespace()
            .filter(|s| *s != "|")
            .map(literal)
            .collect();
        let phrase = (!query.contains('|')).then(|| literal(query));
        let mut expected = ids.clone();
        expected.sort_by_cached_key(|&id| {
            let name = cache
                .catalog_entry(id)
                .unwrap()
                .filename
                .rsplit('\\')
                .next()
                .unwrap()
                .nfd()
                .collect::<String>();
            let scores: Vec<_> = terms.iter().map(|t| reference_strength(&name, t)).collect();
            let count = scores.iter().filter(|&&score| score > 0).count();
            let phrase_score = phrase
                .as_ref()
                .filter(|_| count == terms.len())
                .map_or(0, |pattern| reference_strength(&name, pattern));
            (
                Reverse((count, phrase_score, scores.iter().sum::<u8>())),
                id,
            )
        });
        let mut actual = ids.clone();
        actual.reverse();
        cache
            .sort_relevant(&mut actual, query, 0, options, token)
            .unwrap();
        assert_eq!(actual, expected, "{query}");
    }
}
