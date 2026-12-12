use crate::{OptionSlabIndex, SearchCache, SlabIndex, SlabNodeMetadataCompact};
use anyhow::{Context, Result, bail};
use fswalk::{NodeFileType, NodeMetadata};
use std::{
    hash::{BuildHasher, RandomState},
    io::Write,
    num::NonZeroU64,
    path::{Path, PathBuf},
    sync::atomic::AtomicBool,
};

/// Original path spelling and optional Windows metadata survive an EFU round trip.
#[derive(Clone, Debug, serde::Serialize)]
pub struct CatalogEntry {
    pub filename: String,
    pub size: Option<u64>,
    pub modified: Option<u64>,
    pub created: Option<u64>,
    pub attributes: Option<u32>,
    pub directory: bool,
}

// Slab IDs include synthetic ancestors. Keep a four-byte offset per ID and
// allocate the much larger original EFU rows only for real entries, in pages.
const CATALOG_PAGE: usize = 512;

#[derive(Default)]
pub(crate) struct Catalog {
    offsets: Vec<OptionSlabIndex>,
    pages: Vec<Vec<CatalogEntry>>,
    len: usize,
}

impl Catalog {
    pub(crate) fn len(&self) -> usize {
        self.len
    }

    fn offset(&self, id: SlabIndex) -> Option<usize> {
        self.offsets.get(id.get())?.to_option().map(|i| i.get())
    }

    pub(crate) fn contains(&self, id: SlabIndex) -> bool {
        self.offset(id).is_some()
    }

    fn get(&self, id: SlabIndex) -> Option<&CatalogEntry> {
        let i = self.offset(id)?;
        Some(&self.pages[i / CATALOG_PAGE][i % CATALOG_PAGE])
    }

    fn insert(&mut self, id: SlabIndex, row: CatalogEntry) {
        if let Some(i) = self.offset(id) {
            self.pages[i / CATALOG_PAGE][i % CATALOG_PAGE] = row;
            return;
        }
        if id.get() >= self.offsets.len() {
            self.offsets.resize(id.get() + 1, OptionSlabIndex::none());
        }
        if self.len.is_multiple_of(CATALOG_PAGE) {
            // Grow a small first page on demand for short lists.
            let capacity = if self.len == 0 { 0 } else { CATALOG_PAGE };
            self.pages.push(Vec::with_capacity(capacity));
        }
        self.offsets[id.get()] = OptionSlabIndex::some(SlabIndex::new(self.len));
        self.pages[self.len / CATALOG_PAGE].push(row);
        self.len += 1;
    }
}

const WINDOWS_EPOCH: u64 = 116444736000000000;
pub fn filetime(seconds: u32) -> u64 {
    WINDOWS_EPOCH + u64::from(seconds) * 10_000_000
}
fn seconds(ft: Option<u64>) -> Option<NonZeroU64> {
    NonZeroU64::new(ft?.checked_sub(WINDOWS_EPOCH)? / 10_000_000)
}
fn date(field: &str) -> Result<Option<u64>> {
    if field.is_empty() {
        return Ok(None);
    }
    if let Ok(value) = field.parse() {
        return Ok(Some(value));
    }
    let timestamp = field
        .parse::<jiff::Timestamp>()
        .or_else(|_| {
            field
                .parse::<jiff::civil::DateTime>()
                .and_then(|v| v.to_zoned(jiff::tz::TimeZone::system()))
                .map(|v| v.timestamp())
        })
        .with_context(|| format!("Invalid EFU date {field}"))?;
    let ticks = timestamp.as_nanosecond() / 100 + i128::from(WINDOWS_EPOCH);
    Ok(Some(ticks.try_into()?))
}
fn virtual_path(name: &str, parent: &Path) -> PathBuf {
    if name.starts_with('/') {
        return name.into();
    }
    let uniform = name.replace('\\', "/");
    if uniform.as_bytes().get(1) == Some(&b':') || uniform.starts_with("//") || name.contains("://")
    {
        return Path::new("/").join(uniform.trim_start_matches('/'));
    }
    parent.join(uniform)
}

impl SearchCache {
    pub fn is_catalog(&self) -> bool {
        self.catalog.is_some()
    }
    pub fn catalog_entry(&self, id: SlabIndex) -> Option<&CatalogEntry> {
        self.catalog.as_ref()?.get(id)
    }

    pub fn open_catalog(path: &Path, stop: &'static AtomicBool) -> Result<Self> {
        let mut input = csv::ReaderBuilder::new().flexible(true).from_path(path)?;
        let header = input.headers()?.clone();
        let column = |name: &str| {
            header.iter().position(|h| {
                h.trim_start_matches('\u{feff}')
                    .trim()
                    .eq_ignore_ascii_case(name)
            })
        };
        let filename = column("Filename").context("EFU requires a Filename column")?;
        let (size, modified, created, attrs) = (
            column("Size"),
            column("Date Modified"),
            column("Date Created"),
            column("Attributes"),
        );
        let parent = std::path::absolute(path)?
            .parent()
            .unwrap_or(Path::new("/"))
            .to_path_buf();
        let mut cache = Self::noop("/".into(), vec![], vec![], stop);
        let root = cache.push_node(None, "/", SlabNodeMetadataCompact::unaccessible_dir());
        // A parent ID and one component identify the whole path. Store only
        // IDs while importing, reusing the names already held by the index.
        let hash = RandomState::new();
        let mut children = hashbrown::HashTable::<SlabIndex>::new();
        // Only an EFU's own parent directory can have non-UTF-8 components.
        let mut raw = std::collections::HashMap::<SlabIndex, std::ffi::OsString>::new();
        let mut entries = Catalog::default();
        let mut record = csv::StringRecord::new();
        while input.read_record(&mut record)? {
            let field = |i: Option<usize>| i.and_then(|i| record.get(i)).unwrap_or("");
            let name = field(Some(filename));
            if name.is_empty() {
                continue;
            }
            let integer = |s: &str| -> Result<Option<u64>> {
                if s.is_empty() {
                    Ok(None)
                } else {
                    Ok(Some(
                        s.parse()
                            .with_context(|| format!("Invalid EFU number {s}"))?,
                    ))
                }
            };
            let attributes = integer(field(attrs))?.map(u32::try_from).transpose()?;
            let directory = attributes.is_some_and(|a| a & 16 != 0)
                || name.ends_with('/')
                || name.ends_with('\\');
            let entry = CatalogEntry {
                filename: name.to_owned(),
                size: integer(field(size))?,
                modified: date(field(modified))?,
                created: date(field(created))?,
                attributes,
                directory,
            };
            let resolved = virtual_path(name, &parent);
            let mut id = root;
            for component in resolved.components() {
                match component {
                    std::path::Component::Normal(part) => {
                        let key = hash.hash_one((id, part.as_encoded_bytes()));
                        let found = children.find(key, |&child| {
                            let node = &cache.file_nodes[child];
                            node.parent() == Some(id) && raw.get(&child)
                                .map_or_else(|| node.name().as_bytes(), |s| s.as_encoded_bytes())
                                == part.as_encoded_bytes()
                        });
                        id = if let Some(&child) = found {
                            child
                        } else {
                            let child = cache.push_node(
                                Some(id),
                                part.to_string_lossy(),
                                SlabNodeMetadataCompact::unaccessible_dir(),
                            );
                            cache.file_nodes[id].children.push(child);
                            if part.to_str().is_none() {
                                raw.insert(child, part.to_owned());
                            }
                            children.insert_unique(key, child, |&child| {
                                let node = &cache.file_nodes[child];
                                let bytes = raw.get(&child)
                                    .map_or_else(|| node.name().as_bytes(), |s| s.as_encoded_bytes());
                                hash.hash_one((node.parent().unwrap(), bytes))
                            });
                            child
                        };
                    }
                    std::path::Component::ParentDir => {
                        id = cache.file_nodes[id].parent().unwrap_or(root);
                    }
                    _ => {}
                }
            }
            cache.file_nodes[id].metadata = SlabNodeMetadataCompact::some(NodeMetadata {
                r#type: if directory {
                    NodeFileType::Dir
                } else {
                    NodeFileType::File
                },
                size: entry.size.unwrap_or_default(),
                allocated_size: entry.size.unwrap_or_default(),
                ctime: seconds(entry.created),
                mtime: seconds(entry.modified),
            });
            entries.insert(id, entry);
        }
        drop(children);
        crate::changes::sort_children(&mut cache.file_nodes);
        cache.catalog = Some(entries);
        Ok(cache)
    }

    pub fn output_rows(&mut self, ids: &[SlabIndex]) -> Vec<CatalogEntry> {
        if let Some(entries) = &self.catalog {
            return ids
                .iter()
                .filter_map(|&id| entries.get(id).cloned())
                .collect();
        }
        self.expand_file_nodes(ids)
            .into_iter()
            .map(|node| {
                let meta = node.metadata.as_ref();
                let directory = node.metadata.file_type_hint() == NodeFileType::Dir;
                let hidden = node
                    .path
                    .file_name()
                    .is_some_and(|n| n.as_encoded_bytes().starts_with(b"."));
                let attrs = (if directory { 16 } else { 32 }) | (if hidden { 2 } else { 0 });
                CatalogEntry {
                    filename: node.path.to_string_lossy().into_owned(),
                    directory,
                    attributes: Some(attrs),
                    size: meta.as_ref().and_then(|m| u64::try_from(m.size()).ok()),
                    created: meta
                        .as_ref()
                        .and_then(|m| m.ctime())
                        .map(|s| filetime(s.get())),
                    modified: meta
                        .as_ref()
                        .and_then(|m| m.mtime())
                        .map(|s| filetime(s.get())),
                }
            })
            .collect()
    }

    pub fn write_results(
        &mut self,
        ids: &[SlabIndex],
        format: &str,
        out: impl Write,
    ) -> Result<()> {
        let mut out = std::io::BufWriter::new(out);
        if matches!(format, "efu" | "csv") {
            let mut csv = csv::WriterBuilder::new()
                .terminator(csv::Terminator::CRLF)
                .from_writer(&mut out);
            csv.write_record([
                "Filename",
                "Size",
                "Date Modified",
                "Date Created",
                "Attributes",
            ])?;
            for batch in ids.chunks(512) {
                for row in self.output_rows(batch) {
                    csv.serialize((
                        &row.filename,
                        row.size,
                        row.modified,
                        row.created,
                        row.attributes,
                    ))?;
                }
            }
            csv.flush()?;
        } else if matches!(format, "txt" | "nul" | "m3u") {
            if format == "m3u" {
                writeln!(out, "#EXTM3U")?;
            }
            let separator = if format == "nul" { b"\0" } else { b"\n" };
            for &id in ids {
                if let Some(entries) = &self.catalog {
                    // Synthetic ancestors have no original EFU row.
                    let Some(row) = entries.get(id) else { continue };
                    out.write_all(row.filename.as_bytes())?;
                } else {
                    let path = self.node_path(id).unwrap_or_default();
                    out.write_all(path.to_string_lossy().as_bytes())?;
                }
                out.write_all(separator)?;
            }
        } else if matches!(format, "json" | "jsonl") {
            if format == "json" {
                write!(out, "[")?;
            }
            let mut first = true;
            for batch in ids.chunks(512) {
                for row in self.output_rows(batch) {
                    if format == "json" && !first {
                        write!(out, ",")?;
                    }
                    serde_json::to_writer(&mut out, &row)?;
                    if format == "jsonl" {
                        writeln!(out)?;
                    }
                    first = false;
                }
            }
            if format == "json" {
                writeln!(out, "]")?;
            }
        } else {
            bail!("Unknown export format {format}");
        }
        out.flush()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use search_cancel::CancellationToken;
    use std::fmt::Write as _;

    #[test]
    fn path_literals_follow_virtual_and_nested_parents_in_result_order() {
        static STOP: AtomicBool = AtomicBool::new(false);
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("paths.efu");
        std::fs::write(&path, concat!(
            "Filename,Attributes\n",
            "C:\\Coding\\Coding\\a.txt,32\n",
            "C:\\Coding\\b.txt,32\n",
            "C:\\Coding\\Coding,16\n",
            "C:\\Other\\Coding.txt,32\n",
            "C:\\Other\\..\\报告\\a.txt,32\n",
            "C:\\报告\\a.txt,32\n",
            "C:\\Other\\Kelvin,32\n",
        )).unwrap();
        let mut cache = SearchCache::open_catalog(&path, &STOP).unwrap();
        let token = CancellationToken::noop();
        let all = cache.search_empty(token).unwrap();
        assert_eq!(all.len(), 6);
        for text in ["coding", "Coding", "报告", "a.txt", "kelvin", "missing"] {
            for case_insensitive in [false, true] {
                let regex = regex::RegexBuilder::new(&regex::escape(text))
                    .case_insensitive(case_insensitive).build().unwrap();
                let expected = all.iter().copied().filter(|&id| {
                    regex.is_match(&cache.node_path(id).unwrap().to_string_lossy())
                }).collect::<Vec<_>>();
                let found = cache.search_with_options(
                    &format!("path:{text}"), crate::SearchOptions { case_insensitive }, token,
                ).unwrap().nodes.unwrap();
                assert_eq!(found, expected, "{text}");
            }
        }
    }

    #[test]
    fn catalog_pages_keep_last_row_and_skip_virtual_ancestors() {
        static STOP: AtomicBool = AtomicBool::new(false);
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("pages.efu");
        let mut csv = String::from("Filename,Size,Attributes\n");
        let mut expected = Vec::new();
        for i in 0..=CATALOG_PAGE {
            let name = format!("C:\\虚拟\\目录\\item-{i}");
            writeln!(csv, "{name},{i},32").unwrap();
            expected.push((name, Some(i as u64), false));
        }
        csv.push_str("C:\\虚拟\\目录,,16\nC:\\虚拟\\目录\\item-0,9999,32\n");
        expected[0].1 = Some(9999);
        expected.push((String::from("C:\\虚拟\\目录"), None, true));
        std::fs::write(&path, csv).unwrap();
        let mut cache = SearchCache::open_catalog(&path, &STOP).unwrap();
        let ids = cache.search_empty(CancellationToken::noop()).unwrap();
        assert_eq!(cache.get_total_files(), expected.len());
        assert_eq!(ids.len(), cache.get_total_files());
        let mut actual: Vec<_> = cache
            .output_rows(&ids)
            .into_iter()
            .map(|row| (row.filename, row.size, row.directory))
            .collect();
        expected.sort_unstable();
        actual.sort_unstable();
        assert_eq!(actual, expected);
    }
}
