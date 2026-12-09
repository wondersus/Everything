use crate::{SearchCache, SlabIndex, SlabNodeMetadataCompact};
use anyhow::{Context, Result, bail};
use fswalk::{NodeFileType, NodeMetadata};
use std::{
    collections::HashMap,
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
        self.catalog.as_ref()?.get(&id)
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
        let mut paths = hashbrown::HashMap::with_hasher(std::hash::RandomState::new());
        paths.insert(PathBuf::from("/"), root);
        let mut entries = HashMap::new();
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
            let mut prefix = PathBuf::from("/");
            let mut id = root;
            for component in resolved.components() {
                match component {
                    std::path::Component::Normal(part) => {
                        prefix.push(part);
                        id = *paths.entry_ref(prefix.as_path()).or_insert_with(|| {
                            let child = cache.push_node(
                                Some(id),
                                part.to_string_lossy().into_owned(),
                                SlabNodeMetadataCompact::unaccessible_dir(),
                            );
                            cache.file_nodes[id].children.push(child);
                            child
                        });
                    }
                    std::path::Component::ParentDir => {
                        prefix.pop();
                        id = *paths.get(&prefix).unwrap_or(&root);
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
        crate::changes::sort_children(&mut cache.file_nodes);
        cache.name_index.refresh_splits();
        cache.catalog = Some(entries);
        Ok(cache)
    }

    pub fn output_rows(&mut self, ids: &[SlabIndex]) -> Vec<CatalogEntry> {
        if let Some(entries) = &self.catalog {
            return ids
                .iter()
                .filter_map(|id| entries.get(id).cloned())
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
                    let Some(row) = entries.get(&id) else { continue };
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
