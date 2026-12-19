//! Shared file-type query parsing and search-result export (M3U8 playlist, HTML list).
//! Ported from MacExplorer Swift (`SearchIndexer.parseFileTypeQuery`,
//! `PowerToolsEngine.generateM3U8Playlist` / `generateHTMLFileList`) so Rustplorer can use them;
//! the Swift app calls these through the FFI and its tests check the output.

use serde::{Deserialize, Serialize};
use unicode_normalization::UnicodeNormalization;

/// File categories a natural-language query can ask for ("video files", "phim", "kind:pdf").
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum FileKind {
    Video,
    Audio,
    Image,
    Document,
    Markdown,
    Archive,
    Code,
}

impl FileKind {
    /// Lower-case extensions (no dot) that belong to this kind.
    pub fn extensions(self) -> &'static [&'static str] {
        match self {
            FileKind::Video => &["mp4", "mkv", "avi", "mov", "webm", "wmv", "flv", "m4v", "mpg", "mpeg", "vob", "mts", "m2ts", "vid", "3gp", "ogv", "rmvb", "asf", "divx", "m3u8", "mpd"],
            FileKind::Audio => &["mp3", "wav", "flac", "ogg", "m4a", "aac", "opus", "aiff", "aif", "alac", "caf", "wma", "ape", "wv", "dsf", "mpc", "ac3", "dts", "mid", "midi"],
            FileKind::Image => &["png", "jpg", "jpeg", "gif", "webp", "bmp", "ico", "tif", "tiff", "svg", "heic", "heif", "avif", "raw", "cr2", "nef", "arw", "raf", "dng", "psd"],
            FileKind::Document => &["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "odt", "rtf"],
            FileKind::Markdown => &["md", "markdown", "mdx"],
            FileKind::Archive => &["zip", "7z", "rar", "tar", "gz", "tgz", "xz", "zst", "bz2", "dmg", "pkg", "iso"],
            FileKind::Code => &["rs", "py", "js", "jsx", "ts", "tsx", "c", "h", "cpp", "hpp", "cc", "m", "mm", "cs", "go", "java", "kt", "swift", "rb", "php", "lua", "zig", "sh", "bash", "zsh", "fish", "ps1", "bat", "cmd", "json", "toml", "yaml", "yml", "xml", "plist", "html", "htm", "css", "scss", "sql", "ini", "cfg", "conf", "env", "txt", "log", "csv", "tsv", "gitignore", "dockerfile", "makefile", "xcconfig", "pbxproj", "pine"],
        }
    }

    /// True if `ext_lower` (lowercase, no leading dot) belongs to this kind.
    pub fn matches_extension(self, ext_lower: &str) -> bool {
        self.extensions().contains(&ext_lower)
    }
}

/// Result of [`parse_file_type_query`]: the kind asked for (if any) and the words left to match names.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileTypeQuery {
    pub kind: Option<FileKind>,
    pub remaining_tokens: Vec<String>,
    /// Comma-separated extensions for `kind` ("" when none), ready for `search::fast_dir_search`.
    pub extensions_csv: String,
}

const NOISE_WORDS: [&str; 9] = ["file", "files", "tệp", "tep", "loại", "loai", "all", "tất", "cả"];
const INTENT_MARKERS: [&str; 6] = ["file", "files", "tệp", "tep", "loại", "loai"];

fn kind_for_token(tok: &str) -> Option<FileKind> {
    use FileKind::*;
    Some(match tok {
        "video" | "videos" | "phim" | "movie" | "movies" | "clip" | "clips" | "kind:video" | "kind:movie" => Video,
        "audio" | "music" | "nhạc" | "nhac" | "song" | "songs" | "kind:audio" | "kind:music" => Audio,
        "image" | "images" | "photo" | "photos" | "picture" | "pictures" | "ảnh" | "anh" | "hình" | "hinh" | "kind:image" | "kind:photo" => Image,
        "pdf" | "pdfs" | "kind:pdf" | "doc" | "docs" | "document" | "documents" | "word" | "office" | "kind:doc" | "kind:document"
        | "excel" | "spreadsheet" | "spreadsheets" | "sheet" | "sheets" | "kind:excel" => Document,
        "markdown" | "md" | "kind:markdown" => Markdown,
        "archive" | "archives" | "zip" | "nén" | "kind:archive" => Archive,
        "code" | "source" | "script" | "scripts" | "kind:code" => Code,
        _ => return None,
    })
}

/// Parses natural English / Vietnamese file-type queries such as `"video files"`, `"phim"`,
/// `"video files 2024"`, `"ảnh"`, `"pdf"`, `"kind:video"`.
///
/// A type filter applies only when the intent is explicit: a `kind:` token, a "file/tệp/loại" word,
/// or a one-word query. Otherwise "Tuan Anh" or "word count" stay plain filename searches.
pub fn parse_file_type_query(raw: &str) -> FileTypeQuery {
    let lower: String = raw.trim().nfc().collect::<String>().to_lowercase();
    let raw_tokens: Vec<String> = lower.split_whitespace().map(str::to_string).collect();
    let mut out = FileTypeQuery { kind: None, remaining_tokens: Vec::new(), extensions_csv: String::new() };
    if raw_tokens.is_empty() {
        return out;
    }
    let explicit = raw_tokens.len() == 1
        || raw_tokens.iter().any(|t| t.starts_with("kind:") || INTENT_MARKERS.contains(&t.as_str()));
    if !explicit {
        out.remaining_tokens = raw_tokens;
        return out;
    }
    let mut detected: Option<FileKind> = None;
    let mut remaining = Vec::new();
    for tok in raw_tokens {
        if detected.is_none() {
            if let Some(k) = kind_for_token(&tok) {
                detected = Some(k);
                continue;
            }
        } else if NOISE_WORDS.contains(&tok.as_str()) {
            continue;
        }
        remaining.push(tok);
    }
    if detected.is_some() {
        // "file video" / "tệp phim": the noise word came before the kind keyword.
        remaining.retain(|t| !NOISE_WORDS.contains(&t.as_str()));
    }
    out.extensions_csv = detected.map(|k| k.extensions().join(",")).unwrap_or_default();
    out.kind = detected;
    out.remaining_tokens = remaining;
    out
}

/// One search hit to export. `path` is absolute.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExportItem {
    pub name: String,
    pub path: String,
    #[serde(default)]
    pub is_dir: bool,
    #[serde(default)]
    pub file_size: Option<u64>,
}

/// An evicted iCloud file: Finder keeps a hidden `.Name.ext.icloud` stub in its place.
pub fn is_icloud_placeholder(path: &str) -> bool {
    path.rsplit(['/', '\\']).next().is_some_and(|n| n.ends_with(".icloud"))
}

/// UTF-8 M3U8 playlist (VLC, IINA, QuickTime, Infuse). Folders and `.icloud` stubs are skipped.
pub fn generate_m3u8(items: &[ExportItem]) -> String {
    let mut lines = vec!["#EXTM3U".to_string()];
    for item in items.iter().filter(|i| !i.is_dir && !is_icloud_placeholder(&i.path)) {
        lines.push(format!("#EXTINF:-1,{}", item.name.replace(['\r', '\n'], " ")));
        lines.push(item.path.clone());
    }
    lines.join("\n") + "\n"
}

/// Human size, same rules as MacExplorer's `formatSize`: "512 B", "1.50 KB", "12.3 MB", "120 GB".
pub fn format_size(bytes: u64) -> String {
    const UNITS: [&str; 5] = ["B", "KB", "MB", "GB", "TB"];
    if bytes < 1024 {
        return format!("{bytes} B");
    }
    let mut val = bytes as f64;
    let mut idx = 0;
    while val >= 1024.0 && idx + 1 < UNITS.len() {
        val /= 1024.0;
        idx += 1;
    }
    if val >= 100.0 {
        format!("{:.0} {}", val, UNITS[idx])
    } else if val >= 10.0 {
        format!("{:.1} {}", val, UNITS[idx])
    } else {
        format!("{:.2} {}", val, UNITS[idx])
    }
}

fn esc(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;").replace('\'', "&#39;")
}

fn is_windows_path(path: &str) -> bool {
    let b = path.as_bytes();
    path.starts_with("\\\\") || (b.len() >= 2 && b[0].is_ascii_alphabetic() && b[1] == b':')
}

fn push_percent_encoded(out: &mut String, s: &str) {
    for b in s.bytes() {
        let keep = b.is_ascii_alphanumeric() || b"-._~!$&'()*+,;=:@/".contains(&b);
        if keep {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
}

/// `file://` URL for an absolute POSIX or Windows path, percent-encoded like Foundation's `URL.absoluteString`.
pub fn file_url(path: &str) -> String {
    let mut out = String::with_capacity(path.len() + 16);
    if let Some(unc) = path.strip_prefix("\\\\") {
        out.push_str("file://");
        let normalized = unc.replace('\\', "/");
        push_percent_encoded(&mut out, &normalized);
    } else if is_windows_path(path) {
        out.push_str("file:///");
        let normalized = path.replace('\\', "/");
        push_percent_encoded(&mut out, &normalized);
    } else {
        out.push_str("file://");
        push_percent_encoded(&mut out, path);
    }
    out
}

fn parent_of(path: &str) -> String {
    if is_windows_path(path) {
        let sep = if path.contains('\\') { '\\' } else { '/' };
        match path.rfind(sep) {
            Some(2) if path.as_bytes().get(1) == Some(&b':') => path[..=2].to_string(),
            Some(i) if i > 0 => path[..i].to_string(),
            _ => String::new(),
        }
    } else {
        match path.rfind('/') {
            Some(0) => "/".to_string(),
            Some(i) => path[..i].to_string(),
            None => String::new(),
        }
    }
}

fn extension_upper(name: &str) -> String {
    match name.rfind('.') {
        Some(i) if i > 0 => name[i + 1..].to_uppercase(),
        _ => String::new(),
    }
}

/// Self-contained HTML5 file list with clickable `file://` links, folder, type and size columns,
/// a live filter box and automatic Light/Dark colours. Every text field is HTML-escaped.
pub fn generate_html_file_list(title: &str, query: &str, base_dir: Option<&str>, items: &[ExportItem]) -> String {
    let files: Vec<&ExportItem> = items.iter().filter(|i| !i.is_dir).collect();
    let total_bytes: u64 = files.iter().map(|i| i.file_size.unwrap_or(0)).sum();
    let root_path = base_dir.unwrap_or("");
    let mut rows = String::with_capacity(files.len() * 200);
    for (idx, item) in files.iter().enumerate() {
        let parent = parent_of(&item.path);
        let folder_label = if !root_path.is_empty() && parent.starts_with(root_path) {
            let rest = &parent[root_path.len()..];
            if rest.is_empty() || root_path.ends_with(['/', '\\']) || rest.starts_with(['/', '\\']) {
                let rel = rest.trim_matches(['/', '\\']);
                if rel.is_empty() { ".".to_string() } else { rel.to_string() }
            } else {
                parent
            }
        } else {
            parent
        };
        let ext = extension_upper(&item.name);
        let size_str = item.file_size.map(format_size).unwrap_or_else(|| "—".to_string());
        rows += &format!(
            r#"<tr>
  <td class="num">{num}</td>
  <td class="name"><a href="{href}">{name}</a></td>
  <td class="folder">{folder}</td>
  <td class="ext">{ext}</td>
  <td class="size">{size}</td>
</tr>
"#,
            num = idx + 1,
            href = esc(&file_url(&item.path)),
            name = esc(&item.name),
            folder = esc(&folder_label),
            ext = esc(if ext.is_empty() { "FILE" } else { &ext }),
            size = esc(&size_str),
        );
    }
    let safe_title = esc(if title.is_empty() { "Search Results" } else { title });
    let safe_root = esc(root_path);
    let root_span = if safe_root.is_empty() { String::new() } else { format!("<span>Folder: <code>{safe_root}</code></span>") };
    format!(
        r#"<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{safe_title}</title>
<style>
  :root {{ --bg:#f8f9fb; --card:#fff; --ink:#111827; --muted:#6b7280; --border:#e5e7eb; --accent:#2563eb; }}
  @media (prefers-color-scheme: dark) {{
    :root {{ --bg:#111318; --card:#1a1d24; --ink:#f3f4f6; --muted:#9ca3af; --border:#2b303b; --accent:#60a5fa; }}
  }}
  body {{ margin:0; padding:24px; font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif; background:var(--bg); color:var(--ink); }}
  .wrap {{ max-width:1120px; margin:0 auto; background:var(--card); border:1px solid var(--border); border-radius:12px; padding:20px 24px; }}
  h1 {{ margin:0 0 6px; font-size:20px; }}
  .meta {{ color:var(--muted); font-size:13px; margin-bottom:16px; display:flex; flex-wrap:wrap; gap:14px; }}
  input[type="search"] {{ width:100%; max-width:380px; padding:8px 12px; border:1px solid var(--border); border-radius:8px; background:var(--bg); color:var(--ink); font-size:14px; margin-bottom:14px; }}
  table {{ width:100%; border-collapse:collapse; font-size:13.5px; }}
  th, td {{ text-align:left; padding:8px 10px; border-bottom:1px solid var(--border); }}
  th {{ font-size:11.5px; text-transform:uppercase; letter-spacing:0.05em; color:var(--muted); }}
  td.num, td.size {{ font-variant-numeric:tabular-nums; color:var(--muted); white-space:nowrap; }}
  td.size, th.size {{ text-align:right; }}
  td.ext {{ font-family:ui-monospace,SFMono-Regular,Menlo,monospace; font-size:11.5px; color:var(--muted); }}
  td.folder {{ color:var(--muted); word-break:break-word; }}
  a {{ color:var(--accent); text-decoration:none; font-weight:500; }}
  a:hover {{ text-decoration:underline; }}
</style>
</head>
<body>
<div class="wrap">
  <h1>{safe_title}</h1>
  <div class="meta">
    <span>Query: <strong>{safe_query}</strong></span>
    <span>Files: <strong>{file_count}</strong></span>
    <span>Total Size: <strong>{total_size}</strong></span>
    {root_span}
  </div>
  <input type="search" id="q" placeholder="Filter list…" oninput="filterRows(this.value)">
  <table>
    <thead><tr><th>#</th><th>Name</th><th>Folder</th><th>Type</th><th class="size">Size</th></tr></thead>
    <tbody id="rows">
{rows}    </tbody>
  </table>
</div>
<script>
function filterRows(v){{
  const q=v.toLowerCase().trim();
  for(const tr of document.querySelectorAll('#rows tr')){{
    tr.style.display=!q||tr.textContent.toLowerCase().includes(q)?'':'none';
  }}
}}
</script>
</body>
</html>"#,
        safe_title = safe_title,
        safe_query = esc(query),
        file_count = files.len(),
        total_size = esc(&format_size(total_bytes)),
        root_span = root_span,
        rows = rows,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_file_type_query_handles_en_vi_and_nfd_vietnamese() {
        let q1 = parse_file_type_query("video files");
        assert_eq!(q1.kind, Some(FileKind::Video));
        assert!(q1.remaining_tokens.is_empty());
        assert!(q1.extensions_csv.contains("mp4"));

        let q2 = parse_file_type_query("video files 2024");
        assert_eq!(q2.kind, Some(FileKind::Video));
        assert_eq!(q2.remaining_tokens, vec!["2024"]);

        let q_prefix = parse_file_type_query("tệp phim tết");
        assert_eq!(q_prefix.kind, Some(FileKind::Video));
        assert_eq!(q_prefix.remaining_tokens, vec!["tết"]);

        // NFD decomposed Vietnamese ("ảnh", "tệp phim", "nhạc") must match identically to NFC
        let q_nfd_single = parse_file_type_query("a\u{0309}nh");
        assert_eq!(q_nfd_single.kind, Some(FileKind::Image));
        assert!(q_nfd_single.remaining_tokens.is_empty());

        let q_nfd_multi = parse_file_type_query("te\u{0323}\u{0302}p a\u{0309}nh 2025");
        assert_eq!(q_nfd_multi.kind, Some(FileKind::Image));
        assert_eq!(q_nfd_multi.remaining_tokens, vec!["2025"]);

        // Ordinary names containing type keywords must stay plain filename searches
        let q_name = parse_file_type_query("Tuan Anh");
        assert_eq!(q_name.kind, None);
        assert_eq!(q_name.remaining_tokens, vec!["tuan", "anh"]);

        let q_word = parse_file_type_query("word count");
        assert_eq!(q_word.kind, None);
        assert_eq!(q_word.remaining_tokens, vec!["word", "count"]);

        let q_kind = parse_file_type_query("kind:pdf report");
        assert_eq!(q_kind.kind, Some(FileKind::Document));
        assert_eq!(q_kind.remaining_tokens, vec!["report"]);
    }

    #[test]
    fn generate_m3u8_skips_dirs_icloud_and_strips_newlines() {
        let items = vec![
            ExportItem {
                name: "Clip\nOne\r.mp4".into(),
                path: "/tmp/Clip One.mp4".into(),
                is_dir: false,
                file_size: Some(100),
            },
            ExportItem {
                name: ".Evicted.mp4.icloud".into(),
                path: "/tmp/.Evicted.mp4.icloud".into(),
                is_dir: false,
                file_size: Some(50),
            },
            ExportItem {
                name: "Folder".into(),
                path: "/tmp/Folder".into(),
                is_dir: true,
                file_size: None,
            },
        ];
        let m3u8 = generate_m3u8(&items);
        assert_eq!(m3u8, "#EXTM3U\n#EXTINF:-1,Clip One .mp4\n/tmp/Clip One.mp4\n");
    }

    #[test]
    fn file_url_handles_posix_and_windows_paths() {
        assert_eq!(
            file_url("/tmp/Năm 2025/Clip #1 & <b>.mp4"),
            "file:///tmp/N%C4%83m%202025/Clip%20%231%20&%20%3Cb%3E.mp4"
        );
        assert_eq!(
            file_url(r"C:\Users\Phi\Đà Lạt\clip #1.mp4"),
            "file:///C:/Users/Phi/%C4%90%C3%A0%20L%E1%BA%A1t/clip%20%231.mp4"
        );
        assert_eq!(
            file_url(r"\\nas\Media\clip 1.mp4"),
            "file://nas/Media/clip%201.mp4"
        );
    }

    #[test]
    fn generate_html_escapes_xss_and_handles_windows_base_dir() {
        let items = vec![ExportItem {
            name: r#"A&B <script>"x"</script>.mp4"#.into(),
            path: r#"C:\Videos\Sub\A&B <script>"x"</script>.mp4"#.into(),
            is_dir: false,
            file_size: Some(1536),
        }];
        let html = generate_html_file_list(
            "<img src=x onerror=alert(1)>",
            "<script>alert(1)</script>",
            Some(r"C:\Videos"),
            &items,
        );
        assert!(!html.contains("<script>alert(1)</script>"));
        assert!(!html.contains("<img src=x"));
        assert!(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"));
        assert!(html.contains("<td class=\"folder\">Sub</td>"));
        assert!(html.contains("<td class=\"size\">1.50 KB</td>"));
        assert!(html.contains("href=\"file:///C:/Videos/Sub/"));
    }
}
