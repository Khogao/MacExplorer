# MacExplorer

A blazing-fast, native **macOS 27 (Swift 6 / SwiftUI / AppKit)** twin of [Rustplorer](../Rustplorer) — designed with **Apple macOS 27 Liquid Glass HIG**, **Everything-style instant Filename + In-File Content search (`⌘K`)**, **live native rich previews**, **Finder Miller Columns & Tags**, **Unified Undo (`⌘Z`)**, **Drag & Drop**, and an **actionable AI File Assistant (`⌘⇧K` / `⌘I`)** powered by **Apple Intelligence**, **Gemini API**, or **Local LLMs**.

---

## Feature Matrix

### 1. Core Native macOS 27 File Explorer Foundation
| Feature | Details | Shortcut |
|---|---|---|
| **Zero-Freeze Swift Actor Architecture** | All directory reads, volume queries, file ops, search indexing, content scanning, previews, and AI calls run off the main thread with generation-ID / `Task.cancel()` cancellation | — |
| **Native macOS 27 Liquid Glass UI** | Dynamic `NSColor` semantic system colors (`Auto / Dark / Light`), `.glassEffect` + `GlassEffectContainer` floating controls, translucent `.sidebar` vibrancy, 5-step SF Pro / SF Mono scale (see [docs/macos-27-hig-spec.md](docs/macos-27-hig-spec.md)) | `⌘⇧D` |
| **Multi-Tab Browsing** | Open, switch, and close tabs with live folder titles | `⌘T` / `⌘W` |
| **3 View Modes** | Virtualized **Details List**, **Icon Grid**, and Finder **Miller Columns** | `⌘1` / `⌘2` / `⌘3` |
| **Collapsible Sidebar & Preview Pane** | Toggle left Sidebar and right Preview Pane independently for maximum workspace | `⌘⌥S` / `⌥P` |
| **Address Bar & Breadcrumbs** | Clickable path breadcrumbs, editable path bar (supports `~` and `smb://`), plus instant folder filter | `⌘L` |
| **File Operations & Drag-and-Drop** | Copy, Cut, Paste, inline Rename, New Folder, Drag-and-Drop onto folders/Sidebar/external Finder, Open Terminal Here (iTerm2/Terminal), Properties | `⌘C/X/V`, `F2`, `⌘⇧N` |
| **Unified Global Undo Stack** | Reversible Undo for Rename, Cut/Paste Move, Drag & Drop Move, and AI File Plans (up to 30 batches) | `⌘Z` |
| **Safe Deletion** | Default delete moves to **macOS Trash** (`trashItem`); permanent delete requires explicit confirmation modal | `⌘⌫` / `⌘⌥⌫` |
| **7-Color Native Finder Tags & Pinning** | Syncs directly with macOS `NSURLTagNamesKey` Finder tags + custom pinned Favorites & SMB/NAS bookmarks | Right-click |

### 2. Everything-Style Instant Search & Hybrid In-File Content Search (`⌘K`)
| Mode | Details |
|---|---|
| **Filename (Fast Index + Spotlight)** | Parallel in-memory indexer across Home & `/Applications` (sub-10ms matching) automatically merged with disk-wide macOS **Spotlight (`mdfind`)** — zero admin permissions required |
| **In-File Content (Active Folder)** | Cancellable multi-token content search (up to 5 levels deep) across **Swift, Rust, Python, JS/TS, Markdown, JSON, CSV/TSV, HTML, YAML/TOML, Logs** with exact line numbers (`L42`) and matched snippets |
| **Secret & DoS Protection** | Automatically skips `.git`, `.build`, `target`, `node_modules`, `.ssh`, `.aws`, `.gnupg`, `.kube`, `.azure`, `.env*`, `.pem`, `.key`, `.p12`, `*secret*`, `*credential*`, `*token*`, and caps file size at 512 KB |

### 3. Live Native Rich Previews (`⌥P` / `Space`)
| Format Category | Native macOS Engine | Highlights |
|---|---|---|
| **HTML / HTM / SVG** | Embedded **`WKWebView`** | Renders live local HTML sites & interactive maps (relative CSS/JS/images), with 1-click **`Web ↔ Code`** toggle |
| **PDF** | **`PDFKit` (`PDFView`)** | Multi-page scrollable interactive PDF reader with zoom & text selection (loaded off-main-thread) |
| **Video & Audio** | **`AVKit` (`AVPlayerView`)** | Inline playback for `.mp4`, `.mov`, `.m4v`, `.mp3`, `.m4a`, `.wav`, `.flac`, `.aac` (auto-stops on dismantle) |
| **Office / iWork / RTF** | Embedded **`QLPreviewView`** | Native inline preview for `.docx`, `.xlsx`, `.pptx`, `.pages`, `.numbers`, `.key`, `.rtf` |
| **JSON** | Collapsible **JSON Tree** | Expandable color-coded tree (capped at 1,500 nodes / depth 8) with **`Web ↔ Code`** source toggle |
| **CSV / TSV** | Tabular preview | Header row + alternating striped columns (up to 200 rows) with **`Web ↔ Code`** source toggle |
| **Code & Markdown** | Fast syntax highlighter & Markdown view | Virtualized line rendering (up to 512 KB) + formatted Markdown |
| **Images / ZIP / Binary** | `ImageIO` / `zipinfo` / Hex dump | Bounded 1600px image thumbnails, ZIP contents without extraction, 4 KB Hex + ASCII fallback, plus 1-click native Apple **`QLPreviewPanel`** |

### 4. Actionable AI File Assistant (`⌘⇧K` / `⌘I`) & Preview AI Summary
| Capability | Details |
|---|---|
| **3 AI Providers** | **Apple Intelligence** (default — 100% free, on-device `FoundationModels` Neural Engine), **Gemini API** (Cloud, multimodal image/PDF, API key stored in **macOS Keychain**), and **Local LLM** (OpenAI-compatible Ollama / LM Studio / MLX / llama.cpp) |
| **Ask & Summarize** | Ask questions about the selected file (*"file này chứa gì?"*) or click **AI** in the Preview Pane for instant bullet summaries |
| **Safe Diff-First Manipulation** | AI proposes a structured JSON plan (`MKDIR`, `RENAME`, `MOVE`, `TAG`, `TRASH` — **permanent delete is forbidden**), grounded against real files on disk (drops hallucinated filenames), shown as an interactive checklist before **Apply** + reversible via **`⌘Z`** |
| **Local AI Auto-Discovery & Fallback** | Click **Detect Local** to probe `127.0.0.1` ports (`11434`, `1234`, `8080`, `8000`) in parallel; automatic **Cloud → Local** fallback if Gemini fails (never forwards Cloud API keys to local endpoints) |

---

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `⌘K` | Open Instant Search (`Filename` / `In-File Content`) |
| `⌘⇧K` / `⌘I` | Open AI File Assistant (`Ask / Plan`) |
| `Space` | Toggle Quick Look modal (live `↑`/`↓` browsing) |
| `⌥P` | Toggle right Preview Pane |
| `⌘⌥S` | Toggle left Sidebar |
| `⌘1` / `⌘2` / `⌘3` | Switch List / Grid / Miller Columns view |
| `⌘T` / `⌘W` | New Tab / Close Tab |
| `⌘L` | Edit Path Bar |
| `⌘⇧N` | Create New Folder |
| `⌘⇧.` | Toggle Hidden Files |
| `⌘⇧D` | Cycle Appearance (`Auto macOS` → `Dark` → `Light`) |
| `⌘Z` | Undo last Rename, Move, Drag & Drop, or AI Batch |
| `F2` / `⌘⇧R` | Inline Rename |
| `⌘⌫` / `⌘⌥⌫` | Move to Trash / Permanent Delete (confirmed) |
| `⌘[` / `⌘]` / `⌘↑` | Back / Forward / Enclosing Folder |
| `⌘⌥T` | Open Terminal Here |

---

## Security, TCC Signing & ECC Guarantees

- **Zero UI-thread blocking I/O** and **0 `try!` / `as!` / `fatalError`** in production Swift sources.
- **Persistent Local Code Signing:** `scripts/bundle_app.sh` signs `MacExplorer.app` with a stable local certificate (`Khogao Local Code Signing`) and fixed Designated Requirement (`identifier "com.khogao.MacExplorer"`), so macOS TCC preserves Files & Folders / Full Disk Access permissions across rebuilds.
- **Keychain Secret Storage:** Gemini API keys are stored exclusively in **macOS Keychain** (`com.khogao.MacExplorer.ai`), never plaintext config files.
- **AI Sandbox & Grounding:** All AI operations are strictly sandboxed inside the active folder (blocks `..`, absolute paths, permanent delete, and hallucinated non-existent files).
- Continuously verified with **`macos27-ui-audit`** (Liquid Glass HIG + WCAG 2.1 AA VoiceOver + ECC gate) and **`swift test`**.

---

## NTFS & External Filesystems Remark

- **OS-Level Driver First (Zero Conflict):** MacExplorer intentionally **does NOT bundle or install a kernel/FSKit driver** inside the app. On macOS 27, NTFS Read/Write is best handled at the OS level via **Apple FSKit** (e.g., free open-source **[TT NTFS Native](https://github.com/dr-kbadawi/ttntfs)** ~1.5 MB, or commercial **Paragon NTFS v18+**), so *all* apps (MacExplorer, Finder, Terminal, Office, Adobe) share consistent Read/Write access under `/Volumes/`.
- **Passive Detection & Optional Helper:** MacExplorer uses POSIX `statfs` to automatically badge volumes as `NTFS · R/W` (green) or `NTFS · RO` (amber). If an NTFS volume is already mounted Read/Write by an OS driver, MacExplorer stays completely out of the way. If mounted Read-Only, MacExplorer offers a 1-click **Enable Read/Write** helper (prioritizing `anylinuxfs` Linux kernel `ntfs3`, with fallback to `FUSE-T / macFUSE + ntfs-3g`) and **Safe Eject**.
- **Rule of Thumb:** Never enable two competing OS-level NTFS drivers at the same time (e.g., TT NTFS Native + Paragon simultaneously). For cross-platform external drives that can be reformatted, **ExFAT** remains the fastest native zero-driver choice.

---

## Build, Test & Run

```bash
# Run unit tests (Swift Testing)
swift test

# Run macOS 27 HIG + ECC automated UI audit
python3 ~/.gemini/config/skills/macos27-ui-audit/scripts/audit_macos27_ui.py .

# Build release arm64 .app bundle & sign with persistent certificate
./scripts/bundle_app.sh

# Launch MacExplorer.app
open dist/MacExplorer.app
```
