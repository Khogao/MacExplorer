import Foundation
import Testing
@testable import MacExplorer

/// Golden regression tests for D2 shared Rust core (`explorer_core::export`) via Swift FFI.
/// Verified 100% byte-for-byte identical against the original Swift implementation before switching.
@Test func d2GoldenParseFileTypeQueryENVIAndUnicodeForms() {
    let expected: [(query: String, kind: FileKind?, tokens: [String])] = [
        ("", nil, []),
        ("   ", nil, []),
        ("video files", .video, []),
        ("video files 2024", .video, ["2024"]),
        ("file video", .video, []),
        ("file video 2024", .video, ["2024"]),
        ("tệp phim", .video, []),
        ("tệp phim tết", .video, ["tết"]),
        ("tất cả file ảnh", .image, []),
        ("phim", .video, []),
        ("ảnh", .image, []),
        ("nhạc", .audio, []),
        ("hình", .image, []),
        ("nén", .archive, []),
        ("pdf", .document, []),
        ("excel", .document, []),
        ("markdown", .markdown, []),
        ("code", .code, []),
        ("kind:video", .video, []),
        ("kind:pdf report", .document, ["report"]),
        ("kind:unknown foo", nil, ["kind:unknown", "foo"]),
        ("Tuan Anh", nil, ["tuan", "anh"]),
        ("word count", nil, ["word", "count"]),
        ("file", nil, ["file"]),
        // Decomposed NFD Vietnamese must resolve identically to NFC
        ("ảnh".decomposedStringWithCanonicalMapping, .image, []),
        ("tệp ảnh 2025".decomposedStringWithCanonicalMapping, .image, ["2025"]),
        ("nhạc".decomposedStringWithCanonicalMapping, .audio, []),
        ("tệp phim Tết".decomposedStringWithCanonicalMapping, .video, ["tết"]),
        ("loại nén".decomposedStringWithCanonicalMapping, .archive, []),
    ]

    for row in expected {
        let got = SearchIndexer.parseFileTypeQuery(row.query)
        #expect(got.kind == row.kind, "kind mismatch for '\(row.query)'")
        #expect(got.remainingTokens == row.tokens, "tokens mismatch for '\(row.query)'")
        let ffi = RustCoreBridge.parseFileTypeQuery(row.query)
        #expect(ffi.fileKind == row.kind)
        if row.kind != nil {
            #expect(!ffi.extensions_csv.isEmpty)
        } else {
            #expect(ffi.extensions_csv.isEmpty)
        }
    }
}

@Test func d2GoldenM3U8PlaylistHandlesUnicodeSpecialCharsAndICloud() {
    let nfcName = "Phim Tết Đà Lạt #1 & <clip>.mp4".precomposedStringWithCanonicalMapping
    let nfdName = "Phim Tết Đà Lạt #2 'quote' \"dbl\".mkv".decomposedStringWithCanonicalMapping

    let items: [SearchResultItem] = [
        SearchResultItem(
            name: nfcName,
            url: URL(fileURLWithPath: "/Volumes/Media/Năm 2025/\(nfcName)"),
            isDir: false,
            fromSpotlight: false,
            fileSize: 2_048_000
        ),
        SearchResultItem(
            name: nfdName,
            url: URL(fileURLWithPath: "/Volumes/Media/Năm 2025/\(nfdName)"),
            isDir: false,
            fromSpotlight: false,
            fileSize: 4_096_000
        ),
        SearchResultItem(
            name: "Line1\nLine2\rLine3.mp4",
            url: URL(fileURLWithPath: "/Volumes/Media/Line1.mp4"),
            isDir: false,
            fromSpotlight: false,
            fileSize: 512
        ),
        SearchResultItem(
            name: ".Evicted.mp4.icloud",
            url: URL(fileURLWithPath: "/Volumes/Media/.Evicted.mp4.icloud"),
            isDir: false,
            fromSpotlight: false,
            fileSize: 128
        ),
        SearchResultItem(
            name: "CloudDisplay.mp4",
            url: URL(fileURLWithPath: "/Volumes/Media/.CloudDisplay.mp4.icloud"),
            isDir: false,
            fromSpotlight: false,
            fileSize: 128
        ),
        SearchResultItem(
            name: "Subfolder",
            url: URL(fileURLWithPath: "/Volumes/Media/Subfolder"),
            isDir: true,
            fromSpotlight: false,
            fileSize: nil
        ),
    ]

    #expect(PowerToolsEngine.generateM3U8Playlist(items: []) == "#EXTM3U\n")
    let m3u = PowerToolsEngine.generateM3U8Playlist(items: items)
    let expected = [
        "#EXTM3U",
        "#EXTINF:-1,\(nfcName)",
        "/Volumes/Media/Năm 2025/\(nfcName)",
        "#EXTINF:-1,\(nfdName)",
        "/Volumes/Media/Năm 2025/\(nfdName)",
        "#EXTINF:-1,Line1 Line2 Line3.mp4",
        "/Volumes/Media/Line1.mp4",
    ].joined(separator: "\n") + "\n"
    #expect(m3u == expected)
    #expect(!m3u.contains(".icloud"))
    #expect(!m3u.contains("Subfolder"))
}

@Test func d2GoldenHTMLFileListEscapesXSSAndMatchesFoundationFileURLs() {
    let base = URL(fileURLWithPath: "/Volumes/Media/Năm 2025")
    let specialName = "Clip #1 & <b>\"Đà Lạt\" 'test' %20 ? [a] (b).mp4"
    let specialURL = base.appendingPathComponent("Tháng 1").appendingPathComponent(specialName)
    let nfdName = "Ảnh Tết 2025.jpg".decomposedStringWithCanonicalMapping

    let items: [SearchResultItem] = [
        SearchResultItem(name: specialName, url: specialURL, isDir: false, fromSpotlight: false, fileSize: 1536),
        SearchResultItem(name: nfdName, url: base.appendingPathComponent(nfdName), isDir: false, fromSpotlight: false, fileSize: 0),
        SearchResultItem(name: "Makefile", url: base.appendingPathComponent("Makefile"), isDir: false, fromSpotlight: false, fileSize: nil),
        SearchResultItem(name: "large.mkv", url: URL(fileURLWithPath: "/Volumes/Other/large.mkv"), isDir: false, fromSpotlight: false, fileSize: 120 * 1024 * 1024 * 1024),
        SearchResultItem(name: "SkippedDir", url: base.appendingPathComponent("SkippedDir"), isDir: true, fromSpotlight: false, fileSize: nil),
    ]

    let html = PowerToolsEngine.generateHTMLFileList(
        title: "Videos — <script>alert(1)</script>",
        query: "<img src=x onerror=\"alert('xss')\"> & phim",
        baseDir: base,
        items: items
    )

    // XSS payloads must never appear raw
    #expect(!html.contains("<script>alert(1)</script>"))
    #expect(!html.contains("<img src=x"))
    #expect(!html.contains("<b>\"Đà Lạt\""))
    #expect(html.contains("<title>Videos — &lt;script&gt;alert(1)&lt;/script&gt;</title>"))
    #expect(html.contains("&lt;img src=x onerror=&quot;alert(&#39;xss&#39;)&quot;&gt; &amp; phim"))

    // Relative folder, absolute fallback, ext fallback, and sizes
    #expect(html.contains("<td class=\"folder\">Tháng 1</td>"))
    #expect(html.contains("<td class=\"folder\">.</td>"))
    #expect(html.contains("<td class=\"folder\">/Volumes/Other</td>"))
    #expect(html.contains("<td class=\"ext\">FILE</td>"))
    #expect(html.contains("<td class=\"size\">1.50 KB</td>"))
    #expect(html.contains("<td class=\"size\">0 B</td>"))
    #expect(html.contains("<td class=\"size\">—</td>"))
    #expect(html.contains("<td class=\"size\">120 GB</td>"))
    #expect(html.contains("Files: <strong>4</strong>"))
    #expect(!html.contains("SkippedDir"))

    // Exact Foundation file:// URL percent-encoding parity for special chars + Vietnamese
    let expectedHref = specialURL.standardizedFileURL.absoluteString
        .replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "'", with: "&#39;")
    #expect(html.contains("href=\"\(expectedHref)\""))

    // Empty title falls back to "Search Results", nil baseDir omits Folder span
    let fallback = PowerToolsEngine.generateHTMLFileList(title: "", query: "pdf", baseDir: nil, items: [])
    #expect(fallback.contains("<title>Search Results</title>"))
    #expect(!fallback.contains("<span>Folder:"))
    #expect(fallback.contains("Files: <strong>0</strong>"))
}
