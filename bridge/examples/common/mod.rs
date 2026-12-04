use serde_json::Value;
use everything_native::{Buffer, cn_buffer_free};

/// Decodes a UTF-8 JSON reply buffer and always frees it, even on parse failure.
pub fn reply(buffer: Buffer) -> Value {
    let parsed =
        serde_json::from_slice(unsafe { std::slice::from_raw_parts(buffer.data, buffer.len) });
    unsafe { cn_buffer_free(buffer) };
    parsed.expect("decode bridge JSON reply")
}
