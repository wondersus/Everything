use super::*;
use crate::name_index::supports_literal_lookup;
use everything_mac_syntax::{ArgumentKind, ExtendedFilter, FilterArgument};
use unicode_normalization::{UnicodeNormalization, char::is_combining_mark};

const PATH: u8 = 1;
pub(super) const WORD: u8 = 2;
pub(super) const REGEX: u8 = 4;
pub(super) const FOLD: u8 = 8;

pub(crate) fn fold(text: &str) -> String {
    text.nfd().filter(|c| !is_combining_mark(*c)).collect()
}

fn matching_term(text: &str, flags: u8, raw_regex: bool) -> Expr {
    if !raw_regex && flags & PATH == 0 && text.contains('/') {
        return Expr::Term(Term::Filter(Filter {
            kind: FilterKind::Extended(ExtendedFilter::SegmentedPath {
                whole_word: flags & WORD != 0,
                fold: flags & FOLD != 0,
            }),
            argument: Some(FilterArgument { raw: text.to_owned(), kind: ArgumentKind::Bare }),
        }));
    }
    let value = if flags & FOLD != 0 {
        fold(text)
    } else {
        text.to_owned()
    };
    let mut pattern = if raw_regex {
        value
    } else if value.contains(['*', '?']) {
        format!(
            "^{}$",
            regex::escape(&value)
                .replace(r"\*", ".*")
                .replace(r"\?", ".")
        )
    } else {
        regex::escape(&value)
    };
    if flags & WORD != 0 {
        pattern = format!(r"\b(?:{pattern})\b");
    }
    let kind = match (flags & PATH != 0, flags & FOLD != 0) {
        (true, true) => ExtendedFilter::FoldPath,
        (false, true) => ExtendedFilter::FoldName,
        (true, false) => ExtendedFilter::RegexPath,
        (false, false) => return Expr::Term(Term::Regex(pattern)),
    };
    Expr::Term(Term::Filter(Filter {
        kind: FilterKind::Extended(kind),
        argument: Some(FilterArgument {
            raw: pattern,
            kind: ArgumentKind::Bare,
        }),
    }))
}
fn apply_to_words(expr: Expr, flags: u8) -> Expr {
    match expr {
        Expr::Term(Term::Word(s)) => matching_term(&s, flags, false),
        Expr::Term(Term::Regex(s)) => matching_term(&s, flags, true),
        Expr::And(v) => Expr::And(v.into_iter().map(|e| apply_to_words(e, flags)).collect()),
        Expr::Or(v) => Expr::Or(v.into_iter().map(|e| apply_to_words(e, flags)).collect()),
        Expr::Not(v) => Expr::Not(Box::new(apply_to_words(*v, flags))),
        e => e,
    }
}
impl SearchCache {
    pub fn is_extension_category(category: &str) -> bool {
        matches!(category, "doc:" | "pic:" | "audio:" | "video:" | "zip:" | "type:code" | "ext:app")
    }

    /// A category usually matches more names than a specific filename. Sample
    /// a bounded number of slots to avoid reversing that order for broad terms.
    /// The estimate only chooses the plan, never which items match.
    fn selective_filename(&self, query: &str, options: SearchOptions) -> bool {
        if query.contains(['/', '\\', '~', '"']) || !crate::segment::is_normalization_inert(query) {
            return false;
        }
        let Ok(parsed) = parse_query(query) else { return false };
        let text = match &parsed.expr {
            Expr::Term(Term::Word(word)) => word.split(['*', '?']).next().unwrap_or(""),
            Expr::Term(Term::Filter(Filter {
                kind: FilterKind::Extended(ExtendedFilter::Exact | ExtendedFilter::Start),
                argument: Some(arg),
            })) => &arg.raw,
            _ => return false,
        };
        if text.len() < 3 || !supports_literal_lookup(text)
            || self.is_catalog() && text.split(';').any(|item| item.eq_ignore_ascii_case("sha256"))
        {
            return false;
        }
        let len = self.file_nodes.len();
        let samples = len.min(61);
        let mut seen = 0;
        let mut hits = 0;
        for i in 0..samples {
            let Some(node) = self.file_nodes.get(SlabIndex::new(i * len / samples)) else {
                continue;
            };
            seen += 1;
            let name = node.name();
            let matched = if options.case_insensitive {
                name.as_bytes().windows(text.len()).any(|s| s.eq_ignore_ascii_case(text.as_bytes()))
            } else {
                name.contains(text)
            };
            hits += usize::from(matched);
        }
        hits * 8 < seen
    }

    /// Match switches transform only text predicates. File properties retain their typed semantics.
    pub fn configured_search(
        &mut self,
        query: &str,
        directory: &str,
        category: &str,
        flags: u8,
        options: SearchOptions,
        token: CancellationToken,
    ) -> Result<SearchOutcome> {
        if flags & FUZZY != 0 && flags & (PATH | WORD | REGEX) != 0 {
            anyhow::bail!("模糊搜索不能与完整路径、完整单词或正则表达式同时使用");
        }
        // An empty fuzzy query follows the same path as its ordinary counterpart.
        let flags = if query.is_empty() { flags & !FUZZY } else { flags };
        // Both predicates preserve name/posting order. Applying the category
        // inside the transform keeps its extension list out of the highlights
        // and reuses the normal file and package-directory rules.
        if (flags == 0 || flags == FUZZY)
            && directory.is_empty()
            && Self::is_extension_category(category)
            && self.selective_filename(query, options)
            && let Ok(filter) = parse_query(category)
        {
            if flags == FUZZY {
                // Filter just the matched names, not every item in a broad category.
                let mut outcome = self.configured_search(query, "", "", flags, options, token)?;
                if let Some(matches) = outcome.nodes.take() {
                    outcome.nodes = self.evaluate_expr(&filter.expr, Some(&matches), options, token)?;
                }
                return Ok(outcome);
            }
            return self.search_with_expr_transform(query, None, options, token, |expr| {
                Expr::And(vec![expr, filter.expr.clone()])
            });
        }
        // A single filename predicate has the same meaning with or without a
        // type filter. Reduce that candidate set before inspecting item types.
        if category == "folder:"
            && flags & REGEX == 0
            && parse_query(query).is_ok_and(|parsed| match parsed.expr {
                Expr::Term(Term::Word(_)) => true,
                Expr::Term(Term::Filter(Filter {
                    kind: FilterKind::Extended(ExtendedFilter::Exact | ExtendedFilter::Start),
                    argument: Some(argument),
                })) => supports_literal_lookup(&argument.raw),
                _ => false,
            })
        {
            let mut outcome = self.configured_search(query, directory, "", flags, options, token)?;
            if let Some(matches) = outcome.nodes.take() {
                outcome.nodes = self.evaluate_type_filter(
                    NodeFileType::Dir, Some(matches), None, options, token,
                )?;
            }
            return Ok(outcome);
        }
        if flags == 0 && category.is_empty() {
            return self.search_query_with_options(
                SearchQuery {
                    query: (!query.is_empty()).then(|| query.to_owned()),
                    directory_query: (!directory.is_empty()).then(|| directory.to_owned()),
                },
                options,
                token,
            );
        }
        let mut base = None;
        if !directory.is_empty() {
            base = self
                .search_directory_scope(directory, options, token)?
                .nodes;
            if base.is_none() {
                return Ok(SearchOutcome::cancelled());
            }
        }
        if !category.is_empty() {
            base = self
                .search_with_options_base(category, base.as_ref(), options, token)?
                .nodes;
            if base.is_none() {
                return Ok(SearchOutcome::cancelled());
            }
        }
        if query.trim().is_empty() {
            return Ok(SearchOutcome::new(
                base.or_else(|| self.search_empty(token)),
                vec![],
            ));
        }
        if flags & REGEX != 0 {
            let expr = matching_term(query, flags, true);
            let mut ids = self.evaluate_expr(&expr, base.as_ref(), options, token)?;
            if let Some(ids) = &mut ids {
                self.exclude_strict_ancestors(ids);
            }
            return Ok(SearchOutcome::new(ids, vec![]));
        }
        if flags & FUZZY != 0 {
            let parsed = parse_query(query).map_err(|err| anyhow!("Failed to parse query: {err}"))?;
            let mut expanded = expand_query_home_dirs(parsed);
            fuzzy::prepare(&mut expanded.expr, flags & FOLD != 0);
            return self.search_prepared_query(expanded, base.as_ref(), options, token, |e| {
                if flags & FOLD == 0 { e } else { apply_to_words(e, FOLD) }
            });
        }
        self.search_with_expr_transform(query, base.as_ref(), options, token, |e| {
            if flags == 0 {
                e
            } else {
                apply_to_words(e, flags)
            }
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn selective_names_match_category_first_for_files_packages_and_efu_ancestors() {
        let dir = tempdir::TempDir::new("category_names").unwrap();
        let path = dir.path().join("names.efu");
        let mut data = String::from("Filename,Attributes\n");
        for i in 0..512 {
            data.push_str(&format!("C:\\Data\\entry-{i}.txt,32\n"));
        }
        for parent in ["A", "B"] {
            for (name, attr) in [
                ("Report.pdf", 32), ("Report.pages", 16), ("Report.txt", 16),
                ("Report.jpg", 32), ("Report.swift", 32), ("Report.zip", 32),
                ("Report.app", 16), ("Report.mp3", 32), ("Report.MOV", 32),
                ("Report-hidden.app\\child.txt", 32), ("工作计划.md", 32),
            ] {
                data.push_str(&format!("C:\\{parent}\\{name},{attr}\n"));
            }
        }
        std::fs::write(&path, data).unwrap();
        let mut cache = SearchCache::open_catalog(&path, &NEVER_STOPPED).unwrap();
        let token = CancellationToken::noop();
        for case_insensitive in [true, false] {
            let options = SearchOptions { case_insensitive };
            assert!(!cache.selective_filename("entry", options));
            assert!(!cache.selective_filename("entry*.txt", options));
            assert!(!cache.selective_filename("Report|entry", options));
            assert!(!cache.selective_filename("exact:sha256", options));
            for category in ["doc:", "pic:", "audio:", "video:", "zip:", "type:code", "ext:app"] {
                let base = cache.search_with_options(category, options, token).unwrap();
                for query in ["Report", "report*", "exact:Report.pdf", "startswith:Rep", "工作", "missing"] {
                    assert!(cache.selective_filename(query, options), "{query}");
                    let expected = cache.search_with_options_base(query, base.nodes.as_ref(), options, token).unwrap();
                    let actual = cache.configured_search(query, "", category, 0, options, token).unwrap();
                    assert_eq!(actual.nodes, expected.nodes, "{category} {query}");
                    assert_eq!(actual.highlights, expected.highlights, "{category} {query}");
                }
            }
        }
    }
}
