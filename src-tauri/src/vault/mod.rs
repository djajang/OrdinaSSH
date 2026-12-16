pub mod crypto;
pub mod db;

use std::fs::{self, File};
use std::io::Read;
use std::path::Path;

use crate::error::{AppError, AppResult};

pub use db::VaultManager;

/// Safely read a UTF-8 regular file with a strict upper bound on size to prevent
/// reading special files (`/dev/zero`, FIFOs, sockets) or causing memory exhaustion.
pub fn read_bounded_regular_file(path: &Path, max_bytes: u64) -> AppResult<String> {
    let meta = fs::metadata(path)
        .map_err(|e| AppError::Message(format!("Could not inspect file '{}': {e}", path.display())))?;
    if !meta.is_file() {
        return Err(AppError::Message(format!(
            "Refusing to read non-regular file '{}'",
            path.display()
        )));
    }
    if meta.len() > max_bytes {
        return Err(AppError::Message(format!(
            "File '{}' exceeds maximum allowed size ({max_bytes} bytes)",
            path.display()
        )));
    }
    let file = File::open(path)
        .map_err(|e| AppError::Message(format!("Could not open file '{}': {e}", path.display())))?;
    let mut buf = Vec::with_capacity(meta.len().min(max_bytes) as usize);
    let bytes_read = file
        .take(max_bytes.saturating_add(1))
        .read_to_end(&mut buf)
        .map_err(|e| AppError::Message(format!("Could not read file '{}': {e}", path.display())))?;
    if bytes_read as u64 > max_bytes {
        return Err(AppError::Message(format!(
            "File '{}' exceeded maximum allowed size while reading",
            path.display()
        )));
    }
    String::from_utf8(buf).map_err(|e| {
        AppError::Message(format!(
            "File '{}' is not valid UTF-8: {e}",
            path.display()
        ))
    })
}
