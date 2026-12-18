import Foundation
import Testing
@testable import MacExplorer

// QA probes for search/export, transfer edge cases and volume/iCloud detection.
// The cross-volume probe runs only when MX_QA_VOLUME points at a mounted, writable non-APFS volume.

private func makeTempDir(_ tag: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mx-qa-\(tag)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func qaFolderSearchMatchesVietnameseNamesInAnyUnicodeForm() throws {
    let dir = try makeTempDir("vn")
    defer { try? FileManager.default.removeItem(at: dir) }
    // Finder/iCloud often store decomposed (NFD) names; the search box delivers composed (NFC) text.
    let nfdName = "Phim Tết 2025.mp4".decomposedStringWithCanonicalMapping
    try Data([1]).write(to: dir.appendingPathComponent(nfdName))

    let (hits, _) = SearchIndexer.searchInDirectory(dir, query: "tết".precomposedStringWithCanonicalMapping)
    #expect(hits.count == 1)
    let (typed, _) = SearchIndexer.searchInDirectory(dir, query: "phim files")
    #expect(typed.count == 1)
}

@Test func qaExportsHandleSpacesVietnameseHashAndDeepPaths() throws {
    let dir = try makeTempDir("export")
    defer { try? FileManager.default.removeItem(at: dir) }
    let deep = dir.appendingPathComponent("Năm 2025/Tháng 1/a/b/c/d")
    try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
    let name = "Clip #1 Đà Lạt & <b>.mp4"
    try Data([1]).write(to: deep.appendingPathComponent(name))

    let (hits, _) = SearchIndexer.searchInDirectory(dir, query: "video files")
    #expect(hits.count == 1)

    let m3u = PowerToolsEngine.generateM3U8Playlist(items: hits)
    let pathLine = m3u.split(separator: "\n").last.map(String.init) ?? ""
    #expect(FileManager.default.fileExists(atPath: pathLine))

    let html = PowerToolsEngine.generateHTMLFileList(title: "t", query: "<script>alert(1)</script>", baseDir: dir, items: hits)
    #expect(!html.contains("<script>alert(1)</script>"))
    #expect(!html.contains("<b>.mp4"))
    // href must be a percent-encoded file URL that resolves back to the real file
    let hrefStart = try #require(html.range(of: "href=\"file://"))
    let rest = html[hrefStart.upperBound...]
    let hrefEnd = try #require(rest.firstIndex(of: "\""))
    let href = "file://" + rest[..<hrefEnd].replacingOccurrences(of: "&amp;", with: "&")
    let resolved = try #require(URL(string: href))
    #expect(FileManager.default.fileExists(atPath: resolved.path))
}

@Test func qaReplaceKeepsNoStagingLeftovers() async throws {
    let root = try makeTempDir("replace")
    defer { try? FileManager.default.removeItem(at: root) }
    let src = root.appendingPathComponent("src"), dst = root.appendingPathComponent("dst")
    try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
    try "new".write(to: src.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "old".write(to: dst.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)

    let controller = TransferJobController()
    let summary = await TransferQueueEngine.execute(
        jobID: UUID(), mode: .copy, sources: [src.appendingPathComponent("a.txt")], destDir: dst,
        controller: controller, onProgress: { _ in },
        onConflict: { _ in controller.resolveConflict(TransferConflictDecision(choice: .replace, applyToAll: false)) }
    )
    #expect(summary.completedCount == 1)
    #expect(try String(contentsOf: dst.appendingPathComponent("a.txt"), encoding: .utf8) == "new")
    #expect(try FileManager.default.contentsOfDirectory(atPath: dst.path) == ["a.txt"])
}

@Test func qaCancelMidCopyLeavesSourceAndNoPartialFile() async throws {
    let root = try makeTempDir("cancel")
    defer { try? FileManager.default.removeItem(at: root) }
    let src = root.appendingPathComponent("big.bin"), dst = root.appendingPathComponent("dst")
    try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
    #expect(FileManager.default.createFile(atPath: src.path, contents: nil))
    let h = try FileHandle(forWritingTo: src)
    try h.truncate(atOffset: 1024 * 1024 * 1024)
    try h.close()

    let controller = TransferJobController()
    let summary = await TransferQueueEngine.execute(
        jobID: UUID(), mode: .copy, sources: [src], destDir: dst, controller: controller,
        onProgress: { s in if s.copiedBytes > 0 && s.copiedBytes < s.totalBytes { controller.cancel() } },
        onConflict: { _ in }
    )
    #expect(summary.wasCancelled)
    #expect(FileManager.default.fileExists(atPath: src.path))
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: dst.path)
    #expect(leftovers.isEmpty, "left behind: \(leftovers)")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MX_QA_VOLUME"] != nil))
func qaCrossVolumeMoveFolderWithTagsToFSKitVolume() async throws {
    let fm = FileManager.default
    let volume = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MX_QA_VOLUME"]))
    let src = try makeTempDir("xvol")
    defer { try? fm.removeItem(at: src) }
    let folder = src.appendingPathComponent("Album Đà Lạt")
    try fm.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
    try "a".write(to: folder.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "b".write(to: folder.appendingPathComponent("sub/b.txt"), atomically: true, encoding: .utf8)
    let tag = Array("red".utf8)
    #expect(setxattr(folder.appendingPathComponent("a.txt").path, "com.macexplorer.qa", tag, tag.count, 0, 0) == 0)

    let dest = volume.appendingPathComponent("qa-\(UUID().uuidString)")
    try fm.createDirectory(at: dest, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dest) }

    let summary = await TransferQueueEngine.execute(
        jobID: UUID(), mode: .cut, sources: [folder], destDir: dest,
        controller: TransferJobController(), onProgress: { _ in }, onConflict: { _ in }
    )
    #expect(summary.errorMessage == nil, "\(summary.errorMessage ?? "")")
    #expect(summary.movedPairs.count == 1)
    #expect(!fm.fileExists(atPath: folder.path))
    #expect(try String(contentsOf: dest.appendingPathComponent("Album Đà Lạt/sub/b.txt"), encoding: .utf8) == "b")

    let stat = NTFSManager.statVolume(at: volume)
    let cap = FileSystemWorker.resolveVolumeCapacity(
        totalResource: nil, freeImportant: 0, freeStandard: nil, statTotal: stat.totalBytes, statFree: stat.freeBytes
    )
    #expect(cap.totalBytes > 0 && cap.freeBytes > 0 && cap.freeBytes <= cap.totalBytes)
}

@Test func qaICloudPlaceholderEdgeNames() {
    #expect(FileSystemWorker.parseICloudPlaceholder(rawName: ".icloud", url: nil) == nil)
    #expect(FileSystemWorker.parseICloudPlaceholder(rawName: "report.icloud", url: nil) == nil)
    let vn = FileSystemWorker.parseICloudPlaceholder(rawName: ".Ảnh cưới.HEIC.icloud", url: nil)
    #expect(vn?.displayName == "Ảnh cưới.HEIC")
    #expect(vn?.extensionLower == "heic")
}
