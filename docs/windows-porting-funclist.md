# MacExplorer → Rustplorer (Windows) Feature Porting Funclist

> Danh sách các tính năng mới & cải tiến UX/ECC đã hoàn thiện trên **MacExplorer (macOS 27)** để đồng bộ ngược sang **[Khogao/Rustplorer](https://github.com/Khogao/Rustplorer) (Windows 11 / Rust)**.

---

## 1. Universal Media, Music & Photo Preview Engine (4 Tầng)

| # | Tính năng trên MacExplorer | Chi tiết UX & An toàn | Gợi ý triển khai cho Rustplorer (Windows / Rust) |
|---|---|---|---|
| **1.1** | **Music / Audio Player Card có ảnh bìa Album** | Trích xuất nền Album Artwork, Title, Artist, Album, Duration (`mm:ss`) cho `.mp3`, `.m4a`, `.flac`, `.wav`, `.aac`, `.aiff`, `.alac`, `.ogg`, `.opus` kèm thanh phát inline | Dùng crate `lofty` (pure Rust, không C dep) đọc ID3/FLAC/MP4/Vorbis tags + cover art, phát qua WebView2 `<audio>` |
| **1.2** | **Universal Video & Audio qua `ffmpeg` / `ffprobe` Cache Bridge** | Hỗ trợ `.mkv`, `.mpg`, `.mpeg`, `.vob`, `.mts`, `.m2ts`, `.avi`, `.wmv`, `.flv`, `.vid`, `.rmvb`, `.asf`, `.divx`, `.wma`, `.ape`, `.wv`, `.dsf`, `.ac3`, `.dts`. Nếu có `ffmpeg`: chuyển mã phần cứng giới hạn 90s vào cache tạm (tối đa 18 file tự dọn) để phát inline; nếu chưa cài `ffmpeg`: **không rơi xuống Hex dump**, hiện thẻ Media + nút *Open App* + lệnh cài `ffmpeg` | Tự dò `ffmpeg.exe` / `ffprobe.exe` trong `PATH` / `winget`; dùng `h264_nvenc` / `h264_qsv` / `libx264` xuất `.mp4`/`.m4a` cache vào `%TEMP%\RustplorerMediaCache` rồi phát qua WebView2 |
| **1.3** | **MPEG-DASH (`.mpd`) Stream Viewer** | Parse XML `<Representation>` thành danh sách track Video/Audio (độ phân giải, codec, bitrate kbps) kèm nút **`View ↔ Code`** | Regex/XML parser thuần Rust trong `preview.rs` + nút chuyển `Rendered / Source` |
| **1.4** | **Live Animated GIF + Camera EXIF + Image Zoom (`50%–400%`)** | Chạy GIF động trực tiếp; trích EXIF máy ảnh (VD: `FUJIFILM X-T2 · f/2.0 · ISO 200`); thêm thanh zoom `−` / `100%` / `+` ngay trong Preview Pane & Quick Look | Dùng `kamadak-exif` trích EXIF; hỗ trợ `.psd` / `.raf` / `.dng` / `.heic`; thêm slider/nút zoom trên `preview_pane.rs` |
| **1.5** | **Preview 3D & Font** | Định tuyến `.usdz`, `.obj`, `.stl`, `.ttf`, `.otf`, `.woff2` sang trình preview chuẩn thay vì Hex dump | WebView2 canvas/specimen nhỏ cho Font & metadata/preview cho 3D |

---

## 2. Safe Archive & Disk Image Inspector + Single-File Extractor

| # | Tính năng trên MacExplorer | Chi tiết UX & An toàn | Gợi ý triển khai cho Rustplorer (Windows / Rust) |
|---|---|---|---|
| **2.1** | **Mở rộng duyệt Archive & ISO** | Xem danh sách bên trong `.zip`, `.tar`, `.tar.gz`, `.tgz`, `.tar.bz2`, `.tar.xz`, `.iso` (tối đa 2.000 mục) không cần giải nén | Mở rộng `zip` + thêm crate `tar`, `flate2`, `xz2` hoặc gọi `tar.exe` tích hợp sẵn của Windows 11 |
| **2.2** | **Giải nén 1 click (`Extract Here`) & Trích từng file đơn lẻ** | Nút **Extract Here** luôn giải nén vào thư mục con mới `<stem>/` (tránh làm rối thư mục cha); mỗi dòng file có nút trích riêng 1 file | Thêm nút extract trên từng dòng trong `preview_pane.rs`, chạy nền trong `fs_worker.rs` |
| **2.3** | **Khiên chống Zip-Slip (ECC)** | Chặn mọi entry có `..`, đường dẫn tuyệt đối `/` hoặc `\`, ký tự điều khiển trước khi giải nén | Hàm `is_safe_archive_entry_path(&str)` kiểm tra 100% entry + unit test chống traversal |

---

## 3. Search & AI File Assistant Hardening

| # | Tính năng trên MacExplorer | Chi tiết UX & An toàn | Gợi ý triển khai cho Rustplorer (Windows / Rust) |
|---|---|---|---|
| **3.1** | **Content Search mở rộng cho `.pdf`** | Trích văn bản PDF (giới hạn 40 trang đầu / 512 KB) ngay trong tìm kiếm nội dung `Ctrl+K` | Thêm extractor text PDF nhẹ (VD: `pdf-extract` / `lopdf` có giới hạn trang & dung lượng) trong `content_search.rs` |
| **3.2** | **Tự phân luồng Hỏi–Đáp (`Ask`) vs Thao tác (`Plan`)** | Câu hỏi (*"file này chứa gì?"*, kết thúc bằng `?`, *"tóm tắt"*) tự động đọc file đang chọn và trả lời dạng text thay vì ép model tạo lệnh sửa file | Thêm router `looks_like_question()` trong `ai_worker.rs` trước khi gọi JSON plan |
| **3.3** | **Grounding chống ảo giác tên file + Bỏ ví dụ giả trong prompt** | Xóa tên file ví dụ giả (`junk.tmp`, `old.png`) khỏi system prompt; tự động loại bỏ mọi `rename`/`move`/`trash`/`tag` trỏ tới file không tồn tại thật trên đĩa | Đối chiếu `source` với `HashSet<String>` tên file thật của thư mục hiện tại trong `ai_worker.rs` |
| **3.4** | **Tick chọn/bỏ từng dòng trong AI Diff + Nút `AI` trên Preview Pane** | Cho người dùng bỏ tick từng thao tác trước khi bấm Apply; nút **`AI`** gọn 1 click trên đầu Preview Pane để tóm tắt nhanh file đang xem | Thêm `enabled: bool` trên `AiPlannedAction` + nút `AI` trên header của `preview_pane.rs` |

---

## 4. Drive, Sidebar & UX/Craft Polish

| # | Tính năng trên MacExplorer | Chi tiết UX & An toàn | Gợi ý triển khai cho Rustplorer (Windows / Rust) |
|---|---|---|---|
| **4.1** | **Nút Safe Eject (`⏏`) ngay cạnh ổ rời + Auto-refresh cắm/rút USB** | Nút eject 1 click ngay cạnh từng ổ ngoài trên Sidebar; tự cập nhật danh sách ổ ngay khi cắm/rút USB | Bắt sự kiện Win32 `WM_DEVICECHANGE` (`DBT_DEVICEARRIVAL` / `DBT_DEVICEREMOVECOMPLETE`) + gọi `CM_Request_Device_EjectW` |
| **4.2** | **Ẩn file hệ thống `$MFT` / `$Bitmap` / `$RECYCLE.BIN` khi tắt file ẩn** | Giữ thư mục gốc ổ NTFS sạch sẽ khi `show_hidden == false` | Kiểm tra `name.starts_with('$')` kết hợp cờ `FILE_ATTRIBUTE_HIDDEN \| FILE_ATTRIBUTE_SYSTEM` |
| **4.3** | **Khóa thang cỡ chữ 5 bậc (`CR-102`) & bo góc đồng tâm 4 bậc (`CR-403`)** | Không dùng cỡ chữ và bán kính rời rạc; nhãn nút chuyển Preview thống nhất **`View ↔ Code`** cho HTML/JSON/CSV/Markdown/MPD | Gom hằng số `FONT_*` và `RADIUS_*` trong `theme.rs` |
| **4.4** | **Cổng kiểm UI/UX + ECC bắt buộc trước khi push** | Chạy automated audit script + `test` + fix sạch 100% cảnh báo trước mọi lần commit/push | Chạy `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` & ECC review gate |
