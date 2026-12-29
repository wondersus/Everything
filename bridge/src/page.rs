//! Both consumers read the same bounded, generation-checked snapshot. The app
//! borrows typed values for one synchronous visit; other clients keep the JSON ABI.
use super::{Buffer, Engine, State, buffer, buffer_bytes, guarded, guarded_with};
use serde::Serialize;
use serde_json::{Number, json};
use std::ffi::c_void;

const MAX_PAGE: usize = 256;

#[derive(Serialize)]
struct ResultRow {
    index: usize,
    id: usize,
    path: String,
    size: Option<Number>,
    allocated_size: Option<i64>,
    modified: Option<u32>,
    created: Option<u32>,
    metadata_loaded: bool,
    is_directory: bool,
}

#[derive(Serialize)]
#[serde(tag = "status", rename_all = "lowercase")]
enum ResultPage {
    Ok {
        generation: u64,
        rows: Vec<ResultRow>,
    },
    Stale,
}

fn read(
    engine: &Engine,
    generation: u64,
    start: usize,
    count: usize,
) -> Result<ResultPage, String> {
    let mut state = engine
        .0
        .lock()
        .map_err(|_| "Engine faulted; reopen index")?;
    if generation != state.generation {
        return Ok(ResultPage::Stale);
    }
    let end = start
        .saturating_add(count.min(MAX_PAGE))
        .min(state.results.len());
    let start = start.min(end);
    let State { cache, results, .. } = &mut *state;
    let ids = &results[start..end];
    let nodes = cache.expand_cached_file_nodes(ids);
    let rows: Vec<_> = nodes
        .into_iter()
        .zip(ids.iter().copied())
        .enumerate()
        .map(|(offset, (node, id))| {
            let metadata = node.metadata.as_ref();
            let catalog = cache.catalog_entry(id);
            let (size, allocated_size, is_directory) = match catalog {
                Some(row) => (row.size.map(Number::from), None, row.directory),
                None => (
                    metadata.as_ref().map(|m| Number::from(m.size())),
                    metadata.as_ref().map(|m| m.allocated_size()),
                    node.metadata.file_type_hint() as u8 == 1,
                ),
            };
            ResultRow {
                index: start + offset,
                id: id.get(),
                path: match catalog {
                    Some(entry) => entry.filename.clone(),
                    None => node
                        .path
                        .into_os_string()
                        .into_string()
                        .unwrap_or_else(|path| path.to_string_lossy().into_owned()),
                },
                size,
                allocated_size,
                modified: metadata.as_ref().and_then(|m| m.mtime()).map(|v| v.get()),
                created: metadata.as_ref().and_then(|m| m.ctime()).map(|v| v.get()),
                metadata_loaded: catalog.is_some() || !node.metadata.is_none(),
                is_directory,
            }
        })
        .collect();
    Ok(ResultPage::Ok { generation, rows })
}

/// # Safety
/// Engine must be live. Stale generations return status `stale`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_rows(
    engine: *mut Engine,
    generation: u64,
    start: usize,
    count: usize,
) -> Buffer {
    guarded_with(
        || {
            read(
                unsafe { engine.as_ref() }.ok_or("No index loaded")?,
                generation,
                start,
                count,
            )
        },
        |page| match serde_json::to_vec(&page) {
            Ok(bytes) => buffer_bytes(bytes),
            Err(error) => buffer(json!({"status":"error", "error":error.to_string()})),
        },
    )
}

#[repr(C)]
pub struct RowView {
    pub path: *const u8,
    pub path_len: usize,
    pub index: usize,
    pub size: i64,
    pub allocated_size: i64,
    pub id: u32,
    pub modified: u32,
    pub created: u32,
    pub has_size: bool,
    pub has_allocated_size: bool,
    pub is_directory: bool,
    pub metadata_loaded: bool,
}

impl ResultRow {
    fn view(&self) -> RowView {
        // An EFU can express a size beyond Int64. Do not invalidate the rest of
        // the page or turn an unrepresentable size into a negative byte count.
        let size = self.size.as_ref().and_then(Number::as_i64);
        RowView {
            path: self.path.as_ptr(),
            path_len: self.path.len(),
            index: self.index,
            size: size.unwrap_or_default(),
            allocated_size: self.allocated_size.unwrap_or_default(),
            id: self.id as u32,
            modified: self.modified.unwrap_or_default(),
            created: self.created.unwrap_or_default(),
            has_size: size.is_some(),
            has_allocated_size: self.allocated_size.is_some(),
            is_directory: self.is_directory,
            metadata_loaded: self.metadata_loaded,
        }
    }
}

/// # Safety
/// The engine and visitor context must be live for this call. The visitor
/// must not retain borrowed pointers, unwind or reenter the engine.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_visit_rows(
    engine: *mut Engine,
    generation: u64,
    start: usize,
    count: usize,
    context: *mut c_void,
    visit: Option<unsafe extern "C" fn(*mut c_void, *const RowView)>,
) -> Buffer {
    guarded(|| {
        let engine = unsafe { engine.as_ref() }.ok_or("No index loaded")?;
        let visit = visit.ok_or("Missing row visitor")?;
        let ResultPage::Ok { rows, .. } = read(engine, generation, start, count)? else {
            return Ok(json!({"status":"stale"}));
        };
        // read() drops the index lock before we enter Swift.
        for row in &rows {
            unsafe { visit(context, &row.view()) };
        }
        Ok(json!({"status":"ok","generation":generation,"total":rows.len()}))
    })
}
