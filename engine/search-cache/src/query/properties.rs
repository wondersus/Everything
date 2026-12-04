use super::*;
use std::ffi::{CStr, CString, c_char};
use std::os::unix::fs::MetadataExt;
unsafe extern "C" {
    fn wx_copy_property(path: *const c_char, key: *const c_char) -> *mut c_char;
}

fn property(path: &Path, key: &CStr) -> Option<String> {
    let path = CString::new(path.as_os_str().as_encoded_bytes()).ok()?;
    let raw = unsafe { wx_copy_property(path.as_ptr(), key.as_ptr()) };
    if raw.is_null() {
        return None;
    }
    let result = unsafe { CStr::from_ptr(raw).to_string_lossy().into_owned() };
    unsafe {
        libc::free(raw.cast());
    }
    Some(result)
}

impl SearchCache {
    pub(super) fn evaluate_property(
        &self,
        property_name: &str,
        arg: Option<&FilterArgument>,
        base: Option<Vec<SlabIndex>>,
        options: SearchOptions,
        token: CancellationToken,
    ) -> Result<Option<Vec<SlabIndex>>> {
        use regex::RegexBuilder;
        if self.is_catalog() {
            bail!("此属性需要访问本机文件");
        }
        let raw = arg.map(|a| a.raw.as_str()).unwrap_or("");
        let Some(nodes) = self.nodes_from_base(base, token) else {
            return Ok(None);
        };
        if property_name == "accessed" {
            let test = DatePredicate::parse(
                arg.ok_or_else(|| anyhow!("da: requires a date"))?,
                &DateContext::capture(),
            )?;
            return Ok(filter_nodes(nodes, token, |id| {
                self.node_path(id)
                    .and_then(|p| p.symlink_metadata().ok())
                    .is_some_and(|m| test.matches(m.atime()))
            }));
        }
        if property_name == "inode" {
            let key: u64 = raw.parse()?;
            return Ok(filter_nodes(nodes, token, |id| {
                self.node_path(id)
                    .and_then(|p| p.symlink_metadata().ok())
                    .is_some_and(|m| m.ino() == key)
            }));
        }
        if property_name == "dimensions" {
            let (w, h) = raw
                .split_once(['x', 'X', '×'])
                .ok_or_else(|| anyhow!("dimensions: expects WIDTHxHEIGHT"))?;
            let (w, h) = (w.parse::<u64>()?, h.parse::<u64>()?);
            return Ok(filter_nodes(nodes, token, |id| {
                self.node_path(id).is_some_and(|path| {
                    property(&path, c"kMDItemPixelWidth").and_then(|n| n.parse::<u64>().ok())
                        == Some(w)
                        && property(&path, c"kMDItemPixelHeight")
                            .and_then(|n| n.parse::<u64>().ok())
                            == Some(h)
                })
            }));
        }
        let key = CString::new(property_name)?;
        let numeric = matches!(
            property_name,
            "kMDItemPixelWidth"
                | "kMDItemPixelHeight"
                | "kMDItemBitsPerSample"
                | "kMDItemAudioTrackNumber"
                | "kMDItemOrientation"
                | "kMDItemNumberOfPages"
                | "kMDItemPixelCount"
        );
        let number = if numeric && !raw.is_empty() {
            Some(SizePredicate::parse(arg.unwrap())?)
        } else {
            None
        };
        let pattern = regex::escape(raw).replace(r"\*", ".*").replace(r"\?", ".");
        let matcher = RegexBuilder::new(&pattern)
            .case_insensitive(options.case_insensitive)
            .build()?;
        Ok(filter_nodes(nodes, token, |id| {
            token.is_cancelled().is_some()
                && self
                    .node_path(id)
                    .and_then(|p| property(&p, &key))
                    .is_some_and(|value| {
                        if let Some(n) = &number {
                            value.parse().is_ok_and(|v| n.matches(v))
                        } else {
                            matcher.is_match(&value)
                        }
                    })
        }))
    }
}
