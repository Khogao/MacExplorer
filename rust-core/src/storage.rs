use blake3::Hasher;
use jwalk::WalkDir;
use rayon::prelude::*;
use serde::Serialize;
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{BufReader, Read};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

#[inline]
fn is_cancelled(cancel: &Option<Arc<AtomicBool>>) -> bool {
    cancel.as_deref().is_some_and(|c| c.load(Ordering::Relaxed))
}

#[derive(Debug, Clone, Serialize)]
pub struct StorageItem {
    pub path: String,
    pub name: String,
    pub is_dir: bool,
    pub bytes: u64,
    pub item_count: usize,
}

#[derive(Debug, Clone, Serialize)]
pub struct DuplicateGroup {
    pub hash_hex: String,
    pub file_size: u64,
    pub wasted_bytes: u64,
    pub paths: Vec<String>,
}

/// Multi-threaded Storage Breakdown scanner (jwalk + rayon).
/// Lists immediate children of `root`, computing exact deep size of every subfolder in parallel.
pub fn scan_storage(root: &Path, cancel: Option<Arc<AtomicBool>>) -> Vec<StorageItem> {
    if is_cancelled(&cancel) {
        return Vec::new();
    }
    let entries: Vec<PathBuf> = match fs::read_dir(root) {
        Ok(rd) => rd
            .filter_map(|e| e.ok().map(|de| de.path()))
            .filter(|p| {
                p.file_name()
                    .and_then(|n| n.to_str())
                    .map(|s| !s.starts_with('.'))
                    .unwrap_or(false)
            })
            .collect(),
        Err(_) => return Vec::new(),
    };

    let mut items: Vec<StorageItem> = entries
        .par_iter()
        .filter_map(|path| {
            if is_cancelled(&cancel) {
                return None;
            }
            let meta = fs::symlink_metadata(path).ok()?;
            if meta.file_type().is_symlink() {
                return None;
            }
            let name = path.file_name()?.to_string_lossy().to_string();
            let path_str = path.to_string_lossy().to_string();

            if !meta.is_dir() {
                return Some(StorageItem {
                    path: path_str,
                    name,
                    is_dir: false,
                    bytes: meta.len(),
                    item_count: 1,
                });
            }

            let mut total_bytes: u64 = 0;
            let mut count: usize = 0;
            for entry in WalkDir::new(path).skip_hidden(false).follow_links(false).into_iter().flatten() {
                if is_cancelled(&cancel) {
                    return None;
                }
                if entry.file_type().is_file() {
                    if let Ok(m) = entry.metadata() {
                        total_bytes = total_bytes.saturating_add(m.len());
                        count += 1;
                    }
                }
            }

            Some(StorageItem {
                path: path_str,
                name,
                is_dir: true,
                bytes: total_bytes,
                item_count: count,
            })
        })
        .collect();

    if is_cancelled(&cancel) {
        return Vec::new();
    }
    items.sort_by(|a, b| b.bytes.cmp(&a.bytes).then_with(|| a.name.cmp(&b.name)));
    items
}

/// 3-stage BLAKE3 duplicate finder (Size -> 64KB Prefix Hash -> Full Streaming Hash).
/// Safely skips symlinks, hidden/system folders (`.git`, `node_modules`), and tiny files `< min_bytes`.
pub fn find_duplicates(
    root: &Path,
    min_bytes: u64,
    max_groups: usize,
    cancel: Option<Arc<AtomicBool>>,
) -> Vec<DuplicateGroup> {
    if is_cancelled(&cancel) {
        return Vec::new();
    }
    let min_size = min_bytes.max(1);
    let mut by_size: HashMap<u64, Vec<PathBuf>> = HashMap::new();

    for entry in WalkDir::new(root)
        .skip_hidden(true)
        .follow_links(false)
        .process_read_dir(|_depth, _path, _state, children| {
            children.retain(|res| {
                res.as_ref()
                    .map(|e| {
                        let name = e.file_name().to_string_lossy();
                        name != ".git" && name != "node_modules" && name != "target" && name != ".build"
                    })
                    .unwrap_or(false)
            });
        })
        .into_iter()
        .flatten()
    {
        if is_cancelled(&cancel) {
            return Vec::new();
        }
        if !entry.file_type().is_file() {
            continue;
        }
        if let Ok(meta) = entry.metadata() {
            let len = meta.len();
            if len >= min_size {
                by_size.entry(len).or_default().push(entry.path());
            }
        }
    }

    // Stage 1 filter: only sizes with >= 2 files
    let size_candidates: Vec<(u64, Vec<PathBuf>)> = by_size
        .into_iter()
        .filter(|(_, paths)| paths.len() >= 2)
        .collect();

    // Stage 2: parallel 64 KB prefix BLAKE3 hash
    let prefix_groups: Vec<(u64, Vec<PathBuf>)> = size_candidates
        .par_iter()
        .flat_map(|(size, paths)| {
            if is_cancelled(&cancel) {
                return Vec::new();
            }
            let mut map: HashMap<[u8; 32], Vec<PathBuf>> = HashMap::new();
            for p in paths {
                if is_cancelled(&cancel) {
                    return Vec::new();
                }
                if let Some(h) = hash_prefix_64k(p) {
                    map.entry(h).or_default().push(p.clone());
                }
            }
            map.into_values()
                .filter(|v| v.len() >= 2)
                .map(|v| (*size, v))
                .collect::<Vec<_>>()
        })
        .collect();

    // Stage 3: parallel full streaming BLAKE3 hash
    let mut groups: Vec<DuplicateGroup> = prefix_groups
        .par_iter()
        .flat_map(|(size, paths)| {
            if is_cancelled(&cancel) {
                return Vec::new();
            }
            let mut map: HashMap<String, Vec<String>> = HashMap::new();
            for p in paths {
                if is_cancelled(&cancel) {
                    return Vec::new();
                }
                if let Some(hex) = hash_full_blake3(p) {
                    map.entry(hex)
                        .or_default()
                        .push(p.to_string_lossy().to_string());
                }
            }
            map.into_iter()
                .filter(|(_, v)| v.len() >= 2)
                .map(|(hash_hex, mut v)| {
                    v.sort();
                    let wasted = size.saturating_mul((v.len() as u64).saturating_sub(1));
                    DuplicateGroup {
                        hash_hex,
                        file_size: *size,
                        wasted_bytes: wasted,
                        paths: v,
                    }
                })
                .collect::<Vec<_>>()
        })
        .collect();

    if is_cancelled(&cancel) {
        return Vec::new();
    }
    groups.sort_by_key(|g| std::cmp::Reverse(g.wasted_bytes));
    if max_groups > 0 && groups.len() > max_groups {
        groups.truncate(max_groups);
    }
    groups
}

fn hash_prefix_64k(path: &Path) -> Option<[u8; 32]> {
    let mut f = File::open(path).ok()?;
    let mut buf = [0u8; 65536];
    let n = f.read(&mut buf).ok()?;
    Some(*blake3::hash(&buf[..n]).as_bytes())
}

fn hash_full_blake3(path: &Path) -> Option<String> {
    let f = File::open(path).ok()?;
    let mut reader = BufReader::with_capacity(256 * 1024, f);
    let mut hasher = Hasher::new();
    let mut buf = [0u8; 131072];
    loop {
        let n = reader.read(&mut buf).ok()?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Some(hasher.finalize().to_hex().to_string())
}
