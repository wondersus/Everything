use super::*;

/// Writes a stable result generation. The complete temporary file replaces the requested output.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_export_results(
    engine: *mut Engine,
    generation: u64,
    path: *const c_char,
    format: *const c_char,
) -> Buffer {
    guarded(|| {
        let engine = unsafe { engine.as_ref() }.ok_or("No index loaded")?;
        let path = std::path::PathBuf::from(unsafe { text(path)? });
        let format = unsafe { text(format)? };
        let mut state = engine.0.lock().map_err(|_| "Engine unavailable")?;
        if generation != state.generation {
            return Err("结果已更新，请重新导出".into());
        }
        if state.loaded_from.as_ref() == Some(&path) || state.checkpoint.as_ref() == Some(&path) {
            return Err("请选择与索引不同的文件".into());
        }
        let parent = path.parent().ok_or("Invalid output path")?;
        let mut temporary = tempfile::NamedTempFile::new_in(parent).map_err(|e| e.to_string())?;
        let state = &mut *state;
        state
            .cache
            .write_results(&state.results, &format, &mut temporary)
            .map_err(|e| e.to_string())?;
        temporary.persist(path).map_err(|e| e.to_string())?;
        Ok(json!({"status":"ok","total":state.results.len()}))
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cn_set_omissions(engine: *mut Engine, paths: *const c_char) -> Buffer {
    guarded(|| {
        let engine = unsafe { engine.as_ref() }.ok_or("No index loaded")?;
        let paths = unsafe { text(paths)? };
        let omitted = serde_json::from_str(&paths).map_err(|e| e.to_string())?;
        let mut state = engine.0.lock().map_err(|_| "Index unavailable")?;
        if state.omissions != omitted {
            state.omissions = omitted;
            state.last_literal = None;
        }
        Ok(json!({"status":"ok"}))
    })
}
