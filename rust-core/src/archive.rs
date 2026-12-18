use flate2::read::GzDecoder;
use serde::Serialize;
use std::fs::{self, File};
use std::io;
use std::path::{Component, Path, PathBuf};

#[derive(Debug, Clone, Serialize)]
pub struct ArchiveExtractResult {
    pub ok: bool,
    pub extracted_count: usize,
    pub skipped_junk: usize,
    pub dest_dir: String,
    pub error: Option<String>,
}

/// Strictly validates an archive entry path to prevent Zip-Slip path traversal.
pub fn is_safe_archive_entry(raw: &str) -> bool {
    if raw.is_empty() || raw.starts_with('/') || raw.starts_with('\\') {
        return false;
    }
    if raw.bytes().any(|b| b == 0 || b < 0x20) {
        return false;
    }
    if raw.contains(':') && raw.as_bytes().get(1) == Some(&b':') {
        return false; // Windows drive letter prefix
    }
    let normalized = raw.replace('\\', "/");
    let p = Path::new(&normalized);
    for comp in p.components() {
        match comp {
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => return false,
            Component::Normal(_) | Component::CurDir => {}
        }
    }
    true
}

/// Skips macOS/Windows metadata junk (`__MACOSX/`, `.DS_Store`, `Thumbs.db`) for clean extraction.
pub fn is_junk_entry(raw: &str) -> bool {
    let norm = raw.replace('\\', "/");
    if norm == "__MACOSX" || norm.starts_with("__MACOSX/") || norm.contains("/__MACOSX/") {
        return true;
    }
    let base = norm.trim_end_matches('/').rsplit('/').next().unwrap_or("");
    base == ".DS_Store" || base == "Thumbs.db" || base.starts_with("._")
}

/// Clean, Zip-Slip-safe archive extraction for `.zip`, `.tar`, `.tar.gz`, and `.tgz`.
pub fn extract_clean(archive_path: &Path, dest_dir: &Path) -> ArchiveExtractResult {
    let lower = archive_path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("")
        .to_lowercase();

    let res = if lower.ends_with(".zip") {
        extract_zip(archive_path, dest_dir)
    } else if lower.ends_with(".tar.gz") || lower.ends_with(".tgz") {
        extract_tar_gz(archive_path, dest_dir)
    } else if lower.ends_with(".tar") {
        extract_tar_plain(archive_path, dest_dir)
    } else {
        Err(format!("Unsupported archive format for Rust extractor: {}", lower))
    };

    match res {
        Ok((extracted_count, skipped_junk)) => ArchiveExtractResult {
            ok: true,
            extracted_count,
            skipped_junk,
            dest_dir: dest_dir.to_string_lossy().to_string(),
            error: None,
        },
        Err(err) => ArchiveExtractResult {
            ok: false,
            extracted_count: 0,
            skipped_junk: 0,
            dest_dir: dest_dir.to_string_lossy().to_string(),
            error: Some(err),
        },
    }
}

fn extract_zip(archive_path: &Path, dest_dir: &Path) -> Result<(usize, usize), String> {
    let file = File::open(archive_path).map_err(|e| e.to_string())?;
    let mut zip = zip::ZipArchive::new(file).map_err(|e| e.to_string())?;

    // Full pass Zip-Slip validation BEFORE writing a single byte
    for i in 0..zip.len() {
        let entry = zip.by_index(i).map_err(|e| e.to_string())?;
        let name = entry.name();
        if !is_safe_archive_entry(name) {
            return Err(format!("Blocked unsafe archive path (Zip-Slip): {}", name));
        }
    }

    fs::create_dir_all(dest_dir).map_err(|e| e.to_string())?;
    let mut extracted = 0usize;
    let mut skipped_junk = 0usize;

    for i in 0..zip.len() {
        let mut entry = zip.by_index(i).map_err(|e| e.to_string())?;
        let name = entry.name().to_string();
        if is_junk_entry(&name) {
            skipped_junk += 1;
            continue;
        }
        let out_path: PathBuf = dest_dir.join(name.replace('\\', "/"));
        if entry.is_dir() {
            fs::create_dir_all(&out_path).map_err(|e| e.to_string())?;
        } else {
            if let Some(parent) = out_path.parent() {
                fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            let mut out_file = File::create(&out_path).map_err(|e| e.to_string())?;
            io::copy(&mut entry, &mut out_file).map_err(|e| e.to_string())?;
            extracted += 1;
        }
    }

    Ok((extracted, skipped_junk))
}

fn extract_tar_gz(archive_path: &Path, dest_dir: &Path) -> Result<(usize, usize), String> {
    let f = File::open(archive_path).map_err(|e| e.to_string())?;
    let dec = GzDecoder::new(f);
    extract_tar_reader(dec, dest_dir)
}

fn extract_tar_plain(archive_path: &Path, dest_dir: &Path) -> Result<(usize, usize), String> {
    let f = File::open(archive_path).map_err(|e| e.to_string())?;
    extract_tar_reader(f, dest_dir)
}

fn extract_tar_reader<R: io::Read>(reader: R, dest_dir: &Path) -> Result<(usize, usize), String> {
    let mut archive = tar::Archive::new(reader);
    fs::create_dir_all(dest_dir).map_err(|e| e.to_string())?;
    let mut extracted = 0usize;
    let mut skipped_junk = 0usize;

    for entry_res in archive.entries().map_err(|e| e.to_string())? {
        let mut entry = entry_res.map_err(|e| e.to_string())?;
        let rel = entry
            .path()
            .map_err(|e| e.to_string())?
            .to_string_lossy()
            .to_string();
        if !is_safe_archive_entry(&rel) {
            return Err(format!("Blocked unsafe tar path (Zip-Slip): {}", rel));
        }
        if is_junk_entry(&rel) {
            skipped_junk += 1;
            continue;
        }
        let out_path = dest_dir.join(rel.replace('\\', "/"));
        if entry.header().entry_type().is_dir() {
            fs::create_dir_all(&out_path).map_err(|e| e.to_string())?;
        } else if entry.header().entry_type().is_file() {
            if let Some(parent) = out_path.parent() {
                fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            let mut out_file = File::create(&out_path).map_err(|e| e.to_string())?;
            io::copy(&mut entry, &mut out_file).map_err(|e| e.to_string())?;
            extracted += 1;
        }
    }

    Ok((extracted, skipped_junk))
}
