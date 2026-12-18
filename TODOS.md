# MacExplorer — TODOs

Deferred work, newest first. Windows-specific notes live in `Rustplorer/TODOS.md`.

## Deferred (decided by anh Phi, 2026-12-19)

- [ ] **D2 — move type-filter search and M3U8/HTML export into `rust-core`.**
  Today they exist only in Swift (`SearchIndexer.parseFileTypeQuery`, `PowerToolsEngine.generateM3U8Playlist` / `generateHTMLFileList`).
  Port to Rust with golden tests that mirror the Swift tests, switch Swift to call the FFI, then Rustplorer can use them.
  Rustplorer keeps its own content search (richer: docx/xlsx text, ranking) — do **not** replace it with `fast_content_search`.
- [ ] **Port `TransferQueueEngine` to Rust** (deferred 2026-12-18; after D2).

## Findings to revisit

- [ ] **Silent read-only volumes.** A third-party NTFS FSKit driver mounted `/Volumes/500` with every flag saying writable, yet writes failed with `EROFS`.
  The app shows the drive as writable; paste then fails with a clear error and the source is kept (probe `qaCutIntoSilentlyReadOnlyVolumeKeepsSource`).
  Option: probe-write once per mount to set `isReadOnly`.
- [ ] **Folder search on spinning HDDs.** On a USB HDD, a cold 20,000-entry walk took ~17–37 s; with warm cache 0.5 s.
  Consider sequential walk or a progress indicator when the volume reports `Solid State: No`. Measure before changing.
- [ ] **CLT linker warnings.** `ld: warning: search path '/Library/Developer/CommandLineTools/Developer/...' not found` (5 lines) come from the CommandLineTools install, not this repo.

## Opt-in probes

`MX_QA_VOLUME=<mount>` (cross-volume move), `MX_QA_NTFS=<mount>` (read-only NTFS checks), `MX_QA_ROFS=<mount>` (volume that rejects writes) with `swift test --filter qa`.
