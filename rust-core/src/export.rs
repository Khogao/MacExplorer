//! Shared file-type query parsing and search-result export (M3U8 playlist, HTML list).
//! Ported from MacExplorer Swift (`SearchIndexer.parseFileTypeQuery`,
//! `PowerToolsEngine.generateM3U8Playlist` / `generateHTMLFileList`) so Rustplorer can use them;
//! the Swift app calls these through the FFI and its tests check the output.

use serde::{Deserialize, Serialize};
use std::path::Path;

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
    let lower = raw.trim().to_lowercase();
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
    Path::new(path).file_name().is_some_and(|n| n.to_string_lossy().ends_with(".icloud"))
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

/// `file://` URL for an absolute POSIX path, percent-encoded like Foundation's `URL.absoluteString`.
pub fn file_url(path: &str) -> String {
    let mut out = String::from("file://");
    for b in path.bytes() {
        let keep = b.is_ascii_alphanumeric() || b"-._~!$&'()*+,;=:@/".contains(&b);
        if keep {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn parent_of(path: &str) -> String {
    match path.rfind('/') {
        Some(0) => "/".to_string(),
        Some(i) => path[..i].to_string(),
        None => String::new(),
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
            let rel = parent[root_path.len()..].trim_matches('/');
            if rel.is_empty() { ".".to_string() } else { rel.to_string() }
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
