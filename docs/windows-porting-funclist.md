# MacExplorer → Rustplorer (Windows) Feature Porting Funclist

> Danh sách các tính năng mới & cải tiến UX/ECC đã hoàn thiện trên **MacExplorer (macOS 27 / Swift)** để đồng bộ ngược sang **[Khogao/Rustplorer](https://github.com/Khogao/Rustplorer) (Windows 11 / Rust)**.
> *Quy ước:* Luôn được cập nhật đồng thời trên cả 2 repo mỗi khi MacExplorer thêm tính năng mới.

---

## 1. Universal Media, Music & Photo Preview Engine (4 Tầng)

| # | Tính năng trên MacExplorer | Chi tiết UX & An toàn | Gợi ý triển khai cho Rustplorer (Windows / Rust) |
|---|---|---|---|
| **1.1** | **Music / Audio Player Card có ảnh bìa Album** | Trích xuất nền Album Artwork, Title, Artist, Album, Duration (`mm:ss`) cho `.mp3`, `.m4a`, `.flac`, `.wav`, `.aac`, `.aiff`, `.alac`, `.ogg`, `.opus` kèm thanh phát inline | Dùng crate `lofty` (pure Rust, không C dep) đọc ID3/FLAC/MP4/Vorbis tags + cover art, phát qua WebView2 `<audio>` |
| **1.2** | **Universal Video & Audio qua `ffmpeg` / `ffprobe` Cache Bridge (Full-Duration)** | Hỗ trợ `.mkv`, `.mpg`, `.mpeg`, `.vob`, `.ts`, `.mts`, `.m2ts`, `.avi`, `.wmv`, `.flv`, `.vid`, `.rmvb`, `.asf`, `.divx`, `.wma`, `.ape`, `.wv`, `.dsf`, `.ac3`, `.dts`. Dùng `AVURLAssetPreferPreciseDurationAndTimingKey` để đọc đúng tổng thời lượng video dài nhiều giờ; nếu có `ffmpeg`: ưu tiên **stream-copy remux nguyên thời lượng (`-c:v copy`, không cắt 90s)** trong 1–3 giây cho H.264/HEVC rồi fallback hardware transcode full; nếu chưa cài `ffmpeg`: **không rơi xuống Hex dump**, hiện thẻ Media + nút *Open App* + lệnh cài `ffmpeg` | Tự dò `ffmpeg.exe` / `ffprobe.exe` trong `PATH` / `winget`; ưu tiên remux `-c:v copy` nguyên thời lượng vào `%TEMP%\RustplorerMediaCache` rồi fallback `h264_nvenc` / `h264_qsv` / `libx264` phát qua WebView2 |
| **1.3** | **MPEG-DASH (`.mpd`) Stream Viewer** | Parse XML `<Representation>` thành danh sách track Video/Audio (độ phân giải, codec, bitrate kbps) kèm nút **`View ↔ Code`** | Regex/XML parser thuần Rust trong `preview.rs` + nút chuyển `Rendered / Source` |
| **1.4** | **Live Animated GIF + Camera EXIF + Unified Zoom (`−` · `Fit` · `+`)** | Chạy GIF động trực tiếp; trích EXIF máy ảnh (VD: `FUJIFILM X-T2 · f/2.0 · ISO 200`); cụm nút `−` / `Fit` / `+` + phím tắt `+` / `-` / `0` & `Ctrl+`/`Ctrl-`/`Ctrl+0` áp dụng đồng nhất cho **Office (`.doc`/`.docx`/`.xls`/`.xlsx`/`.ppt`/`.pptx`/`.rtf`/`.odt`), PDF, Ảnh, GIF động, HTML/SVG, Markdown, CSV, JSON và Code** | Dùng `kamadak-exif` trích EXIF; hỗ trợ `.psd` / `.raf` / `.dng` / `.heic`; nối zoom đồng nhất vào `preview_pane.rs`, Office/PDF preview & WebView2 `ZoomFactor` |
| **1.5** | **Preview 3D & Font** | Định tuyến `.usdz`, `.obj`, `.stl`, `.ttf`, `.otf`, `.woff2` sang trình preview chuẩn thay vì Hex dump | WebView2 canvas/specimen nhỏ cho Font & metadata/preview cho 3D |
| **1.6** | **Kéo chỉnh kích thước Preview Panel + Live Auto-Fit (Fit bề ngang trang giấy)** | Thanh chia 8pt có tay nắm capsule, con trỏ resize trái/phải, kéo rộng tới **72% cửa sổ** (tối thiểu 240pt), **nhấp đúp reset mặc định** và lưu độ rộng vào settings; **Auto-Fit trực tiếp** khi kéo panel: **PDF & Office/Word/Excel/PowerPoint/RTF tự fit hết bề ngang tờ giấy (Fit-to-Page-Width)** để đọc cuộn dọc thoải mái; **Ảnh & GIF** tự co giãn mượt theo khung; bấm `+`/`−` chuyển sang zoom thủ công (50%–400%) kèm cuộn 2 chiều, bấm `Fit`/`0` quay lại Auto-Fit | Thêm thanh kéo splitter (`egui::SidePanel::right().resizable(true).min_width(240.0).max_width(avail * 0.72)`) + double-click reset + lưu `preview_pane_width` vào config JSON; thêm cờ `preview_auto_fit: bool`: tài liệu PDF/Office mặc định **Fit-to-Page-Width** theo chiều rộng khung khi kéo resize, Ảnh tự scale theo `available_size()`, và chuyển sang `ScrollArea::both()` khi zoom thủ công (`+`/`−`) |
| **1.7** | **Native Photos Library Browser (PhotoKit — Uncapped + iCloud) & Real Grid Thumbnails / Rotate / Copy Image** | Duyệt **toàn bộ thư viện ảnh không giới hạn 2.000 mục** (`PHFetchResult` ảo hóa O(1), hỗ trợ iCloud Photos + Smart Albums + My Albums + Shared Albums + cảnh báo Limited Access); chuột phải **Copy Image**, **Favorite**, **Export Original**, **Delete (Recently Deleted)**; **thư mục thường ở Grid View (`⌘2`) hiện ảnh thumbnail thật** (EXIF-oriented cho JPG/PNG/HEIC/WebP/GIF/RAW/PSD & poster video MP4/MOV, cache nền 600 ảnh); nút **Rotate Trái/Phải 90°** + **Copy Image** + **Zoom (`−`/`Fit`/`+`)** trên Preview cho cả ảnh Photos Library lẫn ảnh trên đĩa; gói `.photoslibrary`/`.app` hiện thẻ thông tin chuẩn | Thêm chế độ **Photo Gallery / Media Library** không giới hạn cho thư mục `Pictures` & `OneDrive/Pictures` + **Real async Image/Video Thumbnails** cho mọi thư mục thường ở Grid View (cache LRU nền + chuột phải Copy Image/Delete/Export + nút xoay 90° Trái/Phải ngay trong Preview) |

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
| **4.5** | **Nút chuyển Dark / Light / Auto rõ ràng trên Toolbar + Lưu trạng thái** | Nút Liquid Glass có icon + nhãn `Auto` / `Dark` / `Light` (`⌘⇧D`), đồng bộ cả AppKit (`NSApp.appearance`) lẫn SwiftUI (titlebar, sidebar, PDF/Office preview, menu) và tự lưu vào `UserDefaults` | Thêm nút pill `Auto / Dark / Light` (`Ctrl+Shift+D`) trên toolbar, lưu vào config JSON, đồng bộ Win32 `DWMWA_USE_IMMERSIVE_DARK_MODE` cho titlebar + `egui::Visuals` + WebView2 color scheme |
| **4.6** | **Miller Columns tự động cuộn ngang sang phải khi mở sâu thư mục** | Khi màn hình đầy cột và bấm mở thêm folder con, `ScrollViewReader` tự trượt mượt về cột mới nhất bên phải (giữ tới 8 cấp cột lịch sử để kéo ngược khi cần) | Khi bổ sung chế độ Miller Columns trên Rustplorer, dùng `ScrollArea::horizontal().stick_to_right(true)` hoặc `scroll_to_rect` về cột cuối mỗi khi `current_dir` thay đổi |
| **4.7** | **Navigation Folder Tree bên Sidebar (kiểu Windows Explorer) + Gập/Mở nhóm `TAGS`** | Mục **FOLDER TREE** có thể gập/mở ở cột trái, tự động mở rộng nhánh từ gốc ổ đĩa/Home tới đúng thư mục hiện tại (*Expand to open folder*), nạp thư mục con lazy ở luồng nền (0 chặn UI, giới hạn 200 mục/nút, chống vòng lặp symlink), kéo thả file vào cây, nút **`⌖` Focus**; nhóm **TAGS màu** gập gọn mặc định (hiện dải chấm màu preview) để nhường diện tích cho Folder Tree & Volumes | Thêm mục `FOLDER TREE` dạng cây phân cấp ở `sidebar.rs` + cho phép collapse nhóm `TAGS` (lưu trạng thái vào config JSON) |
| **4.8** | **Tùy biến cột Details View (Resize, Kéo thả đổi thứ tự, Thêm/Ẩn cột & Chống dính/xuyên chữ)** | Kéo vách ngăn từng cột (`Name`, `Modified`, `Created`, `Kind`, `Ext`, `Size`, `Tags`, `Folder`) để chỉnh độ rộng (nhấp đúp reset), kéo thả tiêu đề cột để đổi vị trí, lề đệm đối xứng giữa cột căn phải/căn trái (`Size` vs `Ext`), nút **`≡` Customize Columns** ghim cố định góc phải trên nền đục chống xuyên chữ khi cuộn ngang; hỗ trợ Inline Rename đủ cả 3 chế độ **Details / Grid / Columns** | Bổ sung `DetailsColumnConfig` (`order`, `widths`) lưu config JSON; dùng `egui_extras::TableBuilder` (resizable columns) + drag-reorder header + nút chọn cột ghim góc phải nền đục + lề đệm cột số/chữ + Inline Rename cả 3 chế độ |
| **4.9** | **Điều hướng bàn phím Folder Tree (`↑/↓/←/→`) + Auto-Scroll Sync + Thanh Resize cố định + Menu chuột phải toàn diện (Finder & Windows 11 Explorer)** | Khi click **FOLDER TREE**: `↑/↓` duyệt thư mục, `→` bung nhánh / bước vào con đầu, `←` thu gọn / lên 1 cấp, `Enter` chuyển sang File List; tự cuộn `ScrollViewReader` tới đúng node đang mở; thanh kéo chỉnh chiều cao cố định (`140–680pt`, không tự co giãn vô cớ, double-click reset); **Menu chuột phải đồng bộ cho File/Folder, Nền trống, Folder Tree, Favorites, Photos Library & Volumes**: `Open With ▶` (icon app thật 16×16), `Tags ▶` (chấm tròn màu thật + dấu tick), SF Symbols toàn bộ menu, `Cut/Copy/Copy Image/Copy as Path/Paste/Paste into <Favorite/Drive>/Rename`, `Duplicate`, `Compress (ZIP)`, `Share…`, `New ▶` (Folder / `.txt` / `.md`), `View ▶`, `Sort By ▶`, `Eject`, `Get Info / Properties` | Nối sự kiện `Key::ArrowUp/Down/Left/Right` khi `sidebar_tree_focused == true` + auto-scroll + fixed height handle; mở rộng `context_menu` chuẩn Windows 11 Explorer cho File, Nền trống, Folder Tree, Quick Access Favorites & Drives (`Open With`, `New ▶`, `Paste into`, `Compress to ZIP`, `Duplicate`, `Copy as Path`, `Color Tags` có chấm màu, `View ▶`, `Sort By ▶`, `Properties`) |
| **4.10** | **Tăng/Giảm cỡ chữ toàn bộ UI trực tiếp (`A-` / `Aa` / `A+`) & Chuẩn Visual UX/UI Craft** | Cụm nút Liquid Glass **`A-` · `Aa` · `A+`** trên thanh công cụ + menu `View` (`⌘⌥+`, `⌘⌥-`, `⌘⌥0`), chỉnh tức thời toàn bộ giao diện (`-2pt` → `+4pt`, lưu `UserDefaults`); tương phản Light Mode đạt WCAG AA, chỉ 1 tiêu điểm xanh duy nhất trên Sidebar, phân biệt màu đường dẫn cha vs mục đang chọn trong Miller Columns, phân nhóm cụm nút Tab Bar bằng vạch ngăn, ghim `.topLeading` cho mọi 2D `ScrollView` khi zoom (0 trôi giữa / 0 cắt đầu dòng), per-tab `activeTag` độc lập | Thêm nút `A- / Aa / A+` (`Ctrl+Alt+=` / `-` / `0`) chỉnh tỉ lệ font toàn cục lưu config JSON; giữ 1 tiêu điểm chọn duy nhất trên Sidebar, phân nhóm nút toolbar bằng separator, tương phản Light/Dark chuẩn WCAG AA, per-tab tag state & ghim top-left khi zoom tài liệu |

---

## 5. Đọc Filesystem của Apple (APFS / HFS+) & Linux (ext4 / Btrfs / XFS) trên Windows

> Mục tiêu cho `Rustplorer` (Windows 11): tự nhận diện ổ đĩa rời định dạng Apple/Linux khi cắm vào máy Windows mà **không bắt người dùng cài driver kernel rủi ro** và **tuyệt đối không ghi raw bừa bãi làm hỏng phân vùng**.

| # | Hệ tập tin mục tiêu | Chế độ đề xuất | Kiến trúc triển khai tốt nhất trên Windows 11 (Rust) |
|---|---|---|---|
| **5.1** | **Linux (`ext4`, `Btrfs`, `XFS`)** | **Đọc/Ghi đầy đủ** (an toàn cấp Linux kernel) | Dùng tính năng có sẵn của Windows 11: **`wsl --mount \\.\PHYSICALDRIVE# --partition N`** → mở thẳng đường dẫn `\\wsl.localhost\<distro>\mnt\wsl\...` ngay trong `Rustplorer` (tốc độ cao, 0 driver thứ 3). Dự phòng chỉ đọc (Read-Only): crate **`ext4-view`** thuần Rust cho ảnh đĩa `.img` |
| **5.2** | **Apple (`APFS`, `HFS+`)** | **Chỉ đọc (Read-Only) an toàn** *(trừ khi máy đã có Paragon APFS/HFS+)* | 1) Tự phát hiện ổ đã mount sẵn nếu máy có **Paragon APFS/HFS+ for Windows**.<br>2) Khi chưa có driver thương mại: nhận diện phân vùng GPT type `7C3457EF-0000-11AA-AA11-00306543ECAC` (APFS) / `48465300-...` (HFS+) qua `WMI`/`DeviceIoControl`, hỗ trợ gắn chỉ đọc qua **WSL2 + `apfs-fuse`** (hoặc bộ đọc chỉ đọc user-space) để duyệt & copy dữ liệu sang ổ Windows an toàn |
| **5.3** | **Ảnh đĩa Apple & Linux (`.dmg`, `.iso`, `.img`)** | **Duyệt ảo & trích xuất file** (0 cần mount) | Dùng `7z` / `bsdtar` / crate thuần Rust để liệt kê & trích từng file (kèm kiểm tra chống Zip-Slip trước khi giải nén) |
| **5.4** | **UX Sidebar cho ổ khác HĐH** | Hiện mục **External / Other FS** khi cắm ổ | Hiển thị badge rõ ràng (`APFS · RO`, `HFS+ · RO`, `EXT4`, `BTRFS`) + nút 1 click **Mount via WSL2** / **Safe Eject** (chỉ hiện khi phát hiện ổ cắm ngoài, giữ Sidebar gọn sạch) |

---

## 6. Cổng Kiểm Định Tự Động (QA / UI / ECC) & Lộ Trình Mở Rộng Chung (Cả 2 Bản)

| # | Hạng mục | Trạng thái trên MacExplorer | Mục tiêu đồng bộ trên Rustplorer (Windows / Rust) |
|---|---|---|---|
| **6.1** | **Cổng QA & UI/UX Tự Động** | **Đã áp dụng bắt buộc** trước mọi lần build/push: `qa_macos_app.py` (10 bẫy tương tác SwiftUI/AppKit, gồm `QA-10` khóa lỗi 2D ScrollView zoom), `audit_macos27_ui.py` (11 kiểm tra HIG + ECC + 62 VoiceOver labels), `swift test` (16 unit tests) | Thiết lập CI/gate tương đương: `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` + checklist UX/ECC trước mọi lần release |
| **6.2** | **Dual-Pane (Chia đôi 2 khung thư mục song song)** | *Đề xuất mở rộng (tham khảo `WizenPainter/shuffle` & `nimble-commander`)* | Phím tắt `F3` / `Ctrl+Shift+2` mở 2 khung thư mục song song kéo thả / copy trực tiếp giữa 2 ổ đĩa |
| **6.3** | **Batch Rename (Đổi tên hàng loạt)** | *Đề xuất mở rộng* | Modal đổi tên hàng loạt theo mẫu (Find/Replace, Prefix/Suffix, Đánh số thứ tự, Regex) kèm xem trước diff + Undo |
| **6.4** | **Storage Breakdown (Soi dung lượng thư mục)** | *Đề xuất mở rộng (tham khảo `FiloFinder`)* | Quét đa luồng tính tổng dung lượng từng thư mục con dạng thanh bar phần trăm ngay trong giao diện |

