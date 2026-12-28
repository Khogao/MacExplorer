pub mod archive;
pub mod ebook;
pub mod export;
pub mod search;
pub mod storage;
pub mod thumb_pack;

use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_void};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

fn to_c_string(s: String) -> *mut c_char {
    let sanitized = if s.contains('\0') { s.replace('\0', "") } else { s };
    match CString::new(sanitized) {
        Ok(cs) => cs.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

fn to_c_json<T: serde::Serialize>(val: &T) -> *mut c_char {
    let json = serde_json::to_string(val).unwrap_or_else(|_| "[]".to_string());
    match CString::new(json) {
        Ok(cs) => cs.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

unsafe fn from_c_str(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    CStr::from_ptr(ptr).to_str().ok().map(|s| s.to_string())
}

/// Frees a C string previously returned by any `explorer_core_*` FFI function.
///
/// # Safety
/// `ptr` must be NULL or a string returned by an `explorer_core_*` function, freed only once.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_free_string(ptr: *mut c_char) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !ptr.is_null() {
            let _ = CString::from_raw(ptr);
        }
    }));
}

/// Multi-threaded storage breakdown scanner (returns JSON array of `StorageItem`).
///
/// # Safety
/// Each pointer argument must be NULL or a valid NUL-terminated UTF-8 C string;
/// `cancel_token` must be NULL or a live token from `explorer_core_cancel_token_new`.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_scan_storage(
    root_path: *const c_char,
    cancel_token: *const c_void,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(root) = from_c_str(root_path) else {
            return to_c_json(&Vec::<storage::StorageItem>::new());
        };
        let cancel = borrow_cancel_token(cancel_token);
        let items = storage::scan_storage(Path::new(&root), cancel);
        to_c_json(&items)
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// 3-stage BLAKE3 duplicate finder (returns JSON array of `DuplicateGroup`).
///
/// # Safety
/// Each pointer argument must be NULL or a valid NUL-terminated UTF-8 C string;
/// `cancel_token` must be NULL or a live token from `explorer_core_cancel_token_new`.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_find_duplicates(
    root_path: *const c_char,
    min_bytes: u64,
    max_groups: u32,
    cancel_token: *const c_void,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(root) = from_c_str(root_path) else {
            return to_c_json(&Vec::<storage::DuplicateGroup>::new());
        };
        let cancel = borrow_cancel_token(cancel_token);
        let groups = storage::find_duplicates(Path::new(&root), min_bytes, max_groups as usize, cancel);
        to_c_json(&groups)
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Parallel content search over names, text and Office files (returns JSON `ContentSearchResult`:
/// `{hits:[ContentSearchHit], host_extract_paths:[String]}`; `line_number` 0 = file-name match).
///
/// # Safety
/// Each pointer argument must be NULL or a valid NUL-terminated UTF-8 C string;
/// `cancel_token` must be NULL or a live token from `explorer_core_cancel_token_new`.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_content_search(
    root_path: *const c_char,
    query: *const c_char,
    max_hits: u32,
    cancel_token: *const c_void,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(root), Some(q)) = (from_c_str(root_path), from_c_str(query)) else {
            return to_c_json(&search::ContentSearchResult::default());
        };
        let cancel = borrow_cancel_token(cancel_token);
        let result = search::fast_content_search(Path::new(&root), &q, max_hits as usize, cancel);
        to_c_json(&result)
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Creates a cancellation token for long-running searches. Free with `explorer_core_cancel_token_free`.
#[no_mangle]
pub extern "C" fn explorer_core_cancel_token_new() -> *mut c_void {
    Arc::into_raw(Arc::new(AtomicBool::new(false))) as *mut c_void
}

/// Signals cancellation. Safe to call from any thread while a search is using the token.
///
/// # Safety
/// `token` must be NULL or a live token from `explorer_core_cancel_token_new`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_cancel_token_cancel(token: *mut c_void) {
    if !token.is_null() {
        (*(token as *const AtomicBool)).store(true, Ordering::Relaxed);
    }
}

/// Releases a token created by `explorer_core_cancel_token_new`.
///
/// # Safety
/// `token` must be NULL or a token from `explorer_core_cancel_token_new`, freed only once.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_cancel_token_free(token: *mut c_void) {
    if !token.is_null() {
        drop(Arc::from_raw(token as *const AtomicBool));
    }
}

/// Borrows the caller's token as a shared `Arc` without taking ownership.
unsafe fn borrow_cancel_token(token: *const c_void) -> Option<Arc<AtomicBool>> {
    if token.is_null() {
        return None;
    }
    let ptr = token as *const AtomicBool;
    Arc::increment_strong_count(ptr);
    Some(Arc::from_raw(ptr))
}

/// Multi-threaded directory & file-type search using `jwalk` (returns JSON `[DirSearchHit]`).
/// `cancel_token` may be NULL; when cancelled the walk stops early and returns `[]`.
///
/// # Safety
/// Each pointer argument must be NULL or a valid NUL-terminated UTF-8 C string;
/// `cancel_token` must be NULL or a live token from `explorer_core_cancel_token_new`.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_search_dir(
    root_path: *const c_char,
    tokens: *const c_char,
    exts_csv: *const c_char,
    max_results: u32,
    cancel_token: *const c_void,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(root) = from_c_str(root_path) else {
            return to_c_json(&Vec::<search::DirSearchHit>::new());
        };
        let toks = from_c_str(tokens).unwrap_or_default();
        let exts = from_c_str(exts_csv).unwrap_or_default();
        let cancel = borrow_cancel_token(cancel_token);
        let hits = search::fast_dir_search(Path::new(&root), &toks, &exts, max_results as usize, cancel);
        to_c_json(&hits)
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Text-only e-book preview for EPUB/FB2/MOBI/AZW/AZW3 (returns JSON `EbookPreview`).
/// `max_chars` bounds the chapter text returned.
///
/// # Safety
/// `path` must be NULL or a valid NUL-terminated UTF-8 C string.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_ebook_preview(path: *const c_char, max_chars: u32) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(p) = from_c_str(path) else {
            return to_c_json(&ebook::EbookPreview { error: Some("Null FFI path argument".into()), ..Default::default() });
        };
        to_c_json(&ebook::extract_ebook_preview(Path::new(&p), max_chars as usize))
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Clean, Zip-Slip-safe archive extraction (returns JSON `ArchiveExtractResult`).
///
/// # Safety
/// Each pointer argument must be NULL or a valid NUL-terminated UTF-8 C string;
/// `cancel_token` must be NULL or a live token from `explorer_core_cancel_token_new`.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_extract_clean(
    archive_path: *const c_char,
    dest_dir: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(arc), Some(dst)) = (from_c_str(archive_path), from_c_str(dest_dir)) else {
            let err = archive::ArchiveExtractResult {
                ok: false,
                extracted_count: 0,
                skipped_junk: 0,
                dest_dir: String::new(),
                error: Some("Null FFI path argument".to_string()),
            };
            return to_c_json(&err);
        };
        let res = archive::extract_clean(Path::new(&arc), Path::new(&dst));
        to_c_json(&res)
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Parses natural EN/VI file-type queries (returns JSON `FileTypeQuery`).
///
/// # Safety
/// `query` must be NULL or a valid NUL-terminated UTF-8 C string.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_parse_file_type_query(query: *const c_char) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let q = from_c_str(query).unwrap_or_default();
        to_c_json(&export::parse_file_type_query(&q))
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Generates a UTF-8 M3U8 playlist from a JSON array of `ExportItem` (returns raw M3U8 text).
///
/// # Safety
/// `items_json` must be NULL or a valid NUL-terminated UTF-8 C string.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_generate_m3u8(items_json: *const c_char) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let items: Vec<export::ExportItem> = from_c_str(items_json)
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        to_c_string(export::generate_m3u8(&items))
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Generates a self-contained HTML5 file list from a JSON array of `ExportItem` (returns raw HTML text).
///
/// # Safety
/// Each pointer argument must be NULL or a valid NUL-terminated UTF-8 C string.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_generate_html_list(
    title: *const c_char,
    query: *const c_char,
    base_dir: *const c_char,
    items_json: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let title_str = from_c_str(title).unwrap_or_default();
        let query_str = from_c_str(query).unwrap_or_default();
        let base = from_c_str(base_dir).filter(|s| !s.is_empty());
        let items: Vec<export::ExportItem> = from_c_str(items_json)
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        to_c_string(export::generate_html_file_list(
            &title_str,
            &query_str,
            base.as_deref(),
            &items,
        ))
    }))
    .unwrap_or(std::ptr::null_mut())
}

fn bytes_to_hex(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}

/// Reads a cached thumbnail payload (hex-encoded) from the segmented `thumbs-*.pack` store.
///
/// # Safety
/// Pointer arguments must be NULL or valid NUL-terminated UTF-8 C strings.
/// Free the returned string with `explorer_core_free_string`.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_thumb_pack_get(
    cache_dir: *const c_char,
    path_str: *const c_char,
    mtime_secs: i64,
    size: u64,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(dir), Some(path)) = (from_c_str(cache_dir), from_c_str(path_str)) else {
            return std::ptr::null_mut();
        };
        let key = thumb_pack::ThumbPackStore::hash_key(&path, mtime_secs, size);
        let sig = thumb_pack::ThumbPackStore::compute_file_sig(Path::new(&path), mtime_secs, size);
        let payload = thumb_pack::with_pack_store(Path::new(&dir), |store| store.get_by_sig(key, sig));
        match payload {
            Some(bytes) => to_c_string(bytes_to_hex(&bytes)),
            None => std::ptr::null_mut(),
        }
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Appends a thumbnail payload into the segmented `thumbs-*.pack` store.
///
/// # Safety
/// `cache_dir` and `path_str` must be valid NUL-terminated UTF-8 C strings;
/// `data_ptr` must be valid for `data_len` bytes.
#[no_mangle]
pub unsafe extern "C" fn explorer_core_thumb_pack_put(
    cache_dir: *const c_char,
    path_str: *const c_char,
    mtime_secs: i64,
    size: u64,
    data_ptr: *const u8,
    data_len: u32,
) -> u8 {
    catch_unwind(AssertUnwindSafe(|| {
        if data_ptr.is_null() || data_len == 0 {
            return 0;
        }
        let (Some(dir), Some(path)) = (from_c_str(cache_dir), from_c_str(path_str)) else {
            return 0;
        };
        let slice = std::slice::from_raw_parts(data_ptr, data_len as usize);
        let key = thumb_pack::ThumbPackStore::hash_key(&path, mtime_secs, size);
        let sig = thumb_pack::ThumbPackStore::compute_file_sig(Path::new(&path), mtime_secs, size);
        let ok = thumb_pack::with_pack_store(Path::new(&dir), |store| store.put_with_sig(key, sig, slice));
        u8::from(ok)
    }))
    .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn make_temp_dir(tag: &str) -> std::path::PathBuf {
        let ts = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("explorer_core_{}_{}", tag, ts));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn test_storage_and_duplicates() {
        let dir = make_temp_dir("dupes");
        let sub = dir.join("sub");
        fs::create_dir_all(&sub).unwrap();
        let payload = vec![42u8; 4096];
        fs::write(dir.join("a.bin"), &payload).unwrap();
        fs::write(sub.join("b.bin"), &payload).unwrap();
        fs::write(sub.join("unique.bin"), vec![7u8; 2048]).unwrap();

        let storage_items = storage::scan_storage(&dir, None);
        assert_eq!(storage_items.len(), 2);
        assert_eq!(storage_items[0].name, "sub");
        assert_eq!(storage_items[0].bytes, 6144);

        let dupes = storage::find_duplicates(&dir, 1024, 50, None);
        assert_eq!(dupes.len(), 1);
        assert_eq!(dupes[0].paths.len(), 2);
        assert_eq!(dupes[0].wasted_bytes, 4096);

        let cancelled = Some(Arc::new(AtomicBool::new(true)));
        assert!(storage::scan_storage(&dir, cancelled.clone()).is_empty());
        assert!(storage::find_duplicates(&dir, 1024, 50, cancelled).is_empty());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_content_search_skips_secrets() {
        let dir = make_temp_dir("search");
        fs::write(dir.join("notes.txt"), "hello world\nmacexplorer rust core\n").unwrap();
        fs::write(dir.join(".env"), "SECRET=macexplorer\n").unwrap();

        let hits = search::fast_content_search(&dir, "macexplorer", 20, None).hits;
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].file_name, "notes.txt");
        assert_eq!(hits[0].line_number, 2);

        let cancelled = Some(Arc::new(AtomicBool::new(true)));
        assert!(search::fast_content_search(&dir, "macexplorer", 20, cancelled).hits.is_empty());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_fast_dir_search_by_extension_and_token() {
        let dir = make_temp_dir("dirsearch");
        let sub = dir.join("nested");
        fs::create_dir_all(&sub).unwrap();
        fs::write(dir.join("clip1.mp4"), vec![1u8; 512]).unwrap();
        fs::write(sub.join("movie_2024.mkv"), vec![2u8; 1024]).unwrap();
        fs::write(sub.join("readme.txt"), "hello").unwrap();

        let videos = search::fast_dir_search(&dir, "", "mp4,mkv,avi", 50, None);
        assert_eq!(videos.len(), 2);
        assert_eq!(videos[0].name, "clip1.mp4");
        assert_eq!(videos[0].file_size, 512);
        assert_eq!(videos[1].name, "movie_2024.mkv");
        assert_eq!(videos[1].file_size, 1024);

        let filtered = search::fast_dir_search(&dir, "2024", "mp4,mkv,avi", 50, None);
        assert_eq!(filtered.len(), 1);
        assert_eq!(filtered[0].name, "movie_2024.mkv");

        // Evicted .icloud placeholder must be matched by its real name/ext while regular dotfiles stay hidden
        fs::write(sub.join(".vacation.mp4.icloud"), vec![0u8; 64]).unwrap();
        fs::write(sub.join(".hidden_secret.mp4"), vec![0u8; 64]).unwrap();
        let with_icloud = search::fast_dir_search(&dir, "", "mp4,mkv,avi", 50, None);
        assert_eq!(with_icloud.len(), 3);
        assert!(with_icloud.iter().any(|h| h.name == "vacation.mp4"));
        assert!(!with_icloud.iter().any(|h| h.name.contains("hidden_secret")));

        // Searching directly inside a dot-prefixed root (e.g. ~/.config or tempfile::tempdir()) must work
        let dot_root = dir.join(".hidden_root");
        fs::create_dir_all(&dot_root).unwrap();
        fs::write(dot_root.join("inside.mp4"), vec![3u8; 32]).unwrap();
        let in_dot_root = search::fast_dir_search(&dot_root, "", "mp4", 50, None);
        assert_eq!(in_dot_root.len(), 1);
        assert_eq!(in_dot_root[0].name, "inside.mp4");

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_fast_dir_search_matches_vietnamese_in_nfd_and_nfc() {
        let dir = make_temp_dir("dirsearch-vn");
        // "Tết" stored decomposed (e + combining circumflex + combining acute), as Finder/iCloud often do
        fs::write(dir.join("Phim Te\u{302}\u{301}t.mp4"), b"x").unwrap();
        fs::write(dir.join("Ảnh cưới.jpg"), b"x").unwrap();
        assert_eq!(search::fast_dir_search(&dir, "tết", "", 50, None).len(), 1);
        assert_eq!(search::fast_dir_search(&dir, "A\u{309}nh", "", 50, None).len(), 1);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_fast_dir_search_honours_cancel_token() {
        let dir = make_temp_dir("dirsearch-cancel");
        fs::write(dir.join("clip.mp4"), vec![1u8; 16]).unwrap();
        unsafe {
            let token = explorer_core_cancel_token_new();
            let live = borrow_cancel_token(token);
            assert_eq!(search::fast_dir_search(&dir, "", "mp4", 50, live.clone()).len(), 1);
            explorer_core_cancel_token_cancel(token);
            assert!(search::fast_dir_search(&dir, "", "mp4", 50, live).is_empty());
            explorer_core_cancel_token_free(token);
        }
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_zip_slip_and_junk_filters() {
        assert!(!archive::is_safe_archive_entry("../evil.txt"));
        assert!(!archive::is_safe_archive_entry("/etc/passwd"));
        assert!(!archive::is_safe_archive_entry("a/../../b.txt"));
        assert!(archive::is_safe_archive_entry("docs/report.pdf"));

        assert!(archive::is_junk_entry("__MACOSX/._file.txt"));
        assert!(archive::is_junk_entry("folder/.DS_Store"));
        assert!(!archive::is_junk_entry("folder/readme.md"));
    }

    #[test]
    fn test_ffi_null_safety() {
        unsafe {
            let p1 = explorer_core_scan_storage(std::ptr::null(), std::ptr::null());
            assert!(!p1.is_null());
            explorer_core_free_string(p1);

            let p2 = explorer_core_extract_clean(std::ptr::null(), std::ptr::null());
            assert!(!p2.is_null());
            explorer_core_free_string(p2);

            let p3 = explorer_core_parse_file_type_query(std::ptr::null());
            assert!(!p3.is_null());
            explorer_core_free_string(p3);

            let p4 = explorer_core_generate_m3u8(std::ptr::null());
            assert!(!p4.is_null());
            assert_eq!(CStr::from_ptr(p4).to_str().unwrap(), "#EXTM3U\n");
            explorer_core_free_string(p4);

            let p5 = explorer_core_generate_html_list(
                std::ptr::null(),
                std::ptr::null(),
                std::ptr::null(),
                std::ptr::null(),
            );
            assert!(!p5.is_null());
            assert!(CStr::from_ptr(p5).to_str().unwrap().contains("<!DOCTYPE html>"));
            explorer_core_free_string(p5);

            explorer_core_free_string(std::ptr::null_mut());
        }
    }

    #[test]
    fn test_ffi_header_declares_all_exported_symbols() {
        let manifest_dir = Path::new(env!("CARGO_MANIFEST_DIR"));
        let header_path = manifest_dir.join("../Sources/CExplorerCore/include/explorer_core.h");
        if !header_path.exists() {
            return; // Standalone crate copy without Swift C header
        }
        let lib_src = fs::read_to_string(manifest_dir.join("src/lib.rs")).unwrap();
        let header_src = fs::read_to_string(&header_path).unwrap();
        for line in lib_src.lines() {
            let trimmed = line.trim();
            if let Some(rest) = trimmed
                .strip_prefix("pub unsafe extern \"C\" fn ")
                .or_else(|| trimmed.strip_prefix("pub extern \"C\" fn "))
            {
                let fn_name = rest.split('(').next().unwrap_or("").trim();
                assert!(
                    header_src.contains(fn_name),
                    "FFI symbol `{}` exported in lib.rs is missing from explorer_core.h",
                    fn_name
                );
            }
        }
    }
}
