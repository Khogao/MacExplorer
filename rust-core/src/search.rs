use ignore::WalkBuilder;
use serde::Serialize;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::Path;
use std::sync::{Arc, Mutex};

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
pub fn fast_content_search(root: &Path, query: &str, max_hits: usize) -> Vec<ContentSearchHit> {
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
        Box::new(move |entry_res| {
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
