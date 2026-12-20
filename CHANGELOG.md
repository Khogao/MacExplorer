# Changelog

All notable changes to **MacExplorer** are documented in this file.

## [0.2.0] — 2026-12-21

### Added
- **Network / NAS (R1–R4):** Bonjour/mDNS LAN discovery (`_smb._tcp`, `_nfs._tcp`, `_webdav._tcp`, `_webdavs._tcp`), SMB/NFS share listing (`smbutil` / `showmount` + *Choose Share…*), in-app `NetFSMountURLAsync` mount/unmount with timeout/cancel & auto-navigation, multi-protocol normalization (`smb://`, UNC `\\`, `nfs://`, `host:/export`, `webdav(s)://`), macOS Keychain credential storage (`Security.framework`), `network_locations.json` CRUD (migrated from `network.tsv`), and `RemoteVolumeGuard` off-pool timeout protection.
- **Dual-Pane Split View (`⌘M`) & Folder Diff:** Side-by-side directory comparison with NFC Vietnamese filename matching, 2-second mtime tolerance, `Only Here` / `Newer` / `Different Size` badges, dimmed identical rows, `Diffs Only` filter, and non-overwriting `Copy Missing →` / `← Copy Missing`.
- **Transfer Queue & APFS Instant Clone:** Same-volume APFS Copy-on-Write (`clonefile` with `CLONE_NOFOLLOW`), FIFO/special-file skip guard, streaming 2 MB chunks with `autoreleasepool` (~9 MB RSS on 1 GB copy), xattr/Finder tags/ACL preservation (`copyfile(COPYFILE_METADATA)`), and Windows-style Folder **Merge** alongside Keep Both / Replace / Skip.
- **E-book Preview & Show Hex Opt-in:** Safe plain-text preview for EPUB (including Apple Books folders), FB2, MOBI, AZW, and AZW3 powered by shared `explorer_core::ebook`; files without a viewer show a clean info card with persistent opt-in **Show Hex**.
- **Preview Text Scale & Pinch-Zoom:** Persistent text preview size (`A− · 100% · A+`, 70%–300%), trackpad pinch-zoom in Preview, and unified top header controls across all previewers.
- **Shared Rust Core (`explorer_core`):** Cancellable multi-threaded `This Folder` search (`jwalk`), natural EN/VI file-type queries, Office/PDF/DOC content search, `.m3u8` playlist (skipping evicted `.icloud` stubs) & interactive HTML catalog export, and Smart Copy List (*Filenames*, *Full Paths*, *Markdown Links*).
- **Linux External Volumes & iCloud Drive:** Proper `Btrfs`/`ext4`/`XFS` badges for `anylinuxfs` mounts, deduplicated rows, hidden `< 4 GB` boot partitions, `DiskArbitration` unplug cleanup & pre-mount verification modal; `iCloud Drive` rooted cleanly at `com~apple~CloudDocs` with `.icloud` placeholder badges.

### Fixed
- Cancel in-flight Connect NAS modal tasks cleanly on `Escape`.
- Respect `Caps Lock` on Backspace Go Up and prevent `Option` + zoom keys from triggering preview zoom.
- Pin `MACOSX_DEPLOYMENT_TARGET = "14.0"` in `rust-core/.cargo/config.toml`, eliminating `blake3_neon.o` linker version warnings.
- Render real `.app` bundle icons and allow dot-prefixed root paths in `fast_dir_search`.

### Quality Gates
- Rust Core (`RUSTFLAGS="-D warnings"` + `clippy`): 21/21 PASS
- Swift 6 Unit & FFI Tests: 81/81 PASS (75 passed, 6 hardware probes skipped)
- `qa_macos_app.py`: 10/10 PASS · `audit_macos27_ui.py`: 11/11 PASS
