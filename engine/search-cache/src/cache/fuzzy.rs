//! Ordered filename matching. Use the existing dictionary and postings, never a
//! second index. The cheap forward scan rejects misses before ranking any hits.
use super::*;
use crate::segment::is_ascii_or_han;
use everything_mac_syntax::{ArgumentKind, ExtendedFilter, FilterArgument};
use std::borrow::Cow;
use unicode_normalization::{IsNormalized, UnicodeNormalization, is_nfc_quick};

pub const FUZZY: u8 = 16;

// Run before removing quotes. Negative terms keep literal exclusion semantics.
fn visit_words(expr: &mut Expr, visit: &mut impl FnMut(&mut Term)) {
    match expr {
        Expr::And(parts) | Expr::Or(parts) => {
            for part in parts {
                visit_words(part, visit);
            }
        }
        Expr::Term(term)
            if matches!(&*term, Term::Word(s)
            if !s.is_empty() && !s.contains(['"', '/', '\\', '*', '?'])) =>
        {
            visit(term)
        }
        _ => {}
    }
}

pub(super) fn prepare(expr: &mut Expr, fold: bool) {
    visit_words(expr, &mut |term| {
        let Term::Word(raw) = term else {
            unreachable!()
        };
        *term = Term::Filter(Filter {
            kind: FilterKind::Extended(ExtendedFilter::FuzzyName { fold }),
            argument: Some(FilterArgument {
                raw: std::mem::take(raw),
                kind: ArgumentKind::Bare,
            }),
        });
    });
}

/// Only positive, unquoted words should receive scattered highlights in the UI.
pub fn fuzzy_terms(query: &str) -> Vec<String> {
    let Ok(parsed) = parse_query(query) else {
        return Vec::new();
    };
    let mut terms = Vec::new();
    visit_words(&mut expand_query_home_dirs(parsed).expr, &mut |term| {
        if let Term::Word(text) = term {
            terms.push(std::mem::take(text));
        }
    });
    terms
}

fn normalize(text: &str, fold: bool) -> Cow<'_, str> {
    if is_ascii_or_han(text) {
        Cow::Borrowed(text)
    } else if fold {
        Cow::Owned(modes::fold(text))
    } else if is_nfc_quick(text.chars()) == IsNormalized::Yes {
        Cow::Borrowed(text)
    } else {
        Cow::Owned(text.nfc().collect())
    }
}

pub(super) struct Pattern {
    text: String,
    chars: Vec<char>,
    insensitive: bool,
    fold: bool,
    ascii_only: bool,
    can_match_ascii: bool,
}

impl Pattern {
    pub(super) fn new(text: &str, options: SearchOptions, fold: bool) -> Self {
        let text = normalize(text, fold).into_owned();
        let chars: Vec<_> = text.chars().collect();
        let insensitive = options.case_insensitive;
        // NFC can turn K, Greek question mark and varia into ASCII. Long s
        // and dotless i also have an ASCII uppercase equivalent.
        let ascii_only = text.is_ascii()
            && !fold
            && !text.contains(['K', ';', '\u{60}'])
            && !(insensitive && text.contains(['k', 's', 'S', 'i', 'I']));
        let can_match_ascii = text.is_ascii()
            || insensitive
                && chars.iter().all(|c| {
                    c.is_ascii()
                        || c.to_uppercase().all(|x| x.is_ascii())
                        || c.to_lowercase().all(|x| x.is_ascii())
                });
        Self {
            text,
            chars,
            insensitive,
            fold,
            ascii_only,
            can_match_ascii,
        }
    }

    #[inline]
    fn equal(&self, a: char, b: char) -> bool {
        if a == b {
            return true;
        }
        if !self.insensitive {
            return false;
        }
        if a.is_ascii() && b.is_ascii() {
            return a.eq_ignore_ascii_case(&b);
        }
        if ('一'..='鿿').contains(&a) || ('一'..='鿿').contains(&b) {
            return false;
        }
        a.to_lowercase().eq(b.to_lowercase()) || a.to_uppercase().eq(b.to_uppercase())
    }

    fn matches(&self, name: &str) -> bool {
        if self.chars.is_empty() {
            return false;
        }
        if name.is_ascii() {
            if !self.can_match_ascii || name.len() < self.chars.len() {
                return false;
            }
            if self.text.is_ascii() {
                return self.matches_bytes(name);
            }
        } else if self.ascii_only {
            // NFC may remove an ASCII base letter, but cannot introduce any
            // required bytes here. Only rescan when normalization changed it.
            return self.matches_bytes(name)
                && match normalize(name, false) {
                    Cow::Borrowed(_) => true,
                    Cow::Owned(nfc) => self.matches_bytes(&nfc),
                };
        } else if ('一'..='鿿').contains(&self.chars[0])
            && !name.contains(self.chars[0])
            && name.chars().all(|c| c <= '鿿')
        {
            // Below this bound a missing basic Han character cannot appear
            // through normalization. Compatibility ideographs must fall through.
            return false;
        }
        let name = normalize(name, self.fold);
        let mut chars = name.chars();
        self.chars.iter().all(|&c| chars.any(|b| self.equal(b, c)))
    }

    #[inline]
    fn matches_bytes(&self, name: &str) -> bool {
        let mut bytes = name.bytes();
        if self.insensitive {
            self.text
                .bytes()
                .all(|c| bytes.any(|b| b.eq_ignore_ascii_case(&c)))
        } else {
            self.text.bytes().all(|c| bytes.any(|b| b == c))
        }
    }

    /// The terms in one query share normalization flags. Each worker normalizes
    /// a name once for all terms and reuses its Unicode scratch space.
    pub(super) fn scorer(terms: &[Self]) -> impl FnMut(&str) -> u8 {
        let ascii_terms = terms.iter().all(|term| term.text.is_ascii());
        let mut chars = Vec::new();
        move |name| {
            let name = normalize(name, terms[0].fold);
            let total: usize = if ascii_terms && name.is_ascii() {
                terms.iter().map(|t| usize::from(t.quality(name.as_bytes(), t.text.as_bytes()))).sum()
            } else {
                chars.clear();
                chars.extend(name.chars());
                terms.iter().map(|t| usize::from(t.quality(&chars, &t.chars))).sum()
            };
            (total / terms.len()) as u8
        }
    }

    #[cfg(test)]
    fn score(&self, name: &str) -> u8 {
        Self::scorer(std::slice::from_ref(self))(name)
    }

    // A backward pass tightens the first window. Prefer exact names, stems and
    // contiguous runs, then short gaps, initials and camel-case boundaries.
    fn quality<T: Copy + Into<char>>(&self, name: &[T], term: &[T]) -> u8 {
        if term.is_empty() || name.len() < term.len() {
            return 0;
        }
        let eq = |a: T, b: T| self.equal(a.into(), b.into());
        let mut end = 0;
        for &c in term {
            while end < name.len() && !eq(name[end], c) {
                end += 1;
            }
            if end == name.len() {
                return 0;
            }
            end += 1;
        }
        if end == term.len() {
            if end == name.len() {
                return 240;
            }
            if name[end].into() == '.' && !name[end + 1..].iter().any(|&c| c.into() == '.') {
                return 232;
            }
            return if name[end].into().is_alphanumeric() {
                212
            } else {
                224
            };
        }
        let boundary = |i: usize| {
            if i == 0 {
                return true;
            }
            let prev = name[i - 1].into();
            let c = name[i].into();
            !prev.is_alphanumeric()
                || prev.is_lowercase() && c.is_uppercase()
                || !prev.is_numeric() && c.is_numeric()
        };
        let mut start = end;
        let mut boundaries = 0;
        let mut breaks = 0;
        for &c in term.iter().rev() {
            let next = start;
            start -= 1;
            while !eq(name[start], c) {
                start -= 1;
            }
            boundaries += usize::from(boundary(start));
            breaks += usize::from(next != start + 1);
        }
        if breaks == 0 {
            return if boundary(start) { 202 } else { 188 };
        }
        // A later literal beats an early scattered match. Bound the extra work
        // for long pasted text instead of allocating a name × term matrix.
        if term.len() <= 24
            && end < name.len()
            && name[end + 1 - term.len()..]
                .windows(term.len())
                .any(|s| s.iter().zip(term).all(|(&a, &b)| eq(a, b)))
        {
            return 188;
        }
        let gaps = end - start - term.len();
        let bonus = usize::from(start == 0) * 22 + boundaries.min(4) * 12;
        let penalty = gaps.min(60) + 7 * breaks.min(6) + start.min(12);
        (105 + bonus).saturating_sub(penalty).max(1) as u8
    }
}

impl SearchCache {
    /// Callers reusing a previous result set must verify mode, scope, revision
    /// and that the new plain term extends the previous one.
    pub fn match_fuzzy(
        &self,
        base: Option<&[SlabIndex]>,
        text: &str,
        options: SearchOptions,
        fold: bool,
        token: CancellationToken,
    ) -> Option<Vec<SlabIndex>> {
        token.is_cancelled()?;
        let pattern = Pattern::new(text, options, fold);
        let Some(base) = base else {
            return self
                .name_index
                .matching_nodes(|| |name| pattern.matches(name), token);
        };
        // Workers only need to clone a shared reference to the immutable pattern.
        self.narrow_names(base, &&pattern, |p, name| p.matches(name), token)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pattern(text: &str) -> Pattern {
        Pattern::new(
            text,
            SearchOptions {
                case_insensitive: true,
            },
            false,
        )
    }

    #[test]
    fn ordered_unicode_names_and_boundaries() {
        let term = pattern("evth");
        assert!(term.matches("Everything.app"));
        assert!(!term.matches("ehtv.txt"));
        assert!(!pattern("aaa").matches("a-a"));
        assert!(pattern("海记").matches("海岸笔记.md"));
        assert!(pattern("é图").matches("e\u{301}张图.png"));
        assert!(pattern("🔎记").matches("🔎测试笔记"));
        assert!(!pattern("e").matches("é"));
        assert!(Pattern::new("e", SearchOptions::default(), true).matches("é"));
        assert!(!Pattern::new("evth", SearchOptions::default(), false).matches("Everything"));
        let q = pattern("abc");
        let names = [
            "abc",
            "abc.txt",
            "abcde",
            "the-abc",
            "aBigCat",
            "axxxxxbxxc",
            "acb",
        ];
        let ranks = names.map(|name| q.score(name));
        assert!(ranks.windows(2).all(|w| w[0] > w[1]), "{ranks:?}");
    }

    #[test]
    fn grammar_scope_and_refinement_keep_the_same_membership() {
        let temp = tempdir::TempDir::new("fuzzy").unwrap();
        let root = temp.path().canonicalize().unwrap();
        for file in [
            "Everything.md",
            "Evth.md",
            "Everything.txt",
            "EvidenceThatHelps.md",
            "海岸笔记.md",
        ] {
            std::fs::write(root.join(file), "").unwrap();
        }
        std::fs::create_dir(root.join("EveryThing")).unwrap();
        let mut cache = SearchCache::walk_fs(&root);
        let options = SearchOptions {
            case_insensitive: true,
        };
        let token = CancellationToken::noop();
        let mut run = |q: &str, category: &str, flags: u8| {
            let mut ids = cache
                .configured_search(q, "", category, flags, options, token)
                .unwrap()
                .nodes
                .unwrap();
            cache
                .sort_relevant(&mut ids, q, flags, options, token)
                .unwrap();
            ids
        };
        let all = run("evth", "", FUZZY);
        assert_eq!(all.len(), 5);
        assert_eq!(run("", "", FUZZY), run("", "", 0));
        assert_eq!(
            run("", "doc:", FUZZY | modes::FOLD),
            run("", "doc:", modes::FOLD)
        );
        assert_eq!(run("evth", "", 0).len(), 1);
        assert_eq!(run("\"evth\"", "", FUZZY).len(), 1);
        assert_eq!(run("evth ext:md", "", FUZZY).len(), 3);
        assert_eq!(run("evth !evth", "", FUZZY).len(), 4);
        assert_eq!(run("evth", "folder:", FUZZY).len(), 1);
        assert_eq!(run("evth", "doc:", FUZZY).len(), 4);
        assert_eq!(run("海记 | evth", "", FUZZY).len(), 6);
        assert_eq!(run("ev*ng.txt", "", FUZZY), run("ev*ng.txt", "", 0));
        let prev = run("evt", "", FUZZY);
        assert_eq!(cache.file_nodes[all[0]].name(), "Evth.md");
        let mut refined = cache
            .match_fuzzy(Some(&prev), "evth", options, false, token)
            .unwrap();
        cache
            .sort_relevant(&mut refined, "evth", FUZZY, options, token)
            .unwrap();
        assert_eq!(refined, all);
        assert!(
            cache
                .configured_search("evt", "", "", FUZZY | modes::REGEX, options, token)
                .is_err()
        );
        assert_eq!(
            fuzzy_terms("evth \"txt\" !test ext:md *.pdf foo/bar"),
            ["evth"]
        );
    }
}
