//! Text-only e-book preview (EPUB, FB2, MOBI/AZW/AZW3): metadata, cover and the first chapters.
//! Book markup is reduced to plain text — no HTML/CSS/JS is ever rendered — so previews are safe
//! and identical on macOS and Windows. Every read is bounded (zip-bomb / huge-file guards).

use crate::search::{decode_xml_entities, zip_entry_count};
use serde::Serialize;
use std::fs::File;
use std::io::Read;
use std::path::Path;

const MAX_EPUB_FILE_BYTES: u64 = 300 * 1024 * 1024;
const MAX_FB2_FILE_BYTES: u64 = 64 * 1024 * 1024;
const MAX_MOBI_RECORD_BYTES: u64 = 4 * 1024 * 1024; // header/text records are ~4 KB; covers are capped below
const MAX_ZIP_ENTRIES: u64 = 20_000;
const MAX_PART_BYTES: u64 = 4 * 1024 * 1024; // decompressed bytes per EPUB part
const MAX_COVER_BYTES: usize = 3 * 1024 * 1024;
const MAX_CHAPTERS: usize = 60;
const MAX_MOBI_TEXT_BYTES: usize = 8 * 1024 * 1024; // decompressed MOBI markup read for a preview

#[derive(Debug, Clone, Default, Serialize)]
pub struct EbookChapter {
    pub title: String,
    pub text: String,
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct EbookPreview {
    pub format: String,
    pub title: String,
    pub authors: Vec<String>,
    pub language: String,
    pub publisher: String,
    pub description: String,
    pub cover_base64: Option<String>,
    pub cover_mime: String,
    pub chapters: Vec<EbookChapter>,
    /// Text was cut at `max_chars` or `MAX_CHAPTERS`.
    pub truncated: bool,
    /// DRM-encrypted (MOBI/AZW): metadata only.
    pub drm: bool,
    /// Set when the file could not be read as an e-book.
    pub error: Option<String>,
}

/// Builds a preview for `.epub`, `.fb2`, `.mobi`, `.azw`, `.azw3`, `.prc`; `max_chars` bounds the chapter text.
pub fn extract_ebook_preview(path: &Path, max_chars: usize) -> EbookPreview {
    let ext = path.extension().and_then(|e| e.to_str()).map(str::to_lowercase).unwrap_or_default();
    let max_chars = max_chars.clamp(1_000, 2_000_000);
    let result = match ext.as_str() {
        "epub" => epub_preview(path, max_chars),
        "fb2" => fb2_preview(path, max_chars),
        "mobi" | "azw" | "azw3" | "prc" => mobi_preview(path, max_chars),
        _ => Err("Unsupported e-book format".to_string()),
    };
    let mut p = result.unwrap_or_else(|e| EbookPreview { error: Some(e), ..Default::default() });
    if p.format.is_empty() {
        p.format = ext.to_uppercase();
    }
    if p.title.trim().is_empty() {
        p.title = path.file_stem().and_then(|s| s.to_str()).unwrap_or("").to_string();
    }
    p
}

// ---------- tiny XML/HTML tokenizer ----------

enum Tok<'a> {
    Start { name: &'a str, attrs: &'a str, self_closing: bool },
    End { name: &'a str },
    Text(&'a str),
}

/// Lowercased local name (`dc:title` → `title`).
fn local(name: &str) -> String {
    name.rsplit(':').next().unwrap_or(name).to_ascii_lowercase()
}

fn tokens(xml: &str) -> Vec<Tok<'_>> {
    let mut out = Vec::new();
    let mut i = 0usize;
    while i < xml.len() {
        let Some(lt) = xml[i..].find('<').map(|p| p + i) else {
            out.push(Tok::Text(&xml[i..]));
            break;
        };
        if lt > i {
            out.push(Tok::Text(&xml[i..lt]));
        }
        let rest = &xml[lt..];
        // Comments, CDATA, processing instructions, doctype.
        if let Some(body) = rest.strip_prefix("<!--") {
            i = body.find("-->").map(|p| lt + 4 + p + 3).unwrap_or(xml.len());
            continue;
        }
        if let Some(body) = rest.strip_prefix("<![CDATA[") {
            let end = body.find("]]>").unwrap_or(body.len());
            out.push(Tok::Text(&body[..end]));
            i = lt + 9 + end + 3;
            continue;
        }
        let Some(gt) = rest.find('>') else { break };
        let inner = &rest[1..gt];
        i = lt + gt + 1;
        if inner.starts_with('?') || inner.starts_with('!') {
            continue;
        }
        if let Some(name) = inner.strip_prefix('/') {
            out.push(Tok::End { name: name.trim() });
            continue;
        }
        let self_closing = inner.ends_with('/');
        let inner = inner.trim_end_matches('/');
        let (name, attrs) = match inner.find(|c: char| c.is_whitespace()) {
            Some(p) => (&inner[..p], &inner[p..]),
            None => (inner, ""),
        };
        out.push(Tok::Start { name, attrs, self_closing });
    }
    out
}

/// Value of attribute `key` (local name, case-insensitive) in a raw attribute string.
fn attr(attrs: &str, key: &str) -> Option<String> {
    let mut rest = attrs;
    while let Some(eq) = rest.find('=') {
        let name = rest[..eq].split_whitespace().last().unwrap_or("");
        let after = rest[eq + 1..].trim_start();
        let quote = after.chars().next()?;
        if quote != '"' && quote != '\'' {
            return None;
        }
        let end = after[1..].find(quote)?;
        let value = &after[1..1 + end];
        if local(name) == key {
            let mut out = String::new();
            decode_xml_entities(value, &mut out);
            return Some(out);
        }
        rest = &after[1 + end + 1..];
    }
    None
}

fn text_of(s: &str) -> String {
    let mut out = String::new();
    decode_xml_entities(s, &mut out);
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// HTML/XHTML/MOBI markup → readable text with paragraph breaks. Skips head/script/style.
/// Returns (text, first heading).
fn html_to_text(html: &str) -> (String, String) {
    let mut out = String::new();
    let mut heading = String::new();
    let mut in_heading = false;
    let mut skip_depth = 0usize;
    let mut pending_space = false;
    for t in tokens(html) {
        match t {
            Tok::Start { name, self_closing, .. } => {
                let n = local(name);
                match n.as_str() {
                    "head" | "script" | "style" | "title" if !self_closing => skip_depth += 1,
                    "br" | "pagebreak" => push_break(&mut out),
                    "h1" | "h2" | "h3" if heading.is_empty() && !self_closing => in_heading = true,
                    _ => {}
                }
                if is_block(&n) {
                    push_break(&mut out);
                }
            }
            Tok::End { name } => {
                let n = local(name);
                match n.as_str() {
                    "head" | "script" | "style" | "title" => skip_depth = skip_depth.saturating_sub(1),
                    "h1" | "h2" | "h3" => in_heading = false,
                    _ => {}
                }
                if is_block(&n) {
                    push_break(&mut out);
                }
            }
            Tok::Text(s) if skip_depth == 0 => {
                let mut decoded = String::new();
                decode_xml_entities(s, &mut decoded);
                for ch in decoded.chars() {
                    if ch.is_whitespace() {
                        pending_space = true;
                        continue;
                    }
                    if pending_space && !out.is_empty() && !out.ends_with('\n') {
                        out.push(' ');
                    }
                    if in_heading {
                        if pending_space && !heading.is_empty() {
                            heading.push(' ');
                        }
                        heading.push(ch);
                    }
                    pending_space = false;
                    out.push(ch);
                }
            }
            Tok::Text(_) => {}
        }
    }
    (out.trim().to_string(), heading.trim().to_string())
}

fn is_block(n: &str) -> bool {
    matches!(
        n,
        "p" | "div" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "li" | "tr" | "blockquote" | "section"
            | "article" | "pre" | "hr" | "dt" | "dd" | "table" | "ul" | "ol"
    )
}

fn push_break(out: &mut String) {
    if !out.is_empty() && !out.ends_with("\n\n") {
        if out.ends_with('\n') {
            out.push('\n');
        } else {
            out.push_str("\n\n");
        }
    }
}

/// Appends chapters until `max_chars`; returns false once the budget is spent.
fn push_chapter(p: &mut EbookPreview, title: String, text: String, used: &mut usize, max_chars: usize) -> bool {
    if text.trim().is_empty() {
        return true;
    }
    if p.chapters.len() >= MAX_CHAPTERS || *used >= max_chars {
        p.truncated = true;
        return false;
    }
    let room = max_chars - *used;
    let count = text.chars().count();
    let text = if count > room {
        p.truncated = true;
        let mut t: String = text.chars().take(room).collect();
        t.push('…');
        t
    } else {
        text
    };
    *used += count.min(room);
    p.chapters.push(EbookChapter { title, text });
    *used < max_chars
}

fn base64(bytes: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for c in bytes.chunks(3) {
        let n = (u32::from(c[0]) << 16) | (u32::from(*c.get(1).unwrap_or(&0)) << 8) | u32::from(*c.get(2).unwrap_or(&0));
        out.push(T[(n >> 18) as usize & 63] as char);
        out.push(T[(n >> 12) as usize & 63] as char);
        out.push(if c.len() > 1 { T[(n >> 6) as usize & 63] as char } else { '=' });
        out.push(if c.len() > 2 { T[n as usize & 63] as char } else { '=' });
    }
    out
}

fn image_mime(bytes: &[u8]) -> &'static str {
    match bytes {
        [0xFF, 0xD8, ..] => "image/jpeg",
        [0x89, b'P', b'N', b'G', ..] => "image/png",
        [b'G', b'I', b'F', ..] => "image/gif",
        [b'R', b'I', b'F', b'F', _, _, _, _, b'W', b'E', b'B', b'P', ..] => "image/webp",
        _ => "",
    }
}

fn set_cover(p: &mut EbookPreview, bytes: &[u8]) {
    let mime = image_mime(bytes);
    if !mime.is_empty() && bytes.len() <= MAX_COVER_BYTES {
        p.cover_base64 = Some(base64(bytes));
        p.cover_mime = mime.to_string();
    }
}

// ---------- EPUB ----------

/// An EPUB is a zip file, or (Apple Books) the same tree unpacked into a `.epub` folder.
enum EpubSource {
    Zip(Box<zip::ZipArchive<File>>),
    Dir(std::path::PathBuf),
}

impl EpubSource {
    fn read(&mut self, name: &str, limit: u64) -> Option<Vec<u8>> {
        let mut buf = Vec::new();
        match self {
            EpubSource::Zip(archive) => {
                archive.by_name(name).ok()?.take(limit).read_to_end(&mut buf).ok()?;
            }
            EpubSource::Dir(root) => {
                // `name` never holds `..` (see `resolve_href`); still refuse symlinks leaving the book folder.
                let full = root.join(name).canonicalize().ok()?;
                if !full.starts_with(root.as_path()) || !full.is_file() {
                    return None;
                }
                File::open(full).ok()?.take(limit).read_to_end(&mut buf).ok()?;
            }
        }
        Some(buf)
    }
}

/// Joins an OPF-relative href onto the OPF directory, resolving `..` and `%xx`.
fn resolve_href(base_dir: &str, href: &str) -> String {
    let href = href.split('#').next().unwrap_or("");
    let decoded = percent_decode(href);
    let mut parts: Vec<&str> = if decoded.starts_with('/') { Vec::new() } else { base_dir.split('/').filter(|s| !s.is_empty()).collect() };
    for seg in decoded.split('/') {
        match seg {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            s => parts.push(s),
        }
    }
    parts.join("/")
}

fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            let hex = |c: u8| (c as char).to_digit(16);
            if let (Some(h), Some(l)) = (hex(b[i + 1]), hex(b[i + 2])) {
                out.push((h * 16 + l) as u8);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn epub_preview(path: &Path, max_chars: usize) -> Result<EbookPreview, String> {
    let mut zip = if path.is_dir() {
        EpubSource::Dir(path.canonicalize().map_err(|e| e.to_string())?)
    } else {
        let mut f = File::open(path).map_err(|e| e.to_string())?;
        if f.metadata().map_err(|e| e.to_string())?.len() > MAX_EPUB_FILE_BYTES {
            return Err("E-book is too large to preview".into());
        }
        if zip_entry_count(&mut f).is_none_or(|n| n > MAX_ZIP_ENTRIES) {
            return Err("Not a valid EPUB (zip) file".into());
        }
        EpubSource::Zip(Box::new(zip::ZipArchive::new(f).map_err(|_| "Not a valid EPUB (zip) file".to_string())?))
    };
    let container = zip.read("META-INF/container.xml", MAX_PART_BYTES).ok_or("EPUB has no META-INF/container.xml")?;
    let container = String::from_utf8_lossy(&container);
    let opf_path = tokens(&container)
        .iter()
        .find_map(|t| match t {
            Tok::Start { name, attrs, .. } if local(name) == "rootfile" => attr(attrs, "full-path"),
            _ => None,
        })
        .ok_or("EPUB container names no package file")?;
    let opf = zip.read(&opf_path, MAX_PART_BYTES).ok_or("EPUB package file is missing")?;
    let opf = String::from_utf8_lossy(&opf).into_owned();
    let base_dir = opf_path.rsplit_once('/').map(|(d, _)| d.to_string()).unwrap_or_default();

    let mut p = EbookPreview { format: "EPUB".into(), ..Default::default() };
    let mut manifest: Vec<(String, String, String, String)> = Vec::new(); // id, href, media-type, properties
    let mut spine: Vec<String> = Vec::new();
    let mut cover_id = String::new();
    let mut current: Option<String> = None;
    let mut buf = String::new();
    for t in tokens(&opf) {
        match t {
            Tok::Start { name, attrs, self_closing } => {
                let n = local(name);
                match n.as_str() {
                    "item" => manifest.push((
                        attr(attrs, "id").unwrap_or_default(),
                        attr(attrs, "href").unwrap_or_default(),
                        attr(attrs, "media-type").unwrap_or_default(),
                        attr(attrs, "properties").unwrap_or_default(),
                    )),
                    "itemref" => spine.extend(attr(attrs, "idref")),
                    "meta" if attr(attrs, "name").as_deref() == Some("cover") => cover_id = attr(attrs, "content").unwrap_or_default(),
                    "title" | "creator" | "language" | "publisher" | "description" if !self_closing => {
                        current = Some(n);
                        buf.clear();
                    }
                    _ => {}
                }
            }
            Tok::Text(s) if current.is_some() => buf.push_str(s),
            Tok::End { name } if current.as_deref() == Some(local(name).as_str()) => {
                {
                    let v = text_of(&buf);
                    match current.as_deref() {
                        Some("title") if p.title.is_empty() => p.title = v,
                        Some("creator") if !v.is_empty() => p.authors.push(v),
                        Some("language") if p.language.is_empty() => p.language = v,
                        Some("publisher") if p.publisher.is_empty() => p.publisher = v,
                        Some("description") if p.description.is_empty() => p.description = html_to_text(&v).0,
                        _ => {}
                    }
                    current = None;
                }
            }
            _ => {}
        }
    }

    let cover_href = manifest
        .iter()
        .find(|(_, _, _, props)| props.split_whitespace().any(|x| x == "cover-image"))
        .or_else(|| manifest.iter().find(|(id, _, mt, _)| !cover_id.is_empty() && *id == cover_id && mt.starts_with("image/")))
        .or_else(|| {
            manifest.iter().find(|(id, href, mt, _)| {
                mt.starts_with("image/") && (id.to_lowercase().contains("cover") || href.to_lowercase().contains("cover"))
            })
        })
        .map(|(_, href, _, _)| resolve_href(&base_dir, href));
    if let Some(href) = cover_href {
        if let Some(bytes) = zip.read(&href, MAX_COVER_BYTES as u64 + 1) {
            set_cover(&mut p, &bytes);
        }
    }

    let mut used = 0usize;
    for idref in spine {
        let Some((_, href, mt, _)) = manifest.iter().find(|(id, ..)| *id == idref) else { continue };
        if !(mt.contains("html") || mt.contains("xml")) {
            continue;
        }
        let Some(bytes) = zip.read(&resolve_href(&base_dir, href), MAX_PART_BYTES) else { continue };
        let (text, heading) = html_to_text(&String::from_utf8_lossy(&bytes));
        if !push_chapter(&mut p, heading, text, &mut used, max_chars) {
            break;
        }
    }
    Ok(p)
}

// ---------- FB2 ----------

fn fb2_preview(path: &Path, max_chars: usize) -> Result<EbookPreview, String> {
    let f = File::open(path).map_err(|e| e.to_string())?;
    if f.metadata().map_err(|e| e.to_string())?.len() > MAX_FB2_FILE_BYTES {
        return Err("E-book is too large to preview".into());
    }
    let mut bytes = Vec::new();
    f.take(MAX_FB2_FILE_BYTES).read_to_end(&mut bytes).map_err(|e| e.to_string())?;
    let xml = String::from_utf8_lossy(&bytes);
    let mut p = EbookPreview { format: "FB2".into(), ..Default::default() };

    let toks = tokens(&xml);
    let mut stack: Vec<String> = Vec::new();
    let mut author = [String::new(), String::new(), String::new()];
    let mut cover_ref = String::new();
    let mut binaries: Vec<(String, String)> = Vec::new(); // id, base64
    let mut binary_id: Option<String> = None;
    // body sections → chapters
    let mut body_depth = 0usize;
    let mut chapter_title = String::new();
    let mut chapter_text = String::new();
    let mut in_section_title = false;
    let mut used = 0usize;
    let mut budget_left = true;

    for t in toks {
        match t {
            Tok::Start { name, attrs, self_closing } => {
                let n = local(name);
                if n == "image" && stack.iter().any(|s| s == "coverpage") {
                    cover_ref = attr(attrs, "href").unwrap_or_default().trim_start_matches('#').to_string();
                }
                if n == "binary" && !self_closing {
                    binary_id = attr(attrs, "id");
                }
                if self_closing {
                    if n == "empty-line" && body_depth > 0 {
                        chapter_text.push('\n');
                    }
                    continue;
                }
                if n == "body" {
                    body_depth += 1;
                }
                // A new top-level section closes the previous chapter.
                if n == "section" && body_depth == 1 && stack.last().map(String::as_str) == Some("body") && budget_left {
                    let (t, x) = (std::mem::take(&mut chapter_title), std::mem::take(&mut chapter_text));
                    budget_left = push_chapter(&mut p, t, x.trim().to_string(), &mut used, max_chars);
                }
                if n == "title" && body_depth > 0 {
                    in_section_title = true;
                }
                stack.push(n);
            }
            Tok::End { name } => {
                let n = local(name);
                if n == "p" && body_depth > 0 {
                    if in_section_title {
                        if !chapter_title.is_empty() {
                            chapter_title.push(' ');
                        }
                    } else {
                        chapter_text.push_str("\n\n");
                    }
                }
                if n == "title" {
                    in_section_title = false;
                }
                if n == "author" && stack.iter().any(|s| s == "title-info") {
                    let full = author.iter().filter(|s| !s.is_empty()).cloned().collect::<Vec<_>>().join(" ");
                    if !full.is_empty() {
                        p.authors.push(full);
                    }
                    author = Default::default();
                }
                if n == "binary" {
                    binary_id = None;
                }
                if n == "body" {
                    body_depth = body_depth.saturating_sub(1);
                }
                if let Some(pos) = stack.iter().rposition(|s| *s == n) {
                    stack.truncate(pos);
                }
            }
            Tok::Text(s) => {
                let top = stack.last().map(String::as_str).unwrap_or("");
                let in_title_info = stack.iter().any(|s| s == "title-info");
                if let Some(id) = &binary_id {
                    if binaries.iter().map(|(_, b)| b.len()).sum::<usize>() < MAX_COVER_BYTES * 2 {
                        binaries.push((id.clone(), s.split_whitespace().collect()));
                    }
                    continue;
                }
                if in_title_info {
                    let v = text_of(s);
                    match top {
                        "book-title" if p.title.is_empty() => p.title = v,
                        "first-name" => author[0] = v,
                        "middle-name" => author[1] = v,
                        "last-name" => author[2] = v,
                        "lang" if p.language.is_empty() => p.language = v,
                        "p" if stack.iter().any(|s| s == "annotation") => {
                            if !p.description.is_empty() {
                                p.description.push('\n');
                            }
                            p.description.push_str(&v);
                        }
                        _ => {}
                    }
                    continue;
                }
                if stack.iter().any(|s| s == "publish-info") && top == "publisher" && p.publisher.is_empty() {
                    p.publisher = text_of(s);
                }
                if body_depth > 0 && budget_left {
                    let v = text_of(s);
                    if v.is_empty() {
                        continue;
                    }
                    let target = if in_section_title { &mut chapter_title } else { &mut chapter_text };
                    if !target.is_empty() && !target.ends_with('\n') && !target.ends_with(' ') {
                        target.push(' ');
                    }
                    target.push_str(&v);
                }
            }
        }
    }
    if budget_left {
        push_chapter(&mut p, chapter_title, chapter_text.trim().to_string(), &mut used, max_chars);
    }
    if !cover_ref.is_empty() {
        if let Some((_, b64)) = binaries.iter().find(|(id, _)| *id == cover_ref) {
            if b64.len() <= MAX_COVER_BYTES * 4 / 3 + 4 {
                p.cover_base64 = Some(b64.clone());
                p.cover_mime = base64_prefix_mime(b64).to_string();
            }
        }
    }
    if p.title.is_empty() && p.chapters.is_empty() {
        return Err("Not a valid FB2 file".into());
    }
    Ok(p)
}

fn base64_prefix_mime(b64: &str) -> &'static str {
    if b64.starts_with("/9j/") {
        "image/jpeg"
    } else if b64.starts_with("iVBOR") {
        "image/png"
    } else if b64.starts_with("R0lG") {
        "image/gif"
    } else {
        "image/jpeg"
    }
}

// ---------- MOBI / AZW / AZW3 ----------

fn be16(b: &[u8], at: usize) -> Option<u16> {
    Some(u16::from_be_bytes([*b.get(at)?, *b.get(at + 1)?]))
}

fn be32(b: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_be_bytes([*b.get(at)?, *b.get(at + 1)?, *b.get(at + 2)?, *b.get(at + 3)?]))
}

/// PalmDOC (LZ77-style) decompression of one text record.
pub(crate) fn palmdoc_decompress(src: &[u8], out: &mut Vec<u8>) {
    let start = out.len();
    let mut i = 0usize;
    while i < src.len() {
        let c = src[i];
        i += 1;
        match c {
            0x01..=0x08 => {
                let n = c as usize;
                let end = (i + n).min(src.len());
                out.extend_from_slice(&src[i..end]);
                i = end;
            }
            0x00 | 0x09..=0x7F => out.push(c),
            0x80..=0xBF => {
                let Some(&next) = src.get(i) else { break };
                i += 1;
                let pair = (u16::from(c) << 8) | u16::from(next);
                let dist = usize::from((pair >> 3) & 0x07FF);
                let len = usize::from(pair & 7) + 3;
                if dist == 0 || dist > out.len() - start {
                    break; // corrupt back-reference
                }
                for _ in 0..len {
                    let b = out[out.len() - dist];
                    out.push(b);
                }
            }
            0xC0..=0xFF => {
                out.push(b' ');
                out.push(c ^ 0x80);
            }
        }
    }
}

/// Size of trailing per-record entries (MOBI "extra data flags") to strip before decompression.
fn trailing_size(rec: &[u8], flags: u16) -> usize {
    let mut size = 0usize;
    let mut end = rec.len();
    for bit in 1..16 {
        if flags & (1 << bit) == 0 {
            continue;
        }
        // Backward-encoded variable-length integer at the end of the remaining data.
        let mut value = 0usize;
        let mut shift = 0;
        let mut pos = end;
        while pos > 0 && shift < 28 {
            pos -= 1;
            let b = rec[pos];
            value |= usize::from(b & 0x7F) << shift;
            shift += 7;
            if b & 0x80 != 0 {
                break;
            }
        }
        if value == 0 || value > end {
            return rec.len();
        }
        end -= value;
        size += value;
    }
    if flags & 1 != 0 && end > 0 {
        size += usize::from(rec[end - 1] & 3) + 1;
    }
    size.min(rec.len())
}

fn decode_cp1252(b: &[u8]) -> String {
    const HI: [char; 32] = [
        '€', '\u{81}', '‚', 'ƒ', '„', '…', '†', '‡', 'ˆ', '‰', 'Š', '‹', 'Œ', '\u{8d}', 'Ž', '\u{8f}', '\u{90}', '‘', '’',
        '“', '”', '•', '–', '—', '˜', '™', 'š', '›', 'œ', '\u{9d}', 'ž', 'Ÿ',
    ];
    b.iter()
        .map(|&c| if (0x80..0xA0).contains(&c) { HI[usize::from(c - 0x80)] } else { char::from(c) })
        .collect()
}

/// PalmDB records read on demand, so a 300 MB AZW3 full of images costs only the records a preview needs.
struct PalmDb {
    file: File,
    len: u64,
    offsets: Vec<u64>,
}

impl PalmDb {
    fn open(path: &Path) -> Option<PalmDb> {
        let mut file = File::open(path).ok()?;
        let len = file.metadata().ok()?.len();
        let mut head = [0u8; 78];
        file.read_exact(&mut head).ok()?;
        if &head[60..68] != b"BOOKMOBI" && &head[60..68] != b"TEXtREAd" {
            return None;
        }
        let n = usize::from(be16(&head, 76)?);
        let mut table = vec![0u8; n * 8];
        file.read_exact(&mut table).ok()?;
        let offsets = (0..n).filter_map(|i| be32(&table, i * 8).map(u64::from)).collect();
        Some(PalmDb { file, len, offsets })
    }

    /// Record `i`, or `None` if it is missing, malformed or larger than `MAX_MOBI_RECORD_BYTES`.
    fn rec(&mut self, i: usize) -> Option<Vec<u8>> {
        use std::io::{Seek, SeekFrom};
        let start = *self.offsets.get(i)?;
        let end = self.offsets.get(i + 1).copied().unwrap_or(self.len);
        if start > end || end > self.len || end - start > MAX_MOBI_RECORD_BYTES {
            return None;
        }
        self.file.seek(SeekFrom::Start(start)).ok()?;
        let mut buf = vec![0u8; (end - start) as usize];
        self.file.read_exact(&mut buf).ok()?;
        Some(buf)
    }
}

fn mobi_preview(path: &Path, max_chars: usize) -> Result<EbookPreview, String> {
    let bad = || "Not a valid MOBI/AZW file".to_string();
    let mut db = PalmDb::open(path).ok_or_else(bad)?;
    let n_rec = db.offsets.len();
    let r0 = db.rec(0).ok_or_else(bad)?;
    let r0 = r0.as_slice();
    let compression = be16(r0, 0).ok_or_else(bad)?;
    let text_records = usize::from(be16(r0, 8).ok_or_else(bad)?);
    let encryption = be16(r0, 12).unwrap_or(0);

    let mut p = EbookPreview { format: "MOBI".into(), drm: encryption != 0, ..Default::default() };
    let mut utf8 = true;
    let mut extra_flags = 0u16;
    if r0.get(16..20) == Some(b"MOBI") {
        let header_len = be32(r0, 20).unwrap_or(0) as usize;
        utf8 = be32(r0, 28) == Some(65001);
        if be32(r0, 104).is_some_and(|v| v >= 8) || path.extension().is_some_and(|e| e.eq_ignore_ascii_case("azw3")) {
            p.format = "AZW3".into();
        }
        let first_image = be32(r0, 108).unwrap_or(u32::MAX);
        if header_len >= 0xE4 {
            extra_flags = be16(r0, 0xF2).unwrap_or(0);
        }
        let name_off = be32(r0, 84).unwrap_or(0) as usize;
        let name_len = be32(r0, 88).unwrap_or(0) as usize;
        if let Some(raw) = r0.get(name_off..name_off.saturating_add(name_len)) {
            p.title = if utf8 { String::from_utf8_lossy(raw).into_owned() } else { decode_cp1252(raw) };
        }
        // EXTH metadata block follows the MOBI header.
        if be32(r0, 0x80).is_some_and(|f| f & 0x40 != 0) {
            let base = 16 + header_len;
            if r0.get(base..base + 4) == Some(b"EXTH") {
                let count = be32(r0, base + 8).unwrap_or(0) as usize;
                let mut at = base + 12;
                for _ in 0..count.min(1_000) {
                    let (Some(kind), Some(rlen)) = (be32(r0, at), be32(r0, at + 4)) else { break };
                    let rlen = rlen as usize;
                    if rlen < 8 || at + rlen > r0.len() {
                        break;
                    }
                    let body = &r0[at + 8..at + rlen];
                    let s = || if utf8 { String::from_utf8_lossy(body).into_owned() } else { decode_cp1252(body) };
                    match kind {
                        100 => p.authors.push(s()),
                        101 if p.publisher.is_empty() => p.publisher = s(),
                        103 if p.description.is_empty() => p.description = html_to_text(&s()).0,
                        503 => p.title = s(),
                        524 if p.language.is_empty() => p.language = s(),
                        201 => {
                            if let (Some(off), true) = (be32(body, 0), first_image != u32::MAX) {
                                if let Some(img) = db.rec((first_image as usize).saturating_add(off as usize)) {
                                    set_cover(&mut p, &img);
                                }
                            }
                        }
                        _ => {}
                    }
                    at += rlen;
                }
            }
        }
    }
    p.authors.dedup();
    if p.drm {
        p.error = Some("This book is DRM-protected; only its details can be shown.".into());
        return Ok(p);
    }
    if compression != 1 && compression != 2 {
        p.error = Some("This book uses HUFF/CDIC compression; text preview is not supported.".into());
        return Ok(p);
    }
    let mut markup = Vec::new();
    for i in 1..=text_records.min(n_rec.saturating_sub(1)) {
        if markup.len() >= MAX_MOBI_TEXT_BYTES || markup.len() >= max_chars.saturating_mul(6) {
            p.truncated = true;
            break;
        }
        let Some(r) = db.rec(i) else { break };
        let body = &r[..r.len() - trailing_size(&r, extra_flags)];
        if compression == 2 {
            palmdoc_decompress(body, &mut markup);
        } else {
            markup.extend_from_slice(body);
        }
    }
    let html = if utf8 { String::from_utf8_lossy(&markup).into_owned() } else { decode_cp1252(&markup) };
    // MOBI6 marks chapters with <mbp:pagebreak/>; AZW3 has none, so it reads as one flow.
    let mut used = 0usize;
    for (i, part) in html.split("<mbp:pagebreak").enumerate() {
        // Every part after the first starts with the rest of the pagebreak tag ("/>").
        let part = if i == 0 { part } else { part.split_once('>').map_or("", |(_, rest)| rest) };
        let (text, heading) = html_to_text(part);
        if !push_chapter(&mut p, heading, text, &mut used, max_chars) {
            break;
        }
    }
    Ok(p)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_dir(tag: &str) -> std::path::PathBuf {
        let ts = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
        let dir = std::env::temp_dir().join(format!("explorer_core_ebook_{tag}_{ts}"));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    const PNG_1PX: &[u8] = &[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0,
        0x1F, 0x15, 0xC4, 0x89,
    ];

    #[test]
    fn epub_metadata_cover_and_spine_order() {
        let dir = temp_dir("epub");
        let path = dir.join("Truyện Kiều.epub");
        let mut zw = zip::ZipWriter::new(File::create(&path).unwrap());
        let o = zip::write::SimpleFileOptions::default();
        let parts: Vec<(&str, Vec<u8>)> = vec![
            ("mimetype", b"application/epub+zip".to_vec()),
            ("META-INF/container.xml", br#"<container><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#.to_vec()),
            ("OEBPS/content.opf", r#"<package><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:title>Truyện Kiều</dc:title><dc:creator>Nguyễn Du</dc:creator><dc:language>vi</dc:language>
                <dc:publisher>NXB Văn Học</dc:publisher><dc:description>&lt;p&gt;Kiệt tác &amp;amp; thơ lục bát&lt;/p&gt;</dc:description>
                <meta name="cover" content="cov"/></metadata>
                <manifest><item id="c2" href="Text/ch%202.xhtml" media-type="application/xhtml+xml"/>
                <item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>
                <item id="cov" href="Images/cover.png" media-type="image/png"/></manifest>
                <spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>"#.as_bytes().to_vec()),
            ("OEBPS/Text/ch1.xhtml", "<html><head><title>x</title><style>p{}</style></head><body><h1>Hồi 1</h1><p>Trăm năm trong cõi người ta,</p><p>Chữ tài chữ mệnh khéo là ghét nhau.</p><script>alert(1)</script></body></html>".as_bytes().to_vec()),
            ("OEBPS/Text/ch 2.xhtml", "<html><body><h2>Hồi 2</h2><p>Trải qua một cuộc bể dâu&hellip;</p></body></html>".as_bytes().to_vec()),
            ("OEBPS/Images/cover.png", PNG_1PX.to_vec()),
        ];
        for (n, b) in parts {
            zw.start_file(n, o).unwrap();
            zw.write_all(&b).unwrap();
        }
        zw.finish().unwrap();

        let p = extract_ebook_preview(&path, 100_000);
        assert_eq!(p.error, None);
        assert_eq!(p.format, "EPUB");
        assert_eq!(p.title, "Truyện Kiều");
        assert_eq!(p.authors, vec!["Nguyễn Du"]);
        assert_eq!(p.language, "vi");
        assert_eq!(p.publisher, "NXB Văn Học");
        assert_eq!(p.description, "Kiệt tác & thơ lục bát");
        assert_eq!(p.cover_mime, "image/png");
        assert!(p.cover_base64.as_deref().is_some_and(|b| b.starts_with("iVBOR")));
        assert_eq!(p.chapters.len(), 2);
        assert_eq!(p.chapters[0].title, "Hồi 1");
        assert!(p.chapters[0].text.contains("Trăm năm trong cõi người ta,\n\nChữ tài"), "{:?}", p.chapters[0].text);
        assert!(!p.chapters[0].text.contains("alert"), "scripts are never shown");
        assert_eq!(p.chapters[1].title, "Hồi 2");
        assert!(p.chapters[1].text.ends_with("bể dâu…"));

        // Apple Books keeps the same tree unpacked in a `.epub` folder.
        let folder = dir.join("Unpacked.epub");
        let mut z = zip::ZipArchive::new(File::open(&path).unwrap()).unwrap();
        z.extract(&folder).unwrap();
        let unpacked = extract_ebook_preview(&folder, 100_000);
        assert_eq!(unpacked.error, None);
        assert_eq!(unpacked.title, "Truyện Kiều");
        assert_eq!(unpacked.cover_mime, "image/png");
        assert_eq!(unpacked.chapters.len(), 2);
        // A symlinked chapter pointing outside the book folder is not followed.
        let outside = dir.join("secret.xhtml");
        std::fs::write(&outside, "<p>BÍ MẬT</p>").unwrap();
        let ch1 = folder.join("OEBPS/Text/ch1.xhtml");
        std::fs::remove_file(&ch1).unwrap();
        std::os::unix::fs::symlink(&outside, &ch1).unwrap();
        let escaped = extract_ebook_preview(&folder, 100_000);
        assert!(escaped.chapters.iter().all(|c| !c.text.contains("BÍ MẬT")));

        let short = extract_ebook_preview(&path, 1_000);
        assert!(short.chapters.iter().map(|c| c.text.chars().count()).sum::<usize>() <= 1_001);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn fb2_metadata_sections_and_cover() {
        let dir = temp_dir("fb2");
        let path = dir.join("sach.fb2");
        let b64 = base64(PNG_1PX);
        std::fs::write(&path, format!(r##"<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns:l="http://www.w3.org/1999/xlink"><description><title-info>
<author><first-name>Tô</first-name><last-name>Hoài</last-name></author>
<book-title>Dế Mèn phiêu lưu ký</book-title><annotation><p>Truyện thiếu nhi</p></annotation><lang>vi</lang>
<coverpage><image l:href="#cover.png"/></coverpage></title-info>
<publish-info><publisher>Kim Đồng</publisher></publish-info></description>
<body><section><title><p>Chương 1</p></title><p>Tôi sống độc lập từ thuở bé.</p><empty-line/><p>Đoạn hai.</p></section>
<section><title><p>Chương 2</p></title><p>Một hôm…</p></section></body>
<binary id="cover.png" content-type="image/png">{b64}</binary></FictionBook>"##)).unwrap();
        let p = extract_ebook_preview(&path, 100_000);
        assert_eq!(p.error, None);
        assert_eq!(p.title, "Dế Mèn phiêu lưu ký");
        assert_eq!(p.authors, vec!["Tô Hoài"]);
        assert_eq!(p.publisher, "Kim Đồng");
        assert_eq!(p.description, "Truyện thiếu nhi");
        assert_eq!(p.cover_mime, "image/png");
        assert_eq!(p.chapters.len(), 2, "{:?}", p.chapters);
        assert_eq!(p.chapters[0].title.trim(), "Chương 1");
        assert!(p.chapters[0].text.starts_with("Tôi sống độc lập"));
        assert!(p.chapters[0].text.contains("Đoạn hai."));
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Minimal PalmDB/MOBI writer for tests (compression 1 = none, or 2 = given PalmDOC bytes).
    fn write_mobi(path: &Path, compression: u16, encryption: u16, text: &[u8], cover: Option<&[u8]>) {
        let title = "Sách Mẫu".as_bytes();
        let mut exth = Vec::new();
        let mut exth_records = 0u32;
        let mut add = |kind: u32, body: &[u8]| {
            exth.extend_from_slice(&kind.to_be_bytes());
            exth.extend_from_slice(&((body.len() + 8) as u32).to_be_bytes());
            exth.extend_from_slice(body);
            exth_records += 1;
        };
        add(100, "Nam Cao".as_bytes());
        add(524, b"vi");
        if cover.is_some() {
            add(201, &0u32.to_be_bytes());
        }
        let mut exth_block = b"EXTH".to_vec();
        exth_block.extend_from_slice(&((exth.len() + 12) as u32).to_be_bytes());
        exth_block.extend_from_slice(&exth_records.to_be_bytes());
        exth_block.extend_from_slice(&exth);

        let header_len = 0xE8usize;
        let mut r0 = vec![0u8; 16 + header_len];
        r0[0..2].copy_from_slice(&compression.to_be_bytes());
        r0[4..8].copy_from_slice(&(text.len() as u32).to_be_bytes());
        r0[8..10].copy_from_slice(&1u16.to_be_bytes());
        r0[12..14].copy_from_slice(&encryption.to_be_bytes());
        r0[16..20].copy_from_slice(b"MOBI");
        r0[20..24].copy_from_slice(&(header_len as u32).to_be_bytes());
        r0[28..32].copy_from_slice(&65001u32.to_be_bytes());
        r0[104..108].copy_from_slice(&6u32.to_be_bytes());
        r0[108..112].copy_from_slice(&2u32.to_be_bytes()); // first image record
        r0[0x80..0x84].copy_from_slice(&0x40u32.to_be_bytes());
        r0.extend_from_slice(&exth_block);
        let name_off = r0.len();
        r0[84..88].copy_from_slice(&(name_off as u32).to_be_bytes());
        r0[88..92].copy_from_slice(&(title.len() as u32).to_be_bytes());
        r0.extend_from_slice(title);

        let mut records: Vec<Vec<u8>> = vec![r0, text.to_vec()];
        if let Some(c) = cover {
            records.push(c.to_vec());
        }
        let mut out = vec![0u8; 78];
        out[60..68].copy_from_slice(b"BOOKMOBI");
        out[76..78].copy_from_slice(&(records.len() as u16).to_be_bytes());
        let mut off = 78 + records.len() * 8 + 2;
        for r in &records {
            out.extend_from_slice(&(off as u32).to_be_bytes());
            out.extend_from_slice(&[0, 0, 0, 0]);
            off += r.len();
        }
        out.extend_from_slice(&[0, 0]);
        for r in &records {
            out.extend_from_slice(r);
        }
        std::fs::write(path, out).unwrap();
    }

    /// Opt-in: `MX_QA_EBOOKS="<file>|<file>..." cargo test ebook_probe -- --nocapture` prints what a preview shows.
    #[test]
    fn ebook_probe_real_files() {
        let Ok(list) = std::env::var("MX_QA_EBOOKS") else { return };
        for f in list.split('|').filter(|s| !s.is_empty()) {
            let t = std::time::Instant::now();
            let p = extract_ebook_preview(Path::new(f), 60_000);
            let first = p.chapters.iter().map(|c| c.text.as_str()).find(|t| t.chars().count() > 80).unwrap_or("");
            println!(
                "QA-EBOOK {} | {:?} | {} | by {:?} | lang {} | chapters {} | cover {} {}KB | drm {} | trunc {} | err {:?} | {:?}\n   > {}",
                p.format, t.elapsed(), p.title, p.authors, p.language, p.chapters.len(), p.cover_mime,
                p.cover_base64.as_ref().map_or(0, |b| b.len() * 3 / 4 / 1024), p.drm, p.truncated, p.error,
                Path::new(f).file_name().unwrap_or_default(),
                first.chars().take(160).collect::<String>().replace('\n', " ⏎ ")
            );
        }
    }

    #[test]
    fn palmdoc_literals_backrefs_and_space_pairs() {
        // "ab" literal, run "abab" via back-ref (dist 2, len 3 -> "aba"), space+'c' (0xE3), 2-byte literal run.
        let src = [b'a', b'b', 0x80, (2 << 3) as u8, 0xE3, 0x02, b'X', b'Y'];
        let mut out = Vec::new();
        palmdoc_decompress(&src, &mut out);
        assert_eq!(out, b"ababa cXY");
        let mut bad = Vec::new();
        palmdoc_decompress(&[0x80, 0x50], &mut bad); // back-ref before any output: stop, no panic
        assert!(bad.is_empty());
    }

    #[test]
    fn mobi_text_metadata_cover_and_drm() {
        let dir = temp_dir("mobi");
        let path = dir.join("lao hac.mobi");
        let html = "<html><body><h1>Lão Hạc</h1><p>Lão Hạc ơi!</p><mbp:pagebreak/><h2>Phần 2</h2><p>Cậu Vàng</p></body></html>";
        write_mobi(&path, 1, 0, html.as_bytes(), Some(PNG_1PX));
        let p = extract_ebook_preview(&path, 100_000);
        assert_eq!(p.error, None);
        assert_eq!(p.format, "MOBI");
        assert_eq!(p.title, "Sách Mẫu");
        assert_eq!(p.authors, vec!["Nam Cao"]);
        assert_eq!(p.language, "vi");
        assert_eq!(p.cover_mime, "image/png");
        assert_eq!(p.chapters.len(), 2);
        assert_eq!(p.chapters[0].title, "Lão Hạc");
        assert_eq!(p.chapters[1].text, "Phần 2\n\nCậu Vàng");

        let drm = dir.join("khoa.azw");
        write_mobi(&drm, 2, 2, b"\x01\x02\x03", None);
        let d = extract_ebook_preview(&drm, 100_000);
        assert!(d.drm);
        assert!(d.chapters.is_empty());
        assert_eq!(d.authors, vec!["Nam Cao"]);

        let junk = dir.join("hong.mobi");
        std::fs::write(&junk, b"not a book").unwrap();
        let j = extract_ebook_preview(&junk, 100_000);
        assert!(j.error.is_some());
        assert_eq!(j.title, "hong");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
