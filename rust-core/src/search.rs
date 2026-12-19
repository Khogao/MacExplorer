use ignore::WalkBuilder;
use jwalk::WalkDir;
use serde::Serialize;
use std::collections::HashSet;
use std::fs::File;
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom};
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
    /// 1-based line (text) or paragraph/row (Office) number; `0` means the file *name* matched.
    pub line_number: usize,
    pub snippet: String,
}

/// Result of [`fast_content_search`]: hits plus files the core cannot read itself
/// (`.pdf`, legacy `.doc`) so the host can extract them without walking the tree again.
#[derive(Debug, Clone, Default, Serialize)]
pub struct ContentSearchResult {
    pub hits: Vec<ContentSearchHit>,
    pub host_extract_paths: Vec<String>,
}

const MAX_FILE_BYTES: u64 = 4 * 1024 * 1024; // plain-text files
const MAX_OFFICE_FILE_BYTES: u64 = 64 * 1024 * 1024; // .docx/.xlsx/.pptx on disk (images inflate size)
const MAX_HOST_EXTRACT_FILE_BYTES: u64 = 64 * 1024 * 1024; // .pdf/.doc handed to the host
const MAX_ZIP_ENTRIES: usize = 20_000;
const MAX_OFFICE_PARTS: usize = 1_000; // sheets / slides read per file
const MAX_XML_PART_BYTES: u64 = 8 * 1024 * 1024; // decompressed bytes read per XML part (zip-bomb guard)
const MAX_OFFICE_XML_TOTAL: u64 = 16 * 1024 * 1024; // decompressed bytes read per Office file
const MAX_HOST_EXTRACT_PATHS: usize = 2_000;
const MAX_HITS_PER_FILE: usize = 3;
const SNIPPET_CHARS: usize = 180;

fn is_secret_name(name_lower: &str) -> bool {
    name_lower == ".env"
        || name_lower.starts_with(".env.")
        || name_lower.ends_with(".pem")
        || name_lower.ends_with(".key")
        || name_lower.ends_with(".p12")
        || name_lower == "id_rsa"
        || name_lower == "id_ed25519"
}

fn is_binary_ext(ext: &str) -> bool {
    matches!(
        ext,
        "png" | "jpg" | "jpeg" | "gif" | "webp" | "heic" | "ico" | "icns" | "mp4" | "mov" | "mkv" | "avi"
            | "mp3" | "m4a" | "flac" | "wav" | "zip" | "tar" | "gz" | "xz" | "7z" | "rar" | "dmg" | "iso"
            | "pkg" | "o" | "a" | "dylib" | "so" | "dll" | "exe" | "wasm" | "sqlite" | "db" | "xls" | "ppt"
    )
}

/// Canonical form used on both sides of every comparison: NFC, Unicode lowercase,
/// whitespace runs collapsed to one space. Makes "HƯNG  LONG" (NFD) equal "hưng long" (NFC).
pub fn normalize_for_match(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut pending_space = false;
    for ch in s.nfc() {
        if ch.is_whitespace() {
            pending_space = !out.is_empty();
            continue;
        }
        if pending_space {
            out.push(' ');
            pending_space = false;
        }
        out.extend(ch.to_lowercase());
    }
    out
}

/// Snippet of `line` around the first match (by char position in its normalized form).
fn snippet_around(line: &str, norm_line: &str, needle: &str) -> String {
    let display: String = {
        let mut d = String::with_capacity(line.len());
        let mut pending_space = false;
        for ch in line.nfc() {
            if ch.is_whitespace() {
                pending_space = !d.is_empty();
                continue;
            }
            if pending_space {
                d.push(' ');
                pending_space = false;
            }
            d.push(ch);
        }
        d
    };
    let start_char = norm_line
        .find(needle)
        .map(|b| norm_line[..b].chars().count())
        .unwrap_or(0);
    let total = display.chars().count();
    let begin = start_char.saturating_sub(SNIPPET_CHARS / 3).min(total);
    let mut out: String = display.chars().skip(begin).take(SNIPPET_CHARS).collect();
    if begin > 0 {
        out.insert(0, '…');
    }
    if begin + SNIPPET_CHARS < total {
        out.push('…');
    }
    out
}

/// Pulls visible text out of WordprocessingML / SpreadsheetML / PresentationML.
/// Only `<t>` element bodies are kept (`w:t`, `a:t`, `t`), so words Word splits across runs
/// ("Hư" + "ng") stay whole; paragraphs, shared strings and rows end a line.
fn office_xml_text(xml: &str, out: &mut String) {
    let bytes = xml.as_bytes();
    let mut i = 0usize;
    let mut in_text = false;
    let mut text_start = 0usize;
    while i < bytes.len() {
        if bytes[i] != b'<' {
            i += 1;
            continue;
        }
        if in_text {
            decode_xml_entities(&xml[text_start..i], out);
        }
        let Some(rel_end) = xml[i..].find('>') else { break };
        let tag = &xml[i + 1..i + rel_end];
        i += rel_end + 1;
        let closing = tag.starts_with('/');
        let self_closing = tag.ends_with('/');
        let name = tag
            .trim_start_matches('/')
            .split(|c: char| c.is_whitespace() || c == '/')
            .next()
            .unwrap_or("");
        let local = name.rsplit(':').next().unwrap_or(name);
        match local {
            "t" if !closing && !self_closing => in_text = true,
            "t" if closing => in_text = false,
            "p" | "si" | "row" | "br" | "cr" if closing || self_closing => {
                if !out.ends_with('\n') && !out.is_empty() {
                    out.push('\n');
                }
            }
            "tab" | "c" | "tc" if closing || self_closing => out.push(' '),
            _ => {}
        }
        text_start = i;
    }
    if !out.ends_with('\n') && !out.is_empty() {
        out.push('\n');
    }
}

pub(crate) fn decode_xml_entities(s: &str, out: &mut String) {
    let mut rest = s;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        rest = &rest[amp..];
        let Some(semi) = rest.find(';').filter(|&p| p <= 10) else {
            out.push('&');
            rest = &rest[1..];
            continue;
        };
        let ent = &rest[1..semi];
        let decoded = match ent {
            "amp" => Some('&'),
            "lt" => Some('<'),
            "gt" => Some('>'),
            "quot" => Some('"'),
            "apos" => Some('\''),
            // Common HTML named entities (EPUB/MOBI text); harmless for OOXML.
            "nbsp" => Some('\u{a0}'),
            "ndash" => Some('–'),
            "mdash" => Some('—'),
            "hellip" => Some('…'),
            "lsquo" => Some('‘'),
            "rsquo" => Some('’'),
            "ldquo" => Some('“'),
            "rdquo" => Some('”'),
            "laquo" => Some('«'),
            "raquo" => Some('»'),
            "copy" => Some('©'),
            _ if ent.starts_with("#x") || ent.starts_with("#X") => {
                u32::from_str_radix(&ent[2..], 16).ok().and_then(char::from_u32)
            }
            _ if ent.starts_with('#') => ent[1..].parse::<u32>().ok().and_then(char::from_u32),
            _ => None,
        };
        match decoded {
            Some(c) => {
                out.push(c);
                rest = &rest[semi + 1..];
            }
            None => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
}

/// Trailing number of an OOXML part name (`sheet12.xml` → 12) so parts read in document order.
fn part_number(name: &str) -> u32 {
    let stem = name.trim_end_matches(".xml");
    let digits: String = stem.chars().rev().take_while(|c| c.is_ascii_digit()).collect();
    digits.chars().rev().collect::<String>().parse().unwrap_or(u32::MAX)
}

/// Entry count from the zip end-of-central-directory record (last <= 64 KiB of the file),
/// read before `ZipArchive` indexes every entry: a 49 MB file of 600k empty entries otherwise
/// costs ~180 MB RAM per file. `None` for ZIP64 (0xFFFF) or a missing record.
pub(crate) fn zip_entry_count(f: &mut File) -> Option<u64> {
    const EOCD_MIN: u64 = 22;
    let len = f.seek(SeekFrom::End(0)).ok()?;
    if len < EOCD_MIN {
        return None;
    }
    let tail_len = len.min(EOCD_MIN + u64::from(u16::MAX));
    f.seek(SeekFrom::Start(len - tail_len)).ok()?;
    let mut tail = vec![0u8; tail_len as usize];
    f.read_exact(&mut tail).ok()?;
    let pos = (0..=tail.len() - EOCD_MIN as usize).rev().find(|&i| tail[i..i + 4] == [0x50, 0x4b, 0x05, 0x06])?;
    let total = u16::from_le_bytes([tail[pos + 10], tail[pos + 11]]);
    (total != u16::MAX).then_some(u64::from(total))
}

/// Text of a `.docx` / `.xlsx` / `.pptx`, bounded against zip bombs and cancellable between parts.
pub fn extract_office_text(path: &Path, ext: &str, cancel: &Option<Arc<AtomicBool>>) -> Option<String> {
    let mut f = File::open(path).ok()?;
    if f.metadata().ok()?.len() > MAX_OFFICE_FILE_BYTES {
        return None;
    }
    if zip_entry_count(&mut f).is_none_or(|n| n > MAX_ZIP_ENTRIES as u64) {
        return None;
    }
    let mut archive = zip::ZipArchive::new(f).ok()?;
    if archive.len() > MAX_ZIP_ENTRIES {
        return None;
    }
    let mut parts: Vec<String> = match ext {
        "docx" => vec!["word/document.xml".to_string()],
        "xlsx" => {
            let mut v = vec!["xl/sharedStrings.xml".to_string()];
            let mut sheets: Vec<String> = archive
                .file_names()
                .filter(|n| n.starts_with("xl/worksheets/sheet") && n.ends_with(".xml"))
                .map(str::to_string)
                .collect();
            sheets.sort_by_key(|n| part_number(n));
            v.extend(sheets);
            v
        }
        "pptx" => {
            let mut slides: Vec<String> = archive
                .file_names()
                .filter(|n| n.starts_with("ppt/slides/slide") && n.ends_with(".xml"))
                .map(str::to_string)
                .collect();
            slides.sort_by_key(|n| part_number(n));
            slides
        }
        _ => return None,
    };
    parts.truncate(MAX_OFFICE_PARTS);

    let mut budget = MAX_OFFICE_XML_TOTAL;
    let mut text = String::new();
    let mut buf = Vec::new();
    for part in parts {
        if budget == 0 || cancel.as_deref().is_some_and(|c| c.load(Ordering::Relaxed)) {
            break;
        }
        let Ok(entry) = archive.by_name(&part) else { continue };
        buf.clear();
        // `take` bounds what is decompressed regardless of the size the entry claims.
        let limit = MAX_XML_PART_BYTES.min(budget);
        if entry.take(limit).read_to_end(&mut buf).is_err() {
            continue;
        }
        budget -= buf.len() as u64;
        office_xml_text(&String::from_utf8_lossy(&buf), &mut text);
    }
    if text.trim().is_empty() {
        None
    } else {
        Some(text)
    }
}

/// Adds up to `MAX_HITS_PER_FILE` hits for lines of `text` that contain `needle` (already normalized).
fn collect_line_hits(text: &str, needle: &str, path: &str, file_name: &str, out: &mut Vec<ContentSearchHit>) {
    let mut found = 0usize;
    for (idx, line) in text.lines().enumerate() {
        if found >= MAX_HITS_PER_FILE {
            break;
        }
        let norm = normalize_for_match(line);
        if norm.contains(needle) {
            out.push(ContentSearchHit {
                path: path.to_string(),
                file_name: file_name.to_string(),
                line_number: idx + 1,
                snippet: snippet_around(line, &norm, needle),
            });
            found += 1;
        }
    }
}

fn read_text_hits(path: &Path, needle: &str, path_str: &str, file_name: &str, out: &mut Vec<ContentSearchHit>) {
    let Ok(f) = File::open(path) else { return };
    // Hard read cap even when the walk could not stat the file (size reported as 0).
    let mut reader = BufReader::with_capacity(32 * 1024, f.take(MAX_FILE_BYTES));
    let mut line_buf = String::new();
    let mut line_num = 0usize;
    let mut found = 0usize;
    while line_num < 50_000 && found < MAX_HITS_PER_FILE {
        line_buf.clear();
        match reader.read_line(&mut line_buf) {
            Ok(0) | Err(_) => break, // EOF or non-UTF-8 (binary) file
            Ok(_) => {
                line_num += 1;
                if line_buf.as_bytes().contains(&0) {
                    break; // binary file guard
                }
                let norm = normalize_for_match(&line_buf);
                if norm.contains(needle) {
                    out.push(ContentSearchHit {
                        path: path_str.to_string(),
                        file_name: file_name.to_string(),
                        line_number: line_num,
                        snippet: snippet_around(&line_buf, &norm, needle),
                    });
                    found += 1;
                }
            }
        }
    }
}

/// Parallel content search (`ignore::WalkBuilder`): file names, plain-text files and
/// `.docx`/`.xlsx`/`.pptx` text must contain the whole phrase `query`
/// (case-, accent-form- and whitespace-insensitive). `.pdf`/`.doc` paths are returned
/// in `host_extract_paths` for the host to read. Name matches come first in `hits`.
pub fn fast_content_search(
    root: &Path,
    query: &str,
    max_hits: usize,
    cancel: Option<Arc<AtomicBool>>,
) -> ContentSearchResult {
    let is_cancelled = |c: &Option<Arc<AtomicBool>>| c.as_deref().is_some_and(|f| f.load(Ordering::Relaxed));
    if is_cancelled(&cancel) {
        return ContentSearchResult::default();
    }
    let needle = normalize_for_match(query);
    if needle.is_empty() {
        return ContentSearchResult::default();
    }
    let cap = max_hits.clamp(1, 500);
    let shared: Arc<Mutex<ContentSearchResult>> = Arc::new(Mutex::new(ContentSearchResult::default()));

    let walker = WalkBuilder::new(root)
        .hidden(true)
        .git_ignore(true)
        .git_global(false)
        .git_exclude(false)
        .threads(num_threads())
        .build_parallel();

    walker.run(|| {
        let needle = needle.clone();
        let shared = Arc::clone(&shared);
        let cancel = cancel.clone();
        Box::new(move |entry_res| {
            if is_cancelled(&cancel) {
                return ignore::WalkState::Quit;
            }
            if shared.lock().map(|g| g.hits.len() >= cap).unwrap_or(true) {
                return ignore::WalkState::Quit;
            }
            let Ok(entry) = entry_res else { return ignore::WalkState::Continue };
            if !entry.file_type().is_some_and(|ft| ft.is_file()) {
                return ignore::WalkState::Continue;
            }
            let path = entry.path();
            let Some(file_name) = path.file_name().and_then(|n| n.to_str()) else {
                return ignore::WalkState::Continue;
            };
            let name_norm = normalize_for_match(file_name);
            if is_secret_name(&name_norm) {
                return ignore::WalkState::Continue;
            }
            let path_str = path.to_string_lossy().to_string();
            let ext = path.extension().and_then(|e| e.to_str()).map(str::to_lowercase).unwrap_or_default();
            let size = entry.metadata().map(|m| m.len()).unwrap_or(0);

            let mut local: Vec<ContentSearchHit> = Vec::new();
            if name_norm.contains(&needle) {
                local.push(ContentSearchHit {
                    path: path_str.clone(),
                    file_name: file_name.to_string(),
                    line_number: 0,
                    snippet: String::new(),
                });
            }
            match ext.as_str() {
                "docx" | "xlsx" | "pptx" => {
                    if let Some(text) = extract_office_text(path, &ext, &cancel) {
                        collect_line_hits(&text, &needle, &path_str, file_name, &mut local);
                    }
                }
                "pdf" | "doc" => {
                    if size > 0 && size <= MAX_HOST_EXTRACT_FILE_BYTES {
                        if let Ok(mut g) = shared.lock() {
                            if g.host_extract_paths.len() < MAX_HOST_EXTRACT_PATHS {
                                g.host_extract_paths.push(path_str.clone());
                            }
                        }
                    }
                }
                e if is_binary_ext(e) => {}
                _ => {
                    if size <= MAX_FILE_BYTES {
                        read_text_hits(path, &needle, &path_str, file_name, &mut local);
                    }
                }
            }
            if !local.is_empty() {
                if let Ok(mut g) = shared.lock() {
                    let room = cap.saturating_sub(g.hits.len());
                    g.hits.extend(local.into_iter().take(room));
                    if g.hits.len() >= cap {
                        return ignore::WalkState::Quit;
                    }
                }
            }
            ignore::WalkState::Continue
        })
    });

    let mut result = match Arc::try_unwrap(shared) {
        Ok(m) => m.into_inner().unwrap_or_default(),
        Err(arc) => arc.lock().map(|g| g.clone()).unwrap_or_default(),
    };
    if is_cancelled(&cancel) {
        return ContentSearchResult::default();
    }
    // Parallel walk order is arbitrary: name matches first, then by path and line.
    result
        .hits
        .sort_by(|a, b| (a.line_number != 0, &a.path, a.line_number).cmp(&(b.line_number != 0, &b.path, b.line_number)));
    result.host_extract_paths.sort();
    result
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
        .process_read_dir(move |depth, _path, _state, children| {
            // Stop descending as soon as the caller cancels (user typed a newer query).
            if walk_cancel.as_ref().is_some_and(|f| f.load(Ordering::Relaxed)) {
                children.clear();
                return;
            }
            // Never filter out the search root itself even when its name starts with '.' (e.g. ~/.config, .tmp*).
            if depth.is_none() {
                return;
            }
            for entry in children.iter_mut().flatten() {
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

#[cfg(test)]
mod office_tests {
    use super::*;
    use std::io::Write;
    use std::time::{Instant, SystemTime, UNIX_EPOCH};

    fn temp_dir(tag: &str) -> std::path::PathBuf {
        let ts = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
        let dir = std::env::temp_dir().join(format!("explorer_core_office_{tag}_{ts}"));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn write_zip(path: &Path, parts: &[(&str, &str)]) {
        let mut zw = zip::ZipWriter::new(File::create(path).unwrap());
        let opts = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
        for (name, body) in parts {
            zw.start_file(*name, opts).unwrap();
            zw.write_all(body.as_bytes()).unwrap();
        }
        zw.finish().unwrap();
    }

    const NFD_HUNG_LONG: &str = "Hu\u{31b}ng Long"; // "Hưng Long" with a combining horn (macOS NFD)

    #[test]
    fn normalize_folds_case_accent_form_and_spaces() {
        assert_eq!(normalize_for_match("  HƯNG   LONG "), "hưng long");
        assert_eq!(normalize_for_match(NFD_HUNG_LONG), "hưng long");
        let mut out = String::new();
        decode_xml_entities("Hưng &amp; Long &#272;&#x1EA1;i", &mut out);
        assert_eq!(out, "Hưng & Long Đại");
    }

    #[test]
    fn finds_phrase_in_docx_xlsx_pptx_names_and_defers_pdf_doc() {
        let dir = temp_dir("formats");
        // Word splits "Hưng" across two runs; text is NFD; entity inside the paragraph.
        let docx_xml = format!(
            "<?xml version=\"1.0\"?><w:document><w:body><w:p><w:r><w:t>Hợp đồng</w:t></w:r></w:p>\
             <w:p><w:r><w:t xml:space=\"preserve\">Công ty TNHH Hư</w:t></w:r><w:r><w:t>ng Long &amp; Cộng sự</w:t></w:r></w:p>\
             <w:p><w:r><w:t>Đối tác: {NFD_HUNG_LONG}</w:t></w:r></w:p></w:body></w:document>"
        );
        write_zip(&dir.join("hop dong.docx"), &[("word/document.xml", &docx_xml)]);
        write_zip(
            &dir.join("bang gia.xlsx"),
            &[
                ("xl/sharedStrings.xml", "<sst><si><t>Khách hàng</t></si><si><t>Công ty Hưng Long</t></si></sst>"),
                ("xl/worksheets/sheet2.xml", "<worksheet><sheetData><row><c t=\"inlineStr\"><is><t>BÁO GIÁ HƯNG LONG</t></is></c></row></sheetData></worksheet>"),
            ],
        );
        let slide = format!("<p:sld><a:p><a:r><a:t>Giới thiệu {NFD_HUNG_LONG}</a:t></a:r></a:p></p:sld>");
        write_zip(&dir.join("gioi thieu.pptx"), &[("ppt/slides/slide1.xml", "<p:sld/>"), ("ppt/slides/slide2.xml", &slide)]);
        // Both words present but not adjacent: phrase-only search must not match.
        write_zip(
            &dir.join("khong lien.docx"),
            &[("word/document.xml", "<w:document><w:p><w:r><w:t>Hưng Thịnh và Long An</w:t></w:r></w:p></w:document>")],
        );
        std::fs::write(dir.join("Ảnh Hưng Long.jpg"), b"\xff\xd8\xff").unwrap();
        std::fs::write(dir.join("ghi chu.txt"), format!("dòng 1\nGặp {NFD_HUNG_LONG} lúc 9h\n")).unwrap();
        std::fs::write(dir.join("scan.pdf"), b"%PDF-1.4").unwrap();
        std::fs::write(dir.join("cu.doc"), b"\xd0\xcf\x11\xe0").unwrap();

        let r = fast_content_search(&dir, "HƯNG LONG", 100, None);
        let names: Vec<(&str, usize)> = r.hits.iter().map(|h| (h.file_name.as_str(), h.line_number)).collect();
        assert_eq!(names.first(), Some(&("Ảnh Hưng Long.jpg", 0)), "name match first: {names:?}");
        assert!(names.contains(&("hop dong.docx", 2)), "{names:?}");
        assert!(names.contains(&("hop dong.docx", 3)), "{names:?}");
        assert!(names.contains(&("bang gia.xlsx", 2)), "{names:?}");
        assert!(names.contains(&("bang gia.xlsx", 3)), "{names:?}");
        assert!(names.iter().any(|(n, _)| *n == "gioi thieu.pptx"), "{names:?}");
        assert!(names.contains(&("ghi chu.txt", 2)), "{names:?}");
        assert!(!names.iter().any(|(n, _)| *n == "khong lien.docx"), "phrase-only: {names:?}");
        let docx_hit = r.hits.iter().find(|h| h.file_name == "hop dong.docx" && h.line_number == 2).unwrap();
        assert!(docx_hit.snippet.contains("Hưng Long & Cộng sự"), "{}", docx_hit.snippet);
        let deferred: Vec<String> = r.host_extract_paths.iter().map(|p| p.rsplit('/').next().unwrap_or("").to_string()).collect();
        assert_eq!(deferred, vec!["cu.doc".to_string(), "scan.pdf".to_string()]);

        let lower = fast_content_search(&dir, "hưng long", 100, None);
        assert_eq!(lower.hits.len(), r.hits.len(), "case-insensitive");
        let cancelled = Some(Arc::new(AtomicBool::new(true)));
        let none = fast_content_search(&dir, "hưng long", 100, cancelled);
        assert!(none.hits.is_empty() && none.host_extract_paths.is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn many_entry_zip_is_rejected_before_parsing_its_directory() {
        let dir = temp_dir("entries");
        let path = dir.join("many.docx");
        {
            let mut zw = zip::ZipWriter::new(File::create(&path).unwrap());
            let opts = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
            zw.start_file("word/document.xml", opts).unwrap();
            zw.write_all(b"<w:document><w:p><w:r><w:t>H\xc6\xb0ng Long</w:t></w:r></w:p></w:document>").unwrap();
            for i in 0..(MAX_ZIP_ENTRIES + 5) {
                zw.start_file(format!("x/{i}"), opts).unwrap();
            }
            zw.finish().unwrap();
        }
        // The count is read from the end-of-central-directory record, not by parsing every entry.
        let mut f = File::open(&path).unwrap();
        assert_eq!(zip_entry_count(&mut f), Some((MAX_ZIP_ENTRIES + 6) as u64));
        assert!(extract_office_text(&path, "docx", &None).is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn zip_bomb_part_is_capped_and_fast() {
        let dir = temp_dir("bomb");
        // ~48 MB of XML that deflates to a few KB; the phrase sits past the 8 MB read cap.
        let filler = "<w:p><w:r><w:t>aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa</w:t></w:r></w:p>".repeat(600_000);
        let xml = format!("<w:document>{filler}<w:p><w:r><w:t>Hưng Long</w:t></w:r></w:p></w:document>");
        let path = dir.join("bomb.docx");
        write_zip(&path, &[("word/document.xml", &xml)]);
        assert!(std::fs::metadata(&path).unwrap().len() < 2 * 1024 * 1024);
        let t = Instant::now();
        let text = extract_office_text(&path, "docx", &None).unwrap_or_default();
        assert!(text.len() as u64 <= MAX_XML_PART_BYTES, "read {} bytes", text.len());
        assert!(!text.contains("Hưng Long"));
        assert!(t.elapsed().as_secs() < 5, "took {:?}", t.elapsed());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
