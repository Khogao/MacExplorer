use ignore::WalkBuilder;
use jwalk::WalkDir;
use serde::Serialize;
use std::collections::HashSet;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use unicode_normalization::UnicodeNormalization;

#[derive(Debug, Clone, Serialize)]
pub struct DirSearchHit {
    pub path: String,
    pub name: String,
    pub is_dir: bool,
    pub file_size: u64,
}

#[derive(Debug, Clone, Serialize)]
pub struct ContentSearchHit {
    pub path: String,
    pub file_name: String,
    pub line_number: usize,
    pub snippet: String,
}

const MAX_FILE_BYTES: u64 = 4 * 1024 * 1024; // 4 MB cap for text search

fn is_secret_or_binary_name(name_lower: &str) -> bool {
    if name_lower == ".env"
        || name_lower.starts_with(".env.")
        || name_lower.ends_with(".pem")
        || name_lower.ends_with(".key")
        || name_lower.ends_with(".p12")
        || name_lower == "id_rsa"
        || name_lower == "id_ed25519"
    {
        return true;
    }
    let skip_exts = [
        ".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".ico", ".icns",
        ".mp4", ".mov", ".mkv", ".avi", ".mp3", ".m4a", ".flac", ".wav",
        ".zip", ".tar", ".gz", ".xz", ".7z", ".rar", ".dmg", ".iso", ".pkg",
        ".o", ".a", ".dylib", ".so", ".dll", ".exe", ".wasm", ".pdf",
        ".docx", ".xlsx", ".pptx", ".sqlite", ".db",
    ];
    skip_exts.iter().any(|ext| name_lower.ends_with(ext))
}

/// Parallel ripgrep-style in-file content search (uses `ignore::WalkBuilder` multi-threading).
pub fn fast_content_search(
    root: &Path,
    query: &str,
    max_hits: usize,
    cancel: Option<Arc<AtomicBool>>,
) -> Vec<ContentSearchHit> {
    if cancel.as_deref().is_some_and(|c| c.load(Ordering::Relaxed)) {
        return Vec::new();
    }
    let q_lower = query.trim().to_lowercase();
    if q_lower.is_empty() {
        return Vec::new();
    }
    let cap = max_hits.clamp(1, 500);
    let hits: Arc<Mutex<Vec<ContentSearchHit>>> = Arc::new(Mutex::new(Vec::with_capacity(cap.min(64))));

    let walker = WalkBuilder::new(root)
        .hidden(true)
        .git_ignore(true)
        .git_global(false)
        .git_exclude(false)
        .max_filesize(Some(MAX_FILE_BYTES))
        .threads(num_threads())
        .build_parallel();

    walker.run(|| {
        let q = q_lower.clone();
        let hits = Arc::clone(&hits);
        let cancel = cancel.clone();
        Box::new(move |entry_res| {
            if cancel.as_deref().is_some_and(|c| c.load(Ordering::Relaxed)) {
                return ignore::WalkState::Quit;
            }
            if let Ok(guard) = hits.lock() {
                if guard.len() >= cap {
                    return ignore::WalkState::Quit;
                }
            }
            let entry = match entry_res {
                Ok(e) => e,
                Err(_) => return ignore::WalkState::Continue,
            };
            if !entry.file_type().map(|ft| ft.is_file()).unwrap_or(false) {
                return ignore::WalkState::Continue;
            }
            let path = entry.path();
            let file_name = match path.file_name().and_then(|n| n.to_str()) {
                Some(n) => n.to_string(),
                None => return ignore::WalkState::Continue,
            };
            if is_secret_or_binary_name(&file_name.to_lowercase()) {
                return ignore::WalkState::Continue;
            }

            let f = match File::open(path) {
                Ok(f) => f,
                Err(_) => return ignore::WalkState::Continue,
            };
            let mut reader = BufReader::with_capacity(32 * 1024, f);
            let mut line_buf = String::new();
            let mut line_num = 0usize;
            let mut file_hits = 0usize;

            while line_num < 50_000 && file_hits < 3 {
                line_buf.clear();
                match reader.read_line(&mut line_buf) {
                    Ok(0) => break,
                    Ok(_) => {
                        line_num += 1;
                        if line_buf.as_bytes().contains(&0) {
                            break; // binary file guard
                        }
                        if line_buf.to_lowercase().contains(&q) {
                            let trimmed = line_buf.trim();
                            let snippet: String = trimmed.chars().take(180).collect();
                            if let Ok(mut guard) = hits.lock() {
                                if guard.len() >= cap {
                                    return ignore::WalkState::Quit;
                                }
                                guard.push(ContentSearchHit {
                                    path: path.to_string_lossy().to_string(),
                                    file_name: file_name.clone(),
                                    line_number: line_num,
                                    snippet,
                                });
                            }
                            file_hits += 1;
                        }
                    }
                    Err(_) => break, // non-UTF8 binary file
                }
            }
            ignore::WalkState::Continue
        })
    });

    match Arc::try_unwrap(hits) {
        Ok(m) => m.into_inner().unwrap_or_default(),
        Err(arc) => arc.lock().map(|g| g.clone()).unwrap_or_default(),
    }
}

fn num_threads() -> usize {
    std::thread::available_parallelism()
        .map(|n| n.get().clamp(2, 8))
        .unwrap_or(4)
}

/// Parallel multi-threaded directory & file-type search using `jwalk`.
/// Calls `metadata()` ONLY on matched files, making external NTFS/SMB searches 5–20x faster.
pub fn fast_dir_search(
    root: &Path,
    tokens_str: &str,
    exts_csv: &str,
    max_results: usize,
    cancel: Option<Arc<AtomicBool>>,
) -> Vec<DirSearchHit> {
    let is_cancelled = |c: &Option<Arc<AtomicBool>>| c.as_ref().is_some_and(|f| f.load(Ordering::Relaxed));
    if is_cancelled(&cancel) {
        return Vec::new();
    }
    let tokens: Vec<String> = tokens_str
        .split_whitespace()
        .map(|t| t.nfc().collect::<String>().to_lowercase())
        .filter(|t| !t.is_empty())
        .collect();
    let ext_set: HashSet<String> = exts_csv
        .split(',')
        .map(|s| s.trim().trim_start_matches('.').to_lowercase())
        .filter(|s| !s.is_empty())
        .collect();

    if tokens.is_empty() && ext_set.is_empty() {
        return Vec::new();
    }

    let cap = max_results.clamp(1, 2000);
    let root_str = root.to_string_lossy().to_string();
    let skip_dirs: [&str; 10] = [
        ".git",
        "node_modules",
        ".build",
        "target",
        ".venv",
        "venv",
        "__pycache__",
        ".Trash",
        "System Volume Information",
        "$RECYCLE.BIN",
    ];

    let walk_cancel = cancel.clone();
    let walker = WalkDir::new(root)
        .skip_hidden(false)
        .follow_links(false)
        .process_read_dir(move |_depth, _path, _state, children| {
            // Stop descending as soon as the caller cancels (user typed a newer query).
            if walk_cancel.as_ref().is_some_and(|f| f.load(Ordering::Relaxed)) {
                children.clear();
                return;
            }
            for entry_res in children.iter_mut() {
                if let Ok(entry) = entry_res {
                    if entry.file_type().is_dir() {
                        if let Some(name) = entry.file_name().to_str() {
                            let lower = name.to_lowercase();
                            if lower.ends_with(".app")
                                || lower.ends_with(".photoslibrary")
                                || lower.ends_with(".migratedphotolibrary")
                            {
                                entry.read_children_path = None;
                            }
                        }
                    }
                }
            }
            children.retain(|entry_res| match entry_res {
                Ok(entry) => {
                    if let Some(name) = entry.file_name().to_str() {
                        if entry.file_type().is_dir() {
                            if name.starts_with('.') || skip_dirs.contains(&name) {
                                return false;
                            }
                        } else if name.starts_with('.') {
                            // Keep evicted iCloud placeholders (`.filename.ext.icloud`), skip all other dotfiles
                            let is_icloud_stub = name.ends_with(".icloud") && name.len() > 8;
                            if !is_icloud_stub {
                                return false;
                            }
                        }
                    }
                    true
                }
                Err(_) => false,
            });
        });

    let mut matches: Vec<(usize, String, DirSearchHit)> = Vec::with_capacity(cap.min(256));
    let mut visited = 0usize;
    let max_visited = 250_000usize;

    for entry_res in walker {
        visited += 1;
        if visited > max_visited {
            break;
        }
        if is_cancelled(&cancel) {
            return Vec::new();
        }
        let Ok(entry) = entry_res else { continue };
        if entry.depth() == 0 {
            continue;
        }

        let is_dir = entry.file_type().is_dir();
        let raw_name = entry.file_name().to_string_lossy().to_string();
        let display_name = if !is_dir && raw_name.starts_with('.') && raw_name.ends_with(".icloud") && raw_name.len() > 8 {
            raw_name[1..raw_name.len() - 7].to_string()
        } else {
            raw_name
        };
        // Compare in NFC: Finder/iCloud names are often decomposed (NFD) while typed queries are composed.
        let name_lower = display_name.nfc().collect::<String>().to_lowercase();

        if !ext_set.is_empty() {
            if is_dir {
                continue;
            }
            let ext = Path::new(&name_lower)
                .extension()
                .and_then(|e| e.to_str())
                .unwrap_or("");
            if !ext_set.contains(ext) {
                continue;
            }
        }

        let full_path = entry.path();
        let full_str = full_path.to_string_lossy().to_string();
        if !tokens.is_empty() {
            let rel_lower = full_str
                .strip_prefix(&root_str)
                .unwrap_or(&full_str)
                .nfc()
                .collect::<String>()
                .to_lowercase();
            let all_ok = tokens
                .iter()
                .all(|tok| name_lower.contains(tok) || rel_lower.contains(tok));
            if !all_ok {
                continue;
            }
        }

        let file_size = if is_dir {
            0
        } else {
            entry.metadata().map(|m| m.len()).unwrap_or(0)
        };

        matches.push((
            entry.depth(),
            name_lower,
            DirSearchHit {
                path: full_str,
                name: display_name,
                is_dir,
                file_size,
            },
        ));
        if matches.len() >= cap * 2 {
            break;
        }
    }

    matches.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
    matches.into_iter().take(cap).map(|(_, _, h)| h).collect()
}
