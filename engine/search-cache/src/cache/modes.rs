use super::*;
use everything_mac_syntax::{ArgumentKind, ExtendedFilter, FilterArgument};
use unicode_normalization::{UnicodeNormalization, char::is_combining_mark};

const PATH: u8 = 1;
const WORD: u8 = 2;
const REGEX: u8 = 4;
const FOLD: u8 = 8;

pub(crate) fn fold(text: &str) -> String {
    text.nfd().filter(|c| !is_combining_mark(*c)).collect()
}

fn matching_term(text: &str, flags: u8, raw_regex: bool) -> Expr {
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
        self.search_with_expr_transform(query, base.as_ref(), options, token, |e| {
            if flags == 0 {
                e
            } else {
                apply_to_words(e, flags)
            }
        })
    }
}
