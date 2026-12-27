# Sổ Tay Học Hỏi Các Repo Tham Khảo (Reference Repos Playbook)

Tài liệu này lưu lại **các repo mã nguồn mở đã phân tích**, **những kỹ thuật đã chắt lọc đưa vào `MacExplorer` / `rust-core` / `Rustplorer`**, và **quy trình chuẩn để AI tiếp tục học hỏi ở các phiên sau**.

---

## 1. Danh Sách Repo Tham Khảo Trên Máy (Read-Only)

| Repo | Đường dẫn local | Hệ / Ngôn ngữ | Điểm mạnh cốt lõi |
|---|---|---|---|
| **Arke** | `/Users/phile/Antigravity/Arke` | Cross-platform / Rust | Segmented pack-file thumbnail cache (`thumbs-*.pack`), `FileSig` dedup |
| **yazi** | `/Users/phile/Antigravity/yazi` | Terminal FM / Rust | Viewport-priority preloading, `FileSig`, tách tiến trình / hủy job tức thì khi điều hướng |
| **WinRust** | `/Users/phile/Antigravity/WinRust` | Windows / Rust | 10-byte `Ent` + byte-arena NTFS MFT + USN Journal tailing, `GetFileInformationByHandleEx`, `IShellItemImageFactory` |
| **glint** | `/Users/phile/Antigravity/glint` | Windows / Rust | Live Folder Sizes (10–24B/record), Drive-aware concurrency, tách `--sizes-worker` hủy tức thì |
| **strata-files** | `/Users/phile/Antigravity/strata-files` | macOS / Swift | `getattrlistbulk` enumeration, `SF_DATALESS` guard tránh hydrate iCloud, `#if DEBUG` main-thread watchdog |
| **rustyfiles** | `/Users/phile/Antigravity/rustyfiles` | macOS / Rust | `getattrlistbulk` + `FILE_LINKCOUNT`/`CMN_FILEID` hard-link dedup + `ENOTSUP` fallback, virtual archive tree, `com.apple.quarantine` xattr |

---

## 2. Các Kỹ Thuật Đã Chắt Lọc & Tích Hợp Xong

### Trên `MacExplorer` (macOS / Swift + `rust-core`)
- **Fast `getattrlistbulk` + `SF_DATALESS` + Hard-link Dedup:** [DarwinFastEnumerator.swift](file:///Users/phile/Antigravity/MacExplorer/Sources/MacExplorer/Engine/DarwinFastEnumerator.swift)
  - Đọc thuộc tính hàng loạt trên APFS/HFS+ theo đúng thứ tự bit-flag `<sys/attr.h>` (`loadUnaligned`), không hydrate iCloud `SF_DATALESS`, chống trùng hard link khi tính Storage Breakdown, fallback `nil` khi gặp `ENOTSUP`/SMB/NTFS/FUSE.
- **Archives-as-Folders + `com.apple.quarantine`:** [ArchiveEngine.swift](file:///Users/phile/Antigravity/MacExplorer/Sources/MacExplorer/Engine/ArchiveEngine.swift)
  - URL ảo `archive://` tích hợp vào `TabState`, Breadcrumb, Up/Back, Preview & mở từng file; lan truyền `com.apple.quarantine` (`setxattr(..., XATTR_NOFOLLOW)`) khi giải nén và gỡ bit `0o111` nếu gắn xattr thất bại.
- **`#if DEBUG` 100 ms Main-Thread Watchdog:** [MainThreadWatchdog.swift](file:///Users/phile/Antigravity/MacExplorer/Sources/MacExplorer/Engine/MainThreadWatchdog.swift)
  - Ping `DispatchQueue.main` mỗi 50 ms từ utility queue để phát hiện kẹt UI >100 ms trong bản Debug.
- **Segmented Pack-file Thumbnail Cache + `FileSig` Dedup:** [thumb_pack.rs](file:///Users/phile/Antigravity/MacExplorer/rust-core/src/thumb_pack.rs)
  - Kho `thumbs-*.pack` xoay vòng tối đa 16 segment (8 MiB/segment) + `compute_file_sig` (head 4 KiB + tail 4 KiB + size + mtime) chia sẻ chung cho cả macOS lẫn Windows (`explorer_core`).

### Trên `Rustplorer` (Windows / Pure Rust)
- **Viewport-priority Loader + `FileSig` Dedup:** [thumb_cache.rs](file:///Users/phile/Antigravity/Rustplorer/src/thumb_cache.rs)
  - Dùng chung `explorer_core::thumb_pack::ThumbPackStore`, ưu tiên `push_front` cho item trong viewport, tăng `current_gen` hủy job cũ khi chuyển thư mục, giữ budget `6 ms / frame`.
- **10-byte MFT+USN Arena Index & Live Folder Sizes (18B/record):** [arena_index.rs](file:///Users/phile/Antigravity/Rustplorer/src/indexer/arena_index.rs)
  - `Ent` 10 byte + `sizes: Vec<u64>` 8 byte cập nhật kích thước thư mục cha theo delta O(depth).
- **Drive-aware Scheduler & `--sizes-worker` hủy tức thì:** [sizes_worker.rs](file:///Users/phile/Antigravity/Rustplorer/src/sizes_worker.rs)
  - Phân loại NVMe/SSD (6 luồng), HDD quay (`IOCTL_STORAGE_QUERY_PROPERTY`, 1 luồng), Network/Removable (2 luồng); tách tiến trình con `--sizes-worker` và `child.kill()` ngay khi đổi thư mục.

---

## 3. Hướng Học Tiếp Cho AI Ở Các Phiên Sau

1. **Khi người dùng đưa tên repo mới** (hoặc yêu cầu tìm repo tương tự):
   - Clone ở chế độ read-only vào `/Users/phile/Antigravity/<tên-repo>` (không sửa repo tham khảo).
   - Kiểm tra `LICENSE` trước khi tham khảo; **chỉ học kiến trúc, thuật toán và bẫy hệ điều hành**, không copy-paste mù quáng hay kéo dependency nặng không cần thiết.
2. **Cách phân tích hiệu quả (dùng subagent song song nếu nhiều repo):**
   - Tóm tắt theo 4 câu hỏi: *(1) Họ giải bài toán gì nhanh hơn/an toàn hơn? (2) Họ dùng syscall / API nào? (3) Edge case nào họ đã xử lý (iCloud/OneDrive, symlink, Zip-Slip, misalignment, network hang)? (4) Phần nào khớp với kiến trúc `MacExplorer` / `Rustplorer`?*
3. **Các chủ đề còn tiềm năng học thêm từ 6 repo trên:**
   - Từ **yazi**: cơ chế *bulk-rename / visual selection* mượt và *adaptive pre-loader* theo tốc độ cuộn.
   - Từ **rustyfiles**: *Saved Smart Folders* / query DSL gọn nhẹ cho macOS Spotlight.
   - Từ **glint / WinRust**: *Shell context menu / property sheet* chuẩn Windows 11 và *instant filter bar* không tạo allocation mới.
4. **Quy tắc bắt buộc khi đưa vào code:**
   - Tuân thủ `AGENTS.md` (macOS: `bundle_app.sh` 4 cổng + ký `Khogao Local Code Signing`; Windows: `RUSTFLAGS="-D warnings" cargo test` + `cargo clippy --all-targets -- -D warnings`).
   - Thay đổi `rust-core` phải commit/push `MacExplorer` trước rồi bump `rev` trong `Rustplorer/Cargo.toml`.
   - Luôn cập nhật song song `MacExplorer/docs/windows-porting-funclist.md` và `Rustplorer/docs/macexplorer-porting-funclist.md`.
