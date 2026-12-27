use super::*;
use crate::segment::build_modified_segment_matchers;
use everything_mac_syntax::ExtendedFilter as Kind;
use regex::{RegexBuilder, bytes};
use std::collections::HashMap;
use std::fs::{File, OpenOptions};
use std::io::Read;
use std::os::unix::fs::OpenOptionsExt;

impl SearchCache {
    pub(super) fn evaluate_extended(
        &mut self,
        kind: Kind,
        arg: Option<&FilterArgument>,
        base: Option<Vec<SlabIndex>>,
        options: SearchOptions,
        token: CancellationToken,
    ) -> Result<Option<Vec<SlabIndex>>> {
        let text = arg.map_or("", |a| a.raw.as_str());
        if let Kind::FuzzyName { fold } = kind {
            return Ok(self.match_fuzzy(base.as_deref(), text, options, fold, token));
        }
        if let Kind::SegmentedPath { whole_word, fold } = kind {
            let segments = query_segmentation(text);
            if segments.is_empty() {
                bail!("Unprocessable term: {text:?}");
            }
            let matchers = build_modified_segment_matchers(&segments, options, whole_word, fold)?;
            return Ok(self.match_scoped_segments(&matchers, base.as_ref(), token));
        }
        if let Kind::Picture | Kind::Zip = kind {
            return self.evaluate_type_macro(
                if kind == Kind::Picture {
                    "picture"
                } else {
                    "archive"
                },
                base,
                arg,
                options,
                token,
            );
        }
        let catalog_hash = self.is_catalog()
            && arg.is_some_and(|a| a.raw.to_lowercase().split(';').any(|p| p == "sha256"));
        // Without a separator a path literal must match within one component.
        // Structural ancestors are valid matches but never output rows.
        if kind == Kind::Path && base.is_none() && !catalog_hash
            && supports_literal_lookup(text) && !text.contains('/')
        {
            let matcher = RegexBuilder::new(&regex::escape(text))
                .case_insensitive(options.case_insensitive).build()?;
            let Some(mut ids) = self.name_index.matching_literal(
                text, options.case_insensitive, &matcher, token,
            ) else { return Ok(None) };
            ids.retain(|&id| self.file_nodes[id].parent().is_some());
            if ids.iter().all(|&id| self.file_nodes[id].children.is_empty()) {
                self.exclude_strict_ancestors(&mut ids);
                return Ok(token.is_cancelled().map(|()| ids));
            }
            let mut covered = NodeSet::default();
            let mut visited = 0;
            while let Some(id) = ids.pop() {
                if token.is_cancelled_sparse(visited).is_none() {
                    return Ok(None);
                }
                visited += 1;
                if covered.insert(id) {
                    ids.extend_from_slice(&self.file_nodes[id].children);
                }
            }
            return Ok(self.search_empty(token).and_then(|mut nodes| {
                nodes.retain(|&id| covered.contains(id));
                token.is_cancelled().map(|()| nodes)
            }));
        }
        if base.is_none()
            && supports_literal_lookup(text)
            && (kind == Kind::Exact || (kind == Kind::Start && !catalog_hash))
        {
            let lookup = if kind == Kind::Exact {
                NameLookup::Exact
            } else {
                NameLookup::Prefix
            };
            let mut nodes = self.name_index.literal_nodes(text, lookup, options.case_insensitive, token)?;
            if let Some(nodes) = &mut nodes {
                self.exclude_strict_ancestors(nodes);
            }
            return Ok(nodes);
        }
        let Some(nodes) = self.nodes_from_base(base, token) else {
            return Ok(None);
        };
        if catalog_hash || self.is_catalog() && matches!(
            kind, Kind::Content | Kind::Utf8Content | Kind::Utf16Content | Kind::Utf16BEContent
        ) {
            bail!("离线文件清单只保存元数据，无法读取文件内容");
        }
        match kind {
            Kind::Duplicate
            | Kind::SizeDuplicate
            | Kind::AttribDuplicate
            | Kind::DateDuplicate
            | Kind::Unique
            | Kind::Distinct => self.duplicates(kind, text, nodes, options, token),
            Kind::Content | Kind::Utf8Content | Kind::Utf16Content | Kind::Utf16BEContent => {
                if text.is_empty() {
                    bail!("content: requires text");
                }
                let matcher = bytes::RegexBuilder::new(&regex::escape(text))
                    .case_insensitive(options.case_insensitive)
                    .build()?;
                let units: Vec<_> = text.encode_utf16().collect();
                let wide: Vec<u8> = units
                    .iter()
                    .flat_map(|c| {
                        if kind == Kind::Utf16BEContent {
                            c.to_be_bytes()
                        } else {
                            c.to_le_bytes()
                        }
                    })
                    .collect();
                let result = filter_nodes(nodes, token, |id| {
                    token.is_cancelled().is_some()
                        && self.file_nodes[id].file_type_hint() == NodeFileType::File
                        && self.node_path(id).is_some_and(|p| {
                            regular_file(&p).is_some_and(|file| {
                                scan_content(file, &matcher, &wide, kind, text.len(), token)
                            })
                        })
                });
                Ok(result.filter(|_| token.is_cancelled().is_some()))
            }
            Kind::Length
            | Kind::Parents
            | Kind::ChildCount
            | Kind::ChildFiles
            | Kind::ChildFolders => {
                let predicate = SizePredicate::parse(
                    arg.ok_or_else(|| anyhow!("A number or range is required"))?,
                )?;
                Ok(filter_nodes(nodes, token, |id| {
                    let node = &self.file_nodes[id];
                    let count = match kind {
                        Kind::Length => node.name().encode_utf16().count(),
                        Kind::Parents => {
                            let mut parent = node.parent();
                            let mut count = 0;
                            while let Some(p) = parent {
                                parent = self.file_nodes[p].parent();
                                count += 1;
                            }
                            count
                        }
                        _ if node.file_type_hint() != NodeFileType::Dir => return false,
                        _ if !self.is_catalog() && fswalk::privacy::application(Path::new(node.name())) => {
                            // The bundle contents are unknown, even if there are no indexed children.
                            return false;
                        }
                        Kind::ChildCount => node.children.len(),
                        _ => node
                            .children
                            .iter()
                            .filter(|&&child| {
                                (self.file_nodes[child].file_type_hint() == NodeFileType::Dir)
                                    == (kind == Kind::ChildFolders)
                            })
                            .count(),
                    };
                    predicate.matches(count as u64)
                }))
            }
            Kind::Empty | Kind::NoExt | Kind::Hidden | Kind::Attrib => {
                let attrs = text.to_ascii_uppercase();
                if kind == Kind::Attrib
                    && (attrs.is_empty() || !attrs.chars().all(|c| "DHALR".contains(c)))
                {
                    bail!("attrib: supports D, H, A, L and R");
                }
                Ok(filter_nodes(nodes, token, |id| {
                    let node = &self.file_nodes[id];
                    let dir = node.file_type_hint() == NodeFileType::Dir;
                    match kind {
                        Kind::Empty => dir && node.children.is_empty()
                            && (self.is_catalog() || !fswalk::privacy::application(Path::new(node.name()))),
                        Kind::NoExt => {
                            !dir && Path::new(node.name())
                                .extension()
                                .is_none_or(|s| s.is_empty())
                        }
                        Kind::Hidden => node.name().starts_with('.'),
                        _ if self.is_catalog() => self
                            .catalog_entry(id)
                            .and_then(|r| r.attributes)
                            .is_some_and(|flags| {
                                attrs.chars().all(|c| {
                                    flags
                                        & match c {
                                            'D' => 16,
                                            'A' => 32,
                                            'H' => 2,
                                            'R' => 1,
                                            'L' => 1024,
                                            _ => 0,
                                        }
                                        != 0
                                })
                            }),
                        _ => attrs.chars().all(|c| match c {
                            'D' => dir,
                            'A' => !dir,
                            'H' => node.name().starts_with('.'),
                            'L' | 'R' => self
                                .node_path(id)
                                .and_then(|p| p.symlink_metadata().ok())
                                .is_some_and(|m| {
                                    if c == 'L' {
                                        m.is_symlink()
                                    } else {
                                        m.permissions().readonly()
                                    }
                                }),
                            _ => false,
                        }),
                    }
                }))
            }
            _ => {
                if text.is_empty() {
                    bail!("A search term is required");
                }
                let pattern = match kind {
                    Kind::RegexPath | Kind::FoldName | Kind::FoldPath => text.to_owned(),
                    _ => {
                        let literal = regex::escape(text).replace(r"\*", ".*").replace(r"\?", ".");
                        match kind {
                            Kind::WholeWord => format!(r"\b{literal}\b"),
                            Kind::Start => format!("^{literal}"),
                            Kind::End => format!("{literal}$"),
                            Kind::Exact => format!("^{literal}$"),
                            _ => literal,
                        }
                    }
                };
                let insensitive = if kind == Kind::Case {
                    false
                } else {
                    kind == Kind::NoCase || options.case_insensitive
                };
                let matcher = RegexBuilder::new(&pattern)
                    .case_insensitive(insensitive)
                    .build()?;
                Ok(filter_nodes(nodes, token, |id| {
                    let node = &self.file_nodes[id];
                    match kind {
                        Kind::FoldName => matcher.is_match(&crate::cache::modes::fold(node.name())),
                        Kind::FoldPath => self.node_path(id).is_some_and(|p| {
                            matcher.is_match(&crate::cache::modes::fold(&p.to_string_lossy()))
                        }),
                        Kind::Path | Kind::RegexPath => self
                            .node_path(id)
                            .is_some_and(|p| matcher.is_match(&p.to_string_lossy())),
                        Kind::Child | Kind::ChildFile | Kind::ChildFolder => {
                            node.children.iter().any(|&child| {
                                let item = &self.file_nodes[child];
                                (kind == Kind::Child
                                    || (item.file_type_hint() == NodeFileType::Dir)
                                        == (kind == Kind::ChildFolder))
                                    && matcher.is_match(item.name())
                            })
                        }
                        _ => matcher.is_match(node.name()),
                    }
                }))
            }
        }
    }

    fn duplicates(
        &mut self,
        kind: Kind,
        text: &str,
        nodes: Vec<SlabIndex>,
        options: SearchOptions,
        token: CancellationToken,
    ) -> Result<Option<Vec<SlabIndex>>> {
        let prop = match kind {
            Kind::SizeDuplicate => "size",
            Kind::DateDuplicate => "dm",
            Kind::AttribDuplicate => "attributes",
            _ if text.is_empty() => "name",
            _ => text,
        };
        let prop = prop.to_ascii_lowercase();
        let props: Vec<_> = prop.split(';').collect();
        if !props.iter().all(|p| {
            matches!(
                *p,
                "name" | "size" | "dm" | "dc" | "attributes" | "ext" | "path" | "sha256"
            )
        }) {
            bail!(
                "Supported duplicate properties: name, size, ext, path, dc, dm, attributes, sha256"
            );
        }
        let hashing = props.contains(&"sha256");
        if (hashing || props.iter().any(|p| matches!(*p, "size" | "dm" | "dc")))
            && self.load_missing_metadata(&nodes, false, token).is_none()
        {
            return Ok(None);
        }
        let mut sizes = HashMap::new();
        if hashing {
            for (i, &id) in nodes.iter().enumerate() {
                if token.is_cancelled_sparse(i).is_none() {
                    return Ok(None);
                }
                if let Some(m) = self.file_nodes[id].metadata.as_ref() {
                    if m.r#type() == NodeFileType::File {
                        *sizes.entry(m.size()).or_insert(0usize) += 1;
                    }
                }
            }
        }
        let mut groups = HashMap::<Vec<String>, Vec<SlabIndex>>::new();
        let mut singly = Vec::new();
        for (i, &id) in nodes.iter().enumerate() {
            if token.is_cancelled_sparse(i).is_none() {
                return Ok(None);
            }
            let node = &self.file_nodes[id];
            let meta = node.metadata.as_ref();
            let mut key = Vec::with_capacity(props.len());
            let mut available = true;
            for &property in &props {
                let value = match property {
                    "size" => meta
                        .as_ref()
                        .filter(|m| m.size() >= 0)
                        .map(|m| m.size().to_string()),
                    "dc" => meta.as_ref().and_then(|m| m.ctime()).map(|v| v.to_string()),
                    "dm" => meta.as_ref().and_then(|m| m.mtime()).map(|v| v.to_string()),
                    "attributes" => Some(format!(
                        "{}{}",
                        node.file_type_hint() == NodeFileType::Dir,
                        node.name().starts_with('.')
                    )),
                    "path" => self
                        .node_path(id)
                        .and_then(|p| p.parent().map(|p| p.to_string_lossy().into_owned())),
                    "ext" => Some(extension_of(node.name()).unwrap_or("").to_lowercase()),
                    "sha256" => {
                        let Some(m) = &meta else {
                            available = false;
                            break;
                        };
                        if m.r#type() != NodeFileType::File {
                            available = false;
                            break;
                        }
                        if sizes.get(&m.size()) == Some(&1) {
                            singly.push(id);
                            available = false;
                            break;
                        }
                        self.node_path(id)
                            .and_then(|p| regular_file(&p))
                            .and_then(|f| digest(f, token))
                    }
                    _ => Some(if options.case_insensitive {
                        node.name().to_lowercase()
                    } else {
                        node.name().to_owned()
                    }),
                };
                match value {
                    Some(v) => key.push(v),
                    None => {
                        available = false;
                        break;
                    }
                }
            }
            if available {
                groups.entry(key).or_default().push(id);
            }
        }
        let mut found = std::collections::HashSet::new();
        if matches!(kind, Kind::Unique | Kind::Distinct) {
            found.extend(singly);
        }
        for group in groups.into_values() {
            match kind {
                Kind::Distinct => {
                    found.insert(group[0]);
                }
                Kind::Unique if group.len() == 1 => {
                    found.insert(group[0]);
                }
                Kind::Unique => {}
                _ if group.len() > 1 => found.extend(group),
                _ => {}
            }
        }
        Ok(filter_nodes(nodes, token, |id| found.contains(&id)))
    }
}

fn regular_file(path: &Path) -> Option<File> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(path)
        .ok()?;
    file.metadata().ok()?.is_file().then_some(file)
}

fn digest(mut file: File, token: CancellationToken) -> Option<String> {
    use sha2::{Digest, Sha256};
    let mut hasher = Sha256::new();
    let mut buffer = [0u8; 65536];
    loop {
        token.is_cancelled()?;
        let n = file.read(&mut buffer).ok()?;
        if n == 0 {
            return Some(format!("{:x}", hasher.finalize()));
        }
        hasher.update(&buffer[..n]);
    }
}

fn scan_content(
    mut file: File,
    matcher: &bytes::Regex,
    wide: &[u8],
    kind: Kind,
    length: usize,
    token: CancellationToken,
) -> bool {
    // Carry enough bytes for UTF-8 case-fold expansions and a match crossing the block boundary.
    let overlap = wide.len().max(length.saturating_mul(4));
    let mut block = vec![0u8; 65536 + overlap];
    let mut carried = 0;
    while token.is_cancelled().is_some() {
        let Ok(n) = file.read(&mut block[carried..]) else {
            return false;
        };
        if n == 0 {
            break;
        }
        let end = carried + n;
        let data = &block[..end];
        if !matches!(kind, Kind::Utf16Content | Kind::Utf16BEContent) && matcher.is_match(data) {
            return true;
        }
        if kind != Kind::Utf8Content && memchr::memmem::find(data, wide).is_some() {
            return true;
        }
        carried = overlap.min(end);
        block.copy_within(end - carried..end, 0);
    }
    false
}
