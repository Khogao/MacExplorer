import Foundation
import Testing
@testable import MacExplorer

@Test func formatSizeScalesCleanly() {
    #expect(formatSize(0) == "0 B")
    #expect(formatSize(512) == "512 B")
    #expect(formatSize(1024) == "1.00 KB")
    #expect(formatSize(15 * 1024) == "15.0 KB")
    #expect(formatSize(2 * 1024 * 1024) == "2.00 MB")
    #expect(formatSize(3 * 1024 * 1024 * 1024) == "3.00 GB")
}

@Test func classifyFileMapsCommonExtensions() {
    #expect(classifyFile(isDir: true, extLower: "swift") == .directory)
    #expect(classifyFile(isDir: false, extLower: "png") == .image)
    #expect(classifyFile(isDir: false, extLower: "heic") == .image)
    #expect(classifyFile(isDir: false, extLower: "swift") == .code)
    #expect(classifyFile(isDir: false, extLower: "rs") == .code)
    #expect(classifyFile(isDir: false, extLower: "md") == .markdown)
    #expect(classifyFile(isDir: false, extLower: "zip") == .archive)
    #expect(classifyFile(isDir: false, extLower: "pdf") == .document)
    #expect(classifyFile(isDir: false, extLower: "unknownext") == .other)
}

@Test func breadcrumbSegmentsSplitsUnixPath() {
    let segs = breadcrumbSegments(for: URL(fileURLWithPath: "/Users/phile/Antigravity/MacExplorer"))
    #expect(segs.count == 5)
    #expect(segs[0].0 == "Macintosh HD")
    #expect(segs[0].1.path == "/")
    #expect(segs[4].0 == "MacExplorer")
}

@Test func tabSortingKeepsFoldersFirst() {
    var tab = TabState(id: 1, initialDir: URL(fileURLWithPath: "/tmp"))
    tab.entries = [
        FileEntry(name: "a.txt", path: URL(fileURLWithPath: "/tmp/a.txt"), isDir: false, size: 100, modified: nil, extensionLower: "txt", kind: .code, isHidden: false),
        FileEntry(name: "z_dir", path: URL(fileURLWithPath: "/tmp/z_dir"), isDir: true, size: 0, modified: nil, extensionLower: "", kind: .directory, isHidden: false),
    ]
    tab.rebuildView()
    #expect(tab.filteredEntries.count == 2)
    #expect(tab.filteredEntries[0].name == "z_dir")
    #expect(tab.filteredEntries[1].name == "a.txt")
}

@Test func tabHistoryBackAndForward() {
    var tab = TabState(id: 1, initialDir: URL(fileURLWithPath: "/"))
    tab.navigateTo(URL(fileURLWithPath: "/Users"))
    tab.navigateTo(URL(fileURLWithPath: "/Users/phile"))
    #expect(tab.canGoBack)
    #expect(!tab.canGoForward)

    let back = tab.goBack()
    #expect(back?.0.path == "/Users")
    #expect(tab.canGoForward)

    let fwd = tab.goForward()
    #expect(fwd?.0.path == "/Users/phile")
}

@Test func normalizeSMBAcceptsSMBAndUNC() {
    #expect((try? normalizeSMBAddress("smb://192.168.1.10/Media").get()) == "smb://192.168.1.10/Media")
    #expect((try? normalizeSMBAddress(#"\\nas\backup\"#).get()) == "smb://nas/backup")
    if case .success = normalizeSMBAddress("   ") { Issue.record("Should reject empty") }
    if case .success = normalizeSMBAddress("192.168.1.10") { Issue.record("Should require share") }
    if case .success = normalizeSMBAddress("smb://nas/share/../admin") { Issue.record("Should reject traversal") }
}

@Test func userStorePersistenceRoundtrip() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tmp) }

    let store = UserStore(configDir: tmp)
    let demoFile = tmp.appendingPathComponent("demo.swift")
    try store.setTags(paths: [demoFile], tag: .orange)
    #expect(store.tag(for: demoFile) == .orange)
    #expect(store.count(for: .orange) == 1)

    let folder = tmp.appendingPathComponent("Projects")
    let pinned = try store.togglePin(folder)
    #expect(pinned)
    #expect(store.isPinned(folder))

    try store.addNetworkLocation(label: "Home NAS", address: "smb://192.168.1.10/Media")
    #expect(store.networkLocations.count == 1)

    let reloaded = UserStore(configDir: tmp)
    #expect(reloaded.tag(for: demoFile) == .orange)
    #expect(reloaded.isPinned(folder))
    #expect(reloaded.networkLocations.count == 1)
}

@Test func fileSystemWorkerPreviewAndSearch() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerFS-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let worker = FileSystemWorker()
    let sub = try await worker.createFolder(named: "Alpha", in: tmp)
    let helloFile = tmp.appendingPathComponent("hello.swift")
    try "let greeting = \"hello\"\nprint(greeting)\n".write(to: helloFile, atomically: true, encoding: .utf8)

    let entries = try await worker.listDirectory(at: tmp)
    #expect(entries.count == 2)

    let renamed = try await worker.rename(from: sub, to: "Beta")
    #expect(renamed.lastPathComponent == "Beta")

    let indexer = SearchIndexer()
    let count = await indexer.buildIndex(roots: [tmp])
    #expect(count >= 2)
    let (results, _) = await indexer.search(query: "hello swift")
    #expect(results.contains(where: { $0.name == "hello.swift" }))

    let preview = PreviewEngine()
    let codePayload = await preview.loadPreview(for: helloFile)
    if case .code(_, let lang, let lines, false, _) = codePayload {
        #expect(lang == "Swift")
        #expect(lines.count >= 2)
    } else {
        Issue.record("Expected code preview payload")
    }
}

@Test func aiPlanParserSandboxAndUndoRoundtrip() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerAI-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let doc = tmp.appendingPathComponent("report.pdf")
    try Data("dummy".utf8).write(to: doc)

    let rawJSON = """
    ```json
    {
      "summary": "Organize PDF and test safety blocks",
      "operations": [
        { "kind": "mkdir", "destination": "PDFs", "reason": "Group PDFs" },
        { "kind": "move", "source": "report.pdf", "destination": "PDFs/report.pdf", "reason": "Move PDF" },
        { "kind": "move", "source": "../secret.txt", "destination": "stolen.txt", "reason": "Traversal attack" },
        { "kind": "trash", "source": "junk.tmp", "reason": "Hallucinated non-existent file" },
        { "kind": "delete", "source": "report.pdf", "reason": "Forbidden permanent delete" }
      ]
    }
    ```
    """

    let plan = try AIPlanParser.parseAndValidate(rawText: rawJSON, baseDir: tmp, existingNames: ["report.pdf"])
    #expect(plan.operations.count == 4) // junk.tmp hallucination silently dropped!
    #expect(plan.enabledValidCount == 2)
    #expect(plan.operations[0].isValid)
    #expect(plan.operations[1].isValid)
    #expect(!plan.operations[2].isValid)
    #expect(!plan.operations[3].isValid)

    let assistant = AIAssistant()
    let execResult = await assistant.executePlan(plan)
    #expect(execResult.errorMessage == nil)
    #expect(execResult.appliedCount == 2)
    let undoBatch = execResult.undoBatch
    #expect(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("PDFs/report.pdf").path))

    let undone = try await assistant.undoBatch(undoBatch)
    #expect(undone == 2)
    #expect(FileManager.default.fileExists(atPath: doc.path))
    #expect(!FileManager.default.fileExists(atPath: tmp.appendingPathComponent("PDFs").path))
}

@Test func previewEngineRoutesRichFormats() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerRichPrev-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let html = tmp.appendingPathComponent("index.html")
    try "<h1>Hello</h1>".write(to: html, atomically: true, encoding: .utf8)
    let csv = tmp.appendingPathComponent("data.csv")
    try "Name,Price\nVilla,1200\n".write(to: csv, atomically: true, encoding: .utf8)
    let pdf = tmp.appendingPathComponent("doc.pdf")
    try Data("%PDF-1.4".utf8).write(to: pdf)
    let json = tmp.appendingPathComponent("config.json")
    try #"{"app":"MacExplorer","fast":true,"count":42}"#.write(to: json, atomically: true, encoding: .utf8)

    let engine = PreviewEngine()
    if case .jsonTree(_, let nodes, _, _, _) = await engine.loadPreview(for: json) {
        #expect(nodes.first?.children?.count == 3)
    } else {
        Issue.record("Expected .jsonTree payload for .json")
    }
    if case .web(_, let lines, _, _, let label) = await engine.loadPreview(for: html) {
        #expect(label == "Live HTML")
        #expect(lines.first == "<h1>Hello</h1>")
    } else {
        Issue.record("Expected .web payload for .html")
    }

    if case .csv(_, let headers, let rows, _, _, _) = await engine.loadPreview(for: csv) {
        #expect(headers == ["Name", "Price"])
        #expect(rows.first == ["Villa", "1200"])
    } else {
        Issue.record("Expected .csv payload for .csv")
    }

    if case .pdf = await engine.loadPreview(for: pdf) {
        // OK
    } else {
        Issue.record("Expected .pdf payload for .pdf")
    }

    let webm = tmp.appendingPathComponent("clip.webm")
    try Data("webm".utf8).write(to: webm)
    if case .webMedia(_, let isVid, _, _) = await engine.loadPreview(for: webm) {
        #expect(isVid)
    } else {
        Issue.record("Expected video .webMedia payload for .webm")
    }

    let ogg = tmp.appendingPathComponent("track.ogg")
    try Data("ogg".utf8).write(to: ogg)
    if case .webMedia(_, let isVid, _, _) = await engine.loadPreview(for: ogg) {
        #expect(!isVid)
    } else {
        Issue.record("Expected audio .webMedia payload for .ogg")
    }

    let mpd = tmp.appendingPathComponent("stream.mpd")
    try #"<MPD><Representation id="1" mimeType="video/mp4" codecs="avc1" width="1920" height="1080" bandwidth="4500000"></Representation></MPD>"#.write(to: mpd, atomically: true, encoding: .utf8)
    if case .dashManifest(_, let tracks, _, _, _) = await engine.loadPreview(for: mpd) {
        #expect(tracks.count == 1)
        #expect(tracks.first?.resolution == "1920 × 1080")
    } else {
        Issue.record("Expected .dashManifest payload for .mpd")
    }

    for ext in ["mkv", "mpg", "vid"] {
        let f = tmp.appendingPathComponent("sample.\(ext)")
        try Data([0x00, 0x01, 0x02]).write(to: f)
        let payload = await engine.loadPreview(for: f)
        if case .hex = payload {
            Issue.record(".\(ext) should not fall back to hex dump")
        }
    }

    let mp3 = tmp.appendingPathComponent("song.mp3")
    try Data("mp3".utf8).write(to: mp3)
    if case .media(_, let isVideo, _, _) = await engine.loadPreview(for: mp3) {
        #expect(!isVideo)
    } else {
        Issue.record("Expected audio .media payload for .mp3")
    }

    let model3d = tmp.appendingPathComponent("house.usdz")
    try Data("usdz".utf8).write(to: model3d)
    if case .quickLookDoc(_, let label, _) = await engine.loadPreview(for: model3d) {
        #expect(label.contains("USDZ"))
    } else {
        Issue.record("Expected .quickLookDoc payload for .usdz")
    }
}

@Test func contentSearchFindsLinesAndSkipsSecrets() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerContentSearch-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    try "line one\nlet project = \"ThuThiem\"\nline three\n".write(
        to: tmp.appendingPathComponent("notes.swift"),
        atomically: true,
        encoding: .utf8
    )
    try "API_KEY=ThuThiemSecret\n".write(
        to: tmp.appendingPathComponent(".env"),
        atomically: true,
        encoding: .utf8
    )
    try "ThuThiem token\n".write(
        to: tmp.appendingPathComponent("my_secret.txt"),
        atomically: true,
        encoding: .utf8
    )

    let engine = ContentSearchEngine()
    let (hits, _) = await engine.search(query: "ThuThiem", in: tmp)
    #expect(hits.count == 1)
    #expect(hits.first?.fileName == "notes.swift")
    #expect(hits.first?.lineNumber == 2)
}

@Test func aiInstantViewActionsParseVietnameseAndEnglish() {
    let assistant = AIAssistant()
    #expect(assistant.parseInstantViewAction("lọc file pdf", entries: []) == .filter("pdf"))
    #expect(assistant.parseInstantViewAction("sắp xếp theo dung lượng giảm dần", entries: []) == .sort(.size, .desc))
    #expect(assistant.parseInstantViewAction("select all swift", entries: []) == .selectMatching("swift"))
    #expect(assistant.parseInstantViewAction("find video files", entries: []) == .searchFolder("video files"))
    #expect(assistant.parseInstantViewAction("tìm file video", entries: []) == .searchFolder("file video"))
    #expect(assistant.parseInstantViewAction("file này chứa gì?", entries: []) == nil)
}

@Test func ntfsManagerDeviceValidationAndBadges() {
    #expect(NTFSManager.isValidBSDDeviceNode("/dev/disk4s1"))
    #expect(NTFSManager.isValidBSDDeviceNode("/dev/disk12s2"))
    #expect(!NTFSManager.isValidBSDDeviceNode("/dev/disk4s1; rm -rf /"))
    #expect(!NTFSManager.isValidBSDDeviceNode("/Volumes/500"))
    #expect(!NTFSManager.isValidBSDDeviceNode(""))

    let roDrive = DriveInfo(name: "500", root: URL(fileURLWithPath: "/Volumes/500"), formatName: "NTFS", totalBytes: 500, freeBytes: 300, isNetwork: false, isRemovable: true, isNTFS: true, isReadOnly: true, deviceNode: "/dev/disk4s1")
    #expect(roDrive.badgeLabel == "NTFS · RO")
    let rwDrive = DriveInfo(name: "500", root: URL(fileURLWithPath: "/Volumes/500"), formatName: "NTFS", totalBytes: 500, freeBytes: 300, isNetwork: false, isRemovable: true, isNTFS: true, isReadOnly: false, deviceNode: "/dev/disk4s1")
    #expect(rwDrive.badgeLabel == "NTFS · R/W")

    let anylinux = NTFSDriverStatus(anylinuxfsPath: "/opt/homebrew/bin/anylinuxfs", ntfs3gPath: "/opt/homebrew/bin/ntfs-3g", hasFuseT: true, hasMacFUSE: false, hasHomebrew: true)
    #expect(anylinux.preferredBackend == .anylinuxfs)
    let fuseOnly = NTFSDriverStatus(anylinuxfsPath: nil, ntfs3gPath: "/opt/homebrew/bin/ntfs-3g", hasFuseT: true, hasMacFUSE: false, hasHomebrew: true)
    #expect(fuseOnly.preferredBackend == .fuseT)
    let missing = NTFSDriverStatus(anylinuxfsPath: nil, ntfs3gPath: nil, hasFuseT: false, hasMacFUSE: false, hasHomebrew: false)
    #expect(missing.preferredBackend == .none)

    // Regression: FSKit NTFS volumes return volumeAvailableCapacityForImportantUsage == 0 (non-nil)
    // and must fall back to volumeAvailableCapacity or POSIX statfs f_bavail * f_bsize.
    let fskitFallback = FileSystemWorker.resolveVolumeCapacity(
        totalResource: 500_107_825_152,
        freeImportant: 0,
        freeStandard: 0,
        statTotal: 500_107_825_152,
        statFree: 348_246_704_128
    )
    #expect(fskitFallback.totalBytes == 500_107_825_152)
    #expect(fskitFallback.freeBytes == 348_246_704_128)

    // APFS volume with valid important-usage capacity keeps purgeable-aware value
    let apfs = FileSystemWorker.resolveVolumeCapacity(
        totalResource: 994_662_584_320,
        freeImportant: 870_000_000_000,
        freeStandard: 810_000_000_000,
        statTotal: 994_662_584_320,
        statFree: 810_000_000_000
    )
    #expect(apfs.freeBytes == 870_000_000_000)

    // Genuinely full disk stays 0 B free
    let fullDisk = FileSystemWorker.resolveVolumeCapacity(
        totalResource: 100_000,
        freeImportant: 0,
        freeStandard: 0,
        statTotal: 100_000,
        statFree: 0
    )
    #expect(fullDisk.freeBytes == 0)
}

@Test func cloudStorageLabelsAndICloudPlaceholders() throws {
    // Single provider gets clean name; multiple accounts keep disambiguating suffix
    let singleGD = PowerToolsEngine.formatCloudStorageLabel(
        folderName: "GoogleDrive-phi@gmail.com",
        siblingNames: ["GoogleDrive-phi@gmail.com", "OneDrive-Personal"]
    )
    #expect(singleGD.label == "Google Drive")

    let multiGD = PowerToolsEngine.formatCloudStorageLabel(
        folderName: "GoogleDrive-work@co.com",
        siblingNames: ["GoogleDrive-phi@gmail.com", "GoogleDrive-work@co.com"]
    )
    #expect(multiGD.label == "Google Drive (work@co.com)")

    // Evicted .icloud placeholder parsing (name strip + binary plist metadata)
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerICloud-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let stubURL = tmp.appendingPathComponent(".Quarterly Report.pdf.icloud")
    let plistDict: [String: Any] = [
        "NSURLNameKey": "Quarterly Report.pdf",
        "NSURLFileSizeKey": NSNumber(value: 2_450_000)
    ]
    let plistData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .binary, options: 0)
    try plistData.write(to: stubURL)

    let parsed = FileSystemWorker.parseICloudPlaceholder(rawName: stubURL.lastPathComponent, url: stubURL)
    #expect(parsed?.displayName == "Quarterly Report.pdf")
    #expect(parsed?.extensionLower == "pdf")
    #expect(parsed?.fileSize == 2_450_000)

    // Normal dotfiles and bare .icloud must NOT be misclassified
    #expect(FileSystemWorker.parseICloudPlaceholder(rawName: ".gitignore", url: nil) == nil)
    #expect(FileSystemWorker.parseICloudPlaceholder(rawName: ".icloud", url: nil) == nil)
    #expect(FileSystemWorker.parseICloudPlaceholder(rawName: "notes.icloud", url: nil) == nil)
}

@Test func searchIndexerFileTypeAndRecursiveFolderSearch() throws {
    let q1 = SearchIndexer.parseFileTypeQuery("video files")
    #expect(q1.kind == .video)
    #expect(q1.remainingTokens.isEmpty)

    let q2 = SearchIndexer.parseFileTypeQuery("video files 2024")
    #expect(q2.kind == .video)
    #expect(q2.remainingTokens == ["2024"])

    // Type keywords inside ordinary name queries must not hijack them into a type filter
    let qName = SearchIndexer.parseFileTypeQuery("Tuan Anh")
    #expect(qName.kind == nil)
    #expect(qName.remainingTokens == ["tuan", "anh"])
    let qWord = SearchIndexer.parseFileTypeQuery("word count")
    #expect(qWord.kind == nil)
    #expect(SearchIndexer.parseFileTypeQuery("kind:pdf report").kind == .document)
    #expect(SearchIndexer.parseFileTypeQuery("tệp ảnh").kind == .image)

    let q3 = SearchIndexer.parseFileTypeQuery("phim")
    #expect(q3.kind == .video)

    let q4 = SearchIndexer.parseFileTypeQuery("ảnh")
    #expect(q4.kind == .image)

    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerVideoSearch-\(UUID().uuidString)")
    let sub = tmp.appendingPathComponent("Subfolder/Deep")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    try Data([0x00, 0x01]).write(to: tmp.appendingPathComponent("clip1.mp4"))
    try Data([0x00, 0x02]).write(to: sub.appendingPathComponent("movie_2024.mkv"))
    try "hello".write(to: tmp.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
    try "img".write(to: sub.appendingPathComponent("cover.jpg"), atomically: true, encoding: .utf8)

    let (allVideos, _) = SearchIndexer.searchInDirectory(tmp, query: "video files", limit: 50)
    #expect(allVideos.count == 2)
    #expect(Set(allVideos.map(\.name)) == Set(["clip1.mp4", "movie_2024.mkv"]))

    let (filteredVideos, _) = SearchIndexer.searchInDirectory(tmp, query: "video files 2024", limit: 50)
    #expect(filteredVideos.count == 1)
    #expect(filteredVideos.first?.name == "movie_2024.mkv")

    // Playlist (.m3u8) & HTML list export
    let m3u = PowerToolsEngine.generateM3U8Playlist(items: allVideos)
    #expect(m3u.hasPrefix("#EXTM3U\n"))
    #expect(m3u.contains("#EXTINF:-1,clip1.mp4"))
    #expect(m3u.contains("movie_2024.mkv"))

    let xssItem = SearchResultItem(
        name: "A&B <script>.mp4",
        url: tmp.appendingPathComponent("A&B <script>.mp4"),
        isDir: false,
        fromSpotlight: false,
        fileSize: 1024
    )
    let html = PowerToolsEngine.generateHTMLFileList(
        title: "Videos",
        query: "video files",
        baseDir: tmp,
        items: allVideos + [xssItem]
    )
    #expect(html.contains("<!DOCTYPE html>"))
    #expect(html.contains("A&amp;B &lt;script&gt;.mp4"))
    #expect(!html.contains("A&B <script>.mp4"))
    #expect(html.contains("Files: <strong>3</strong>"))
}

@Test func archiveEngineZipSlipAndTarExtraction() async throws {
    #expect(ArchiveEngine.isSafeArchiveEntryPath("docs/readme.md"))
    #expect(!ArchiveEngine.isSafeArchiveEntryPath("../escape.txt"))
    #expect(!ArchiveEngine.isSafeArchiveEntryPath("/etc/passwd"))
    #expect(!ArchiveEngine.isSafeArchiveEntryPath("a/../../b.txt"))

    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerArch-\(UUID().uuidString)")
    let srcDir = tmp.appendingPathComponent("src")
    let outDir = tmp.appendingPathComponent("out")
    try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    try "hello archive".write(to: srcDir.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
    let archiveURL = tmp.appendingPathComponent("bundle.tar.gz")

    let tar = Process()
    tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
    tar.arguments = ["-czf", archiveURL.path, "-C", srcDir.path, "note.txt"]
    try tar.run()
    tar.waitUntilExit()
    #expect(tar.terminationStatus == 0)

    let engine = ArchiveEngine()
    let listing = await engine.listContents(of: archiveURL)
    #expect(listing?.formatLabel == "TAR.GZ Archive")
    #expect(listing?.entries.contains("note.txt") == true)

    let extracted = try await engine.extractSingleEntry("note.txt", from: archiveURL, into: outDir)
    #expect(try String(contentsOf: extracted, encoding: .utf8) == "hello archive")
}

@Test func detailsColumnConfigClampsAndPreservesName() {
    let cfg = DetailsColumnConfig(order: [.modified, .size], widths: ["size": 9999, "modified": 10])
    #expect(cfg.order.first == .name)
    #expect(cfg.width(for: .size) == CGFloat(DetailsColumnID.size.maxWidth))
    #expect(cfg.width(for: .modified) == CGFloat(DetailsColumnID.modified.minWidth))
}

@Test func fileSystemWorkerBlocksSelfDescendantPaste() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerSelfPaste-\(UUID().uuidString)")
    let parent = tmp.appendingPathComponent("Parent")
    let child = parent.appendingPathComponent("Child")
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let worker = FileSystemWorker()
    let (copyCount, _) = try await worker.paste(mode: .copy, sources: [parent], destDir: child)
    #expect(copyCount == 0)
    let (cutCount, moved) = try await worker.paste(mode: .cut, sources: [parent], destDir: parent)
    #expect(cutCount == 0)
    #expect(moved.isEmpty)
}

@Test func rustCoreBridgeStorageDuplicatesAndSearchRoundtrip() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerRustBridge-\(UUID().uuidString)")
    let sub = tmp.appendingPathComponent("Sub")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let dupBytes = Data(repeating: 0xAB, count: 4096)
    try dupBytes.write(to: tmp.appendingPathComponent("copy1.dat"))
    try dupBytes.write(to: sub.appendingPathComponent("copy2.dat"))
    try "hello rust core bridge\nsecond line".write(to: sub.appendingPathComponent("readme.txt"), atomically: true, encoding: .utf8)
    try "SECRET=rust core bridge".write(to: tmp.appendingPathComponent(".env"), atomically: true, encoding: .utf8)

    let storage = await RustCoreBridge.scanStorage(at: tmp)
    #expect(storage.count == 2)
    #expect(storage.first?.name == "Sub")
    #expect((storage.first?.bytes ?? 0) >= 4096)

    let dupes = await RustCoreBridge.findDuplicates(at: tmp, minBytes: 1024, maxGroups: 50)
    #expect(dupes.count == 1)
    #expect(dupes.first?.paths.count == 2)
    #expect(dupes.first?.wasted_bytes == 4096)

    let hits = await RustCoreBridge.fastContentSearch(at: tmp, query: "rust core bridge", maxHits: 20).hits
    #expect(hits.count == 1)
    #expect(hits.first?.file_name == "readme.txt")
}

private func currentResidentBytes() -> UInt64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    return kr == KERN_SUCCESS ? info.resident_size : 0
}

private final class PeakBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0
    func record(_ v: UInt64) { lock.withLock { value = max(value, v) } }
    var peak: UInt64 { lock.withLock { value } }
}

@Test func transferQueueCopyKeepsXattrsAndBoundedMemory() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("mx-transfer-\(UUID().uuidString)")
    let srcDir = root.appendingPathComponent("src")
    let dstDir = root.appendingPathComponent("dst")
    try fm.createDirectory(at: srcDir.appendingPathComponent("folder"), withIntermediateDirectories: true)
    try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    // 384 MB sparse file: without per-chunk autoreleasepool RSS grows by the whole file size.
    let bigURL = srcDir.appendingPathComponent("big.bin")
    let fileSize: UInt64 = 384 * 1024 * 1024
    #expect(fm.createFile(atPath: bigURL.path, contents: nil))
    let h = try FileHandle(forWritingTo: bigURL)
    try h.truncate(atOffset: fileSize)
    try h.close()

    let attr = "com.macexplorer.test"
    let value = Array("tag-red".utf8)
    let folderURL = srcDir.appendingPathComponent("folder")
    #expect(setxattr(bigURL.path, attr, value, value.count, 0, 0) == 0)
    #expect(setxattr(folderURL.path, attr, value, value.count, 0, 0) == 0)

    let baseline = currentResidentBytes()
    let peak = PeakBox()
    let summary = await TransferQueueEngine.execute(
        jobID: UUID(),
        mode: .copy,
        sources: [bigURL, folderURL],
        destDir: dstDir,
        controller: TransferJobController(),
        onProgress: { _ in peak.record(currentResidentBytes()) },
        onConflict: { _ in }
    )

    #expect(summary.completedCount == 2)
    #expect(summary.errorMessage == nil)
    let copied = dstDir.appendingPathComponent("big.bin")
    let copiedSize = (try? fm.attributesOfItem(atPath: copied.path)[.size] as? NSNumber)?.uint64Value
    #expect(copiedSize == fileSize)
    #expect(getxattr(copied.path, attr, nil, 0, 0, 0) == value.count)
    #expect(getxattr(dstDir.appendingPathComponent("folder").path, attr, nil, 0, 0, 0) == value.count)

    let growth = peak.peak > baseline ? peak.peak - baseline : 0
    #expect(growth < 160 * 1024 * 1024, "RSS grew \(growth >> 20) MB while streaming a 384 MB file")
}

@Test func folderSearchStopsWhenRustCancelTokenFires() throws {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent("mx-search-cancel-\(UUID().uuidString)")
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    try Data([0x01]).write(to: tmp.appendingPathComponent("clip.mp4"))

    let live = RustCancelToken()
    #expect(SearchIndexer.searchInDirectory(tmp, query: "clip", cancelToken: live).results.count == 1)

    let cancelled = RustCancelToken()
    cancelled.cancel()
    #expect(SearchIndexer.searchInDirectory(tmp, query: "clip", cancelToken: cancelled).results.isEmpty)
}

private func makeMergeFixture(_ fm: FileManager) throws -> (root: URL, src: URL, dst: URL) {
    let root = fm.temporaryDirectory.appendingPathComponent("mx-merge-\(UUID().uuidString)")
    let src = root.appendingPathComponent("src")
    let dst = root.appendingPathComponent("dst")
    try fm.createDirectory(at: src.appendingPathComponent("Photos/sub"), withIntermediateDirectories: true)
    try fm.createDirectory(at: dst.appendingPathComponent("Photos"), withIntermediateDirectories: true)
    try "new-a".write(to: src.appendingPathComponent("Photos/a.txt"), atomically: true, encoding: .utf8)
    try "new-b".write(to: src.appendingPathComponent("Photos/sub/b.txt"), atomically: true, encoding: .utf8)
    try "old-a".write(to: dst.appendingPathComponent("Photos/a.txt"), atomically: true, encoding: .utf8)
    try "keep-me".write(to: dst.appendingPathComponent("Photos/only-in-dest.txt"), atomically: true, encoding: .utf8)
    return (root, src, dst)
}

/// Answers folder clashes with Merge and file clashes with Keep Both; records what was asked.
private final class MergeResponder: @unchecked Sendable {
    let controller = TransferJobController()
    private let lock = NSLock()
    private var asked: [(name: String, canMerge: Bool)] = []
    var prompts: [(name: String, canMerge: Bool)] { lock.withLock { asked } }
    func respond(_ p: TransferConflictPrompt) {
        lock.withLock { asked.append((p.sourceURL.lastPathComponent, p.canMerge)) }
        controller.resolveConflict(TransferConflictDecision(choice: p.canMerge ? .merge : .keepBoth, applyToAll: false))
    }
}

@Test func transferQueueMergeFoldersKeepsDestinationOnlyFiles() async throws {
    let fm = FileManager.default
    let (root, src, dst) = try makeMergeFixture(fm)
    defer { try? fm.removeItem(at: root) }

    let responder = MergeResponder()
    let summary = await TransferQueueEngine.execute(
        jobID: UUID(), mode: .copy, sources: [src.appendingPathComponent("Photos")], destDir: dst,
        controller: responder.controller, onProgress: { _ in }, onConflict: { responder.respond($0) }
    )
    #expect(summary.errorMessage == nil)
    #expect(responder.prompts.map(\.name) == ["Photos", "a.txt"])
    #expect(responder.prompts.map(\.canMerge) == [true, false])

    let merged = dst.appendingPathComponent("Photos")
    #expect(try String(contentsOf: merged.appendingPathComponent("only-in-dest.txt"), encoding: .utf8) == "keep-me")
    #expect(try String(contentsOf: merged.appendingPathComponent("a.txt"), encoding: .utf8) == "old-a")
    #expect(try String(contentsOf: merged.appendingPathComponent("a copy.txt"), encoding: .utf8) == "new-a")
    #expect(try String(contentsOf: merged.appendingPathComponent("sub/b.txt"), encoding: .utf8) == "new-b")
    #expect(fm.fileExists(atPath: src.appendingPathComponent("Photos/a.txt").path))
}

@Test func transferQueueMergeMoveRemovesEmptiedSourceAndUndoRestoresIt() async throws {
    let fm = FileManager.default
    let (root, src, dst) = try makeMergeFixture(fm)
    defer { try? fm.removeItem(at: root) }

    let responder = MergeResponder()
    let summary = await TransferQueueEngine.execute(
        jobID: UUID(), mode: .cut, sources: [src.appendingPathComponent("Photos")], destDir: dst,
        controller: responder.controller, onProgress: { _ in }, onConflict: { responder.respond($0) }
    )
    #expect(summary.errorMessage == nil)
    #expect(!fm.fileExists(atPath: src.appendingPathComponent("Photos").path))
    #expect(fm.fileExists(atPath: dst.appendingPathComponent("Photos/only-in-dest.txt").path))
    #expect(fm.fileExists(atPath: dst.appendingPathComponent("Photos/sub/b.txt").path))

    // Undo (same steps the view model pushes) must recreate the removed source folders.
    let steps = summary.movedPairs.reversed().map { AIUndoStep.moveBack(from: $0.to, to: $0.from) }
    _ = try await AIAssistant().undoBatch(AIUndoBatch(summary: "Move", steps: steps))
    #expect(try String(contentsOf: src.appendingPathComponent("Photos/a.txt"), encoding: .utf8) == "new-a")
    #expect(try String(contentsOf: src.appendingPathComponent("Photos/sub/b.txt"), encoding: .utf8) == "new-b")
    #expect(try String(contentsOf: dst.appendingPathComponent("Photos/a.txt"), encoding: .utf8) == "old-a")
}

@Test func transferQueueAPFSClonePreservesDataAndSkipsFIFOsWithoutHanging() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("mx-apfs-fifo-\(UUID().uuidString)")
    let srcDir = root.appendingPathComponent("src")
    let dstDir = root.appendingPathComponent("dst")
    try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    // 1. Regular file + xattr on same volume (APFS clonefile fast path)
    let file = srcDir.appendingPathComponent("hello.txt")
    try Data("apfs-clone-content".utf8).write(to: file)
    let attr = "com.khogao.clone-test"
    let val = Array("tag-ok".utf8)
    #expect(setxattr(file.path, attr, val, val.count, 0, 0) == 0)

    // 2. Top-level FIFO (named pipe) — must be skipped without blocking open()
    let fifo = srcDir.appendingPathComponent("pipe.fifo")
    #expect(mkfifo(fifo.path, 0o600) == 0)

    let controller = TransferJobController()
    let summary = await TransferQueueEngine.execute(
        jobID: UUID(),
        mode: .copy,
        sources: [file, fifo],
        destDir: dstDir,
        controller: controller,
        onProgress: { _ in },
        onConflict: { _ in }
    )
    #expect(summary.completedCount == 1)
    #expect(summary.skippedCount == 1)
    let copied = dstDir.appendingPathComponent("hello.txt")
    #expect(try String(contentsOf: copied, encoding: .utf8) == "apfs-clone-content")
    #expect(getxattr(copied.path, attr, nil, 0, 0, 0) == val.count)
    #expect(!fm.fileExists(atPath: dstDir.appendingPathComponent("pipe.fifo").path))
}

@Test func m3u8SkipsICloudStubsAndSmartCopyListFormatsAllStyles() throws {
    let items: [SearchResultItem] = [
        SearchResultItem(name: "Local.mp4", url: URL(fileURLWithPath: "/tmp/Local.mp4"), isDir: false, fromSpotlight: false),
        SearchResultItem(name: ".Evicted.mp4.icloud", url: URL(fileURLWithPath: "/tmp/.Evicted.mp4.icloud"), isDir: false, fromSpotlight: false),
        SearchResultItem(name: "Subfolder", url: URL(fileURLWithPath: "/tmp/Subfolder"), isDir: true, fromSpotlight: false),
    ]
    let m3u8 = PowerToolsEngine.generateM3U8Playlist(items: items)
    #expect(m3u8.contains("/tmp/Local.mp4"))
    #expect(!m3u8.contains(".icloud"))
    #expect(!m3u8.contains("Subfolder"))

    // Order is kept as given (the caller passes the on-screen order).
    let urls = [
        URL(fileURLWithPath: "/tmp/b [draft].md"),
        URL(fileURLWithPath: "/tmp/a.txt"),
    ]
    #expect(PowerToolsEngine.formatCopyList(urls: urls, style: .filenames) == "b [draft].md\na.txt")
    #expect(PowerToolsEngine.formatCopyList(urls: urls, style: .fullPaths) == "/tmp/b [draft].md\n/tmp/a.txt")
    let md = PowerToolsEngine.formatCopyList(urls: urls, style: .markdownLinks)
    #expect(md.contains("[a.txt](file:///tmp/a.txt)"))
    #expect(md.contains("[b \\[draft\\].md](file:///tmp/b%20%5Bdraft%5D.md)"))
}

@Test func dualPaneFolderDiffClassifiesMissingNewerSizeAndVietnameseNFC() throws {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func entry(_ name: String, dir: String, isDir: Bool = false, size: UInt64 = 100, mtime: Date = t0) -> FileEntry {
        FileEntry(
            name: name,
            path: URL(fileURLWithPath: "\(dir)/\(name)"),
            isDir: isDir,
            size: size,
            modified: mtime,
            created: mtime,
            extensionLower: isDir ? "" : (name as NSString).pathExtension.lowercased(),
            kind: isDir ? .directory : .document,
            isHidden: false
        )
    }

    let left = [
        entry("same.txt", dir: "/L", size: 50, mtime: t0),
        entry("only-left.txt", dir: "/L", size: 10, mtime: t0),
        entry("newer-left.txt", dir: "/L", size: 20, mtime: t0.addingTimeInterval(10)),
        entry("newer-right.txt", dir: "/L", size: 20, mtime: t0),
        entry("size-diff.txt", dir: "/L", size: 200, mtime: t0),
        entry("Đà Lạt.txt".precomposedStringWithCanonicalMapping, dir: "/L", size: 80, mtime: t0),
        entry("Sub", dir: "/L", isDir: true, size: 0, mtime: t0),
    ]
    let right = [
        entry("SAME.TXT", dir: "/R", size: 50, mtime: t0.addingTimeInterval(1.5)), // within 2s tolerance
        entry("only-right.txt", dir: "/R", size: 10, mtime: t0),
        entry("newer-left.txt", dir: "/R", size: 20, mtime: t0),
        entry("newer-right.txt", dir: "/R", size: 20, mtime: t0.addingTimeInterval(30)),
        entry("size-diff.txt", dir: "/R", size: 250, mtime: t0.addingTimeInterval(0.5)),
        entry("Đà Lạt.txt".decomposedStringWithCanonicalMapping, dir: "/R", size: 80, mtime: t0),
        entry("Sub", dir: "/R", isDir: true, size: 0, mtime: t0),
    ]

    let diff = PowerToolsEngine.compareFolders(left: left, right: right)
    #expect(diff.leftOnlyCount == 1)
    #expect(diff.rightOnlyCount == 1)
    #expect(diff.changedCount == 3)
    #expect(diff.identicalCount == 3)
    #expect(diff.leftStatuses[URL(fileURLWithPath: "/L/only-left.txt")] == .leftOnly)
    #expect(diff.rightStatuses[URL(fileURLWithPath: "/R/only-right.txt")] == .rightOnly)
    #expect(diff.leftStatuses[URL(fileURLWithPath: "/L/newer-left.txt")] == .newerLeft)
    #expect(diff.rightStatuses[URL(fileURLWithPath: "/R/newer-right.txt")] == .newerRight)
    #expect(diff.leftStatuses[URL(fileURLWithPath: "/L/size-diff.txt")] == .sizeDiff)
    #expect(diff.leftStatuses[URL(fileURLWithPath: "/L/same.txt")] == .identical)
}

@MainActor
@Test func arrowKeyNavigationAcrossAllViewModes() throws {
    // 1. Deterministic grid column count calculation
    #expect(ExplorerViewModel.gridColumnCount(forWidth: 0) == 1)
    #expect(ExplorerViewModel.gridColumnCount(forWidth: 140) == 1)
    #expect(ExplorerViewModel.gridColumnCount(forWidth: 530) == 4) // (530 - 24 + 10) / 128 = 4
    #expect(ExplorerViewModel.gridColumnCount(forWidth: 900) == 6) // (900 - 24 + 10) / 128 = 6

    let tmpRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("MacExplorerArrowNavTest-\(UUID().uuidString)")
    let subDir = tmpRoot.appendingPathComponent("FolderA")
    try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpRoot) }

    let vm = ExplorerViewModel()
    let now = Date()
    var entries: [FileEntry] = [
        FileEntry(
            name: "FolderA",
            path: subDir,
            isDir: true,
            size: 0,
            modified: now,
            created: now,
            extensionLower: "",
            kind: .directory,
            isHidden: false
        )
    ]
    for i in 1..<10 {
        let name = String(format: "file_%02d.jpg", i)
        entries.append(FileEntry(
            name: name,
            path: tmpRoot.appendingPathComponent(name),
            isDir: false,
            size: 1024,
            modified: now,
            created: now,
            extensionLower: "jpg",
            kind: .image,
            isHidden: false
        ))
    }

    vm.tabs[vm.activeTabIndex].currentDir = tmpRoot
    vm.tabs[vm.activeTabIndex].entries = entries
    vm.tabs[vm.activeTabIndex].filteredEntries = entries
    vm.tabs[vm.activeTabIndex].viewMode = .grid
    vm.gridColumnCount = 4
    vm.selectRow(0)

    // 2. Grid mode: Left/Right move ±1, Down/Up move ±gridColumnCount
    #expect(vm.handleArrowKey(.right) == true)
    #expect(vm.currentTab?.focusedIndex == 1)

    #expect(vm.handleArrowKey(.down) == true)
    #expect(vm.currentTab?.focusedIndex == 5)

    #expect(vm.handleArrowKey(.left) == true)
    #expect(vm.currentTab?.focusedIndex == 4)

    #expect(vm.handleArrowKey(.up) == true)
    #expect(vm.currentTab?.focusedIndex == 0)

    // Shift + Right extends selection in Grid mode
    #expect(vm.handleArrowKey(.right, shift: true) == true)
    #expect(vm.currentTab?.focusedIndex == 1)
    #expect(vm.currentTab?.selectedPaths.count == 2)

    // 3. Details mode: Up/Down move ±1, Left/Right are unhandled
    vm.tabs[vm.activeTabIndex].viewMode = .details
    vm.selectRow(2)
    #expect(vm.handleArrowKey(.down) == true)
    #expect(vm.currentTab?.focusedIndex == 3)
    #expect(vm.handleArrowKey(.up) == true)
    #expect(vm.currentTab?.focusedIndex == 2)
    #expect(vm.handleArrowKey(.left) == false)
    #expect(vm.handleArrowKey(.right) == false)
    #expect(vm.currentTab?.focusedIndex == 2)

    // 4. Miller Columns mode: Up/Down move ±1, Right steps into dir only, Left goes up
    vm.tabs[vm.activeTabIndex].viewMode = .columns
    vm.selectRow(1) // file_01.jpg (not a dir)
    #expect(vm.handleArrowKey(.right) == false)
    #expect(vm.currentTab?.currentDir.standardizedFileURL == tmpRoot.standardizedFileURL)

    vm.selectRow(0) // FolderA (dir)
    #expect(vm.handleArrowKey(.right) == true)
    #expect(vm.currentTab?.currentDir.standardizedFileURL == subDir.standardizedFileURL)

    #expect(vm.handleArrowKey(.left) == true)
    #expect(vm.currentTab?.currentDir.standardizedFileURL == tmpRoot.standardizedFileURL)

    // 5. Thumbnail size resizing, clamping & column count scaling
    let savedThumb = UserDefaults.standard.object(forKey: "ui.thumbnailSize")
    defer {
        if let savedThumb {
            UserDefaults.standard.set(savedThumb, forKey: "ui.thumbnailSize")
        } else {
            UserDefaults.standard.removeObject(forKey: "ui.thumbnailSize")
        }
    }
    vm.resetThumbnailSize()
    #expect(vm.thumbnailSize == ExplorerViewModel.defaultThumbnailSize)
    vm.increaseThumbnailSize()
    #expect(vm.thumbnailSize == 140)
    vm.setThumbnailSize(999)
    #expect(vm.thumbnailSize == ExplorerViewModel.thumbnailSizeRange.upperBound)
    vm.setThumbnailSize(10)
    #expect(vm.thumbnailSize == ExplorerViewModel.thumbnailSizeRange.lowerBound)
    let smallCols = ExplorerViewModel.gridColumnCount(forWidth: 800, minCardWidth: 84)
    let largeCols = ExplorerViewModel.gridColumnCount(forWidth: 800, minCardWidth: 220)
    #expect(smallCols > largeCols)
    vm.resetThumbnailSize()

    // 6. Photos Library arrow-key routing & boundary guard (no-op at bounds)
    vm.tabs[vm.activeTabIndex].isPhotosLibrary = true
    vm.photoGridColumnCount = 4
    vm.photoTotalCount = 3
    vm.selectedPhotoIndex = 0
    #expect(vm.handleArrowKey(.left) == true)
    #expect(vm.selectedPhotoIndex == 0)
    #expect(vm.handleArrowKey(.up) == true)
    #expect(vm.selectedPhotoIndex == 0)
    vm.selectedPhotoIndex = 2
    #expect(vm.handleArrowKey(.right) == true)
    #expect(vm.selectedPhotoIndex == 2)
    vm.tabs[vm.activeTabIndex].isPhotosLibrary = false
}

@Test func securityAndReliabilityRegressionChecks() async throws {
    let fm = FileManager.default
    let tmpBase = fm.temporaryDirectory.appendingPathComponent("MacExplorerSecTest-\(UUID().uuidString)")
    let outsideDir = fm.temporaryDirectory.appendingPathComponent("MacExplorerOutside-\(UUID().uuidString)")
    try fm.createDirectory(at: tmpBase, withIntermediateDirectories: true)
    try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
    defer {
        try? fm.removeItem(at: tmpBase)
        try? fm.removeItem(at: outsideDir)
    }

    // 1. AIPlanParser.safeResolve must block symlink escapes outside baseDir
    let outsideSecret = outsideDir.appendingPathComponent("secret.txt")
    try Data("top-secret".utf8).write(to: outsideSecret)
    let escapeLink = tmpBase.appendingPathComponent("escape_dir")
    try fm.createSymbolicLink(at: escapeLink, withDestinationURL: outsideDir)
    #expect(AIPlanParser.safeResolve(relative: "escape_dir/secret.txt", inside: tmpBase) == nil)
    #expect(AIPlanParser.safeResolve(relative: "escape_dir/new_file.txt", inside: tmpBase) == nil)
    // Normal file inside baseDir must still resolve cleanly
    #expect(AIPlanParser.safeResolve(relative: "normal.txt", inside: tmpBase) != nil)

    // 2. PowerToolsEngine.computeSHA256 must compute exact digest cleanly
    let sampleFile = tmpBase.appendingPathComponent("sample.bin")
    try Data("abc".utf8).write(to: sampleFile)
    let digest = try await PowerToolsEngine.computeSHA256(for: sampleFile)
    #expect(digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

    // 3. SearchIndexer pure file-kind query (empty tokens) must not crash on Spotlight fallback
    let indexer = SearchIndexer()
    let searchOut = await indexer.search(query: "pdf", limit: 10)
    #expect(searchOut.results.count <= 10)

    // 4. Shared Rust thumbs-*.pack store roundtrip via RustCoreBridge
    let packDir = tmpBase.appendingPathComponent("thumb_pack")
    let fakeJpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46])
    #expect(RustCoreBridge.thumbPackPut(cacheDir: packDir, filePath: "/tmp/demo.jpg", mtimeSecs: 1_700_000_000, size: 4096, data: fakeJpeg))
    #expect(RustCoreBridge.thumbPackGet(cacheDir: packDir, filePath: "/tmp/demo.jpg", mtimeSecs: 1_700_000_000, size: 4096) == fakeJpeg)
    #expect(RustCoreBridge.thumbPackGet(cacheDir: packDir, filePath: "/tmp/demo.jpg", mtimeSecs: 1_700_000_001, size: 4096) == nil)

    // 5. TransferQueueEngine byte-for-byte verification catches same-size corruption
    let fileA = tmpBase.appendingPathComponent("a.bin")
    let fileB = tmpBase.appendingPathComponent("b.bin")
    try Data("12345678".utf8).write(to: fileA)
    try Data("12345678".utf8).write(to: fileB)
    #expect(TransferQueueEngine.verifyTreeByteEqual(src: fileA, dst: fileB))
    try Data("1234567X".utf8).write(to: fileB)
    #expect(!TransferQueueEngine.verifyTreeByteEqual(src: fileA, dst: fileB))
}

@Test func darwinFastEnumeratorHardLinkAndVirtualArchiveQuarantine() async throws {
    let fm = FileManager.default
    let tmpBase = fm.temporaryDirectory.appendingPathComponent("MacExplorerFastArchive-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: tmpBase, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmpBase) }

    // 1. DarwinFastEnumerator directory listing & hard-link deduplication
    let subDir = tmpBase.appendingPathComponent("hardlink_dir", isDirectory: true)
    try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
    let origFile = subDir.appendingPathComponent("orig.bin")
    let payload = Data(repeating: 0x41, count: 16_384)
    try payload.write(to: origFile)
    let linkFile = subDir.appendingPathComponent("link.bin")
    try fm.linkItem(at: origFile, to: linkFile)

    if let listed = DarwinFastEnumerator.listDirectory(at: subDir) {
        let names = Set(listed.map(\.name))
        #expect(names.contains("orig.bin"))
        #expect(names.contains("link.bin"))
    }
    if let storage = DarwinFastEnumerator.scanStorage(at: tmpBase) {
        let dirItem = storage.first(where: { $0.name == "hardlink_dir" })
        #expect(dirItem != nil)
        // Hard-linked file should be counted once (not 2 * 16384 = 32768)
        if let dirItem {
            #expect(dirItem.bytes < 28_000)
            #expect(dirItem.itemCount == 2)
        }
    }

    // 2. Virtual archive URL roundtrip, TabState goUp & breadcrumbs
    let zipURL = tmpBase.appendingPathComponent("sample.zip")
    let srcTree = tmpBase.appendingPathComponent("zip_src", isDirectory: true)
    let nestedDir = srcTree.appendingPathComponent("docs", isDirectory: true)
    try fm.createDirectory(at: nestedDir, withIntermediateDirectories: true)
    try Data("hello archive".utf8).write(to: nestedDir.appendingPathComponent("readme.txt"))
    try Data("root note".utf8).write(to: srcTree.appendingPathComponent("top.md"))

    let zipProc = Process()
    zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    zipProc.arguments = ["-c", "-k", "--keepParent", srcTree.path, zipURL.path]
    try zipProc.run()
    zipProc.waitUntilExit()
    #expect(zipProc.terminationStatus == 0)

    let archiveEngine = ArchiveEngine()
    let rootEntries = try await archiveEngine.listVirtualDirectory(archiveURL: zipURL, innerPath: "")
    #expect(rootEntries.contains(where: { $0.name == "zip_src" && $0.isDir }))

    let nestedEntries = try await archiveEngine.listVirtualDirectory(archiveURL: zipURL, innerPath: "zip_src/docs")
    #expect(nestedEntries.contains(where: { $0.name == "readme.txt" && !$0.isDir }))

    var tab = TabState(id: 1, initialDir: tmpBase)
    let virtualDocs = ArchiveEngine.virtualURL(archiveURL: zipURL, innerPath: "zip_src/docs")
    tab.navigateTo(virtualDocs)
    #expect(tab.canGoUp)
    #expect(tab.title == "docs")

    let segs = breadcrumbSegments(for: virtualDocs)
    #expect(segs.contains(where: { $0.0 == "sample.zip" }))
    #expect(segs.last?.0 == "docs")

    let up1 = tab.goUp()
    #expect(up1?.0 == ArchiveEngine.virtualURL(archiveURL: zipURL, innerPath: "zip_src"))
    tab.navigateTo(ArchiveEngine.virtualURL(archiveURL: zipURL, innerPath: ""))
    let upRoot = tab.goUp()
    #expect(upRoot?.0 == tmpBase.standardizedFileURL)

    // 3. com.apple.quarantine propagation on extraction
    let qVal = Data("0081;65a00000;Safari;12345678-1234-1234-1234-1234567890AB".utf8)
    ArchiveEngine.applyQuarantineData(qVal, to: zipURL)
    let extractedFolder = try await archiveEngine.extractAll(archiveURL: zipURL, into: tmpBase)
    let extractedReadme = extractedFolder.appendingPathComponent("zip_src/docs/readme.txt")
    #expect(fm.fileExists(atPath: extractedReadme.path))
    let propagated = ArchiveEngine.readQuarantineXattr(at: extractedReadme)
    #expect(propagated == qVal)
}

@MainActor
@Test func marqueeSelectionReplacesAndUnionsWithBaseline() async throws {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent("MacExplorerMarquee-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }

    let a = tmp.appendingPathComponent("a.txt")
    let b = tmp.appendingPathComponent("b.txt")
    let c = tmp.appendingPathComponent("c.txt")
    try Data("1".utf8).write(to: a)
    try Data("2".utf8).write(to: b)
    try Data("3".utf8).write(to: c)

    let vm = ExplorerViewModel(initialDir: tmp)
    vm.tabs[0].entries = [
        FileEntry(name: "a.txt", path: a, isDir: false, size: 1, modified: nil, created: nil, extensionLower: "txt", kind: .document, isHidden: false, nativeTag: nil, isCloudOnly: false),
        FileEntry(name: "b.txt", path: b, isDir: false, size: 1, modified: nil, created: nil, extensionLower: "txt", kind: .document, isHidden: false, nativeTag: nil, isCloudOnly: false),
        FileEntry(name: "c.txt", path: c, isDir: false, size: 1, modified: nil, created: nil, extensionLower: "txt", kind: .document, isHidden: false, nativeTag: nil, isCloudOnly: false),
    ]
    vm.tabs[0].rebuildView()

    // Normal marquee replaces selection
    vm.applyMarqueeSelection([a, b], baseline: [], additive: false)
    #expect(vm.currentTab?.selectedPaths == Set([a, b]))
    #expect(vm.currentTab?.focusedIndex == 0)

    // Additive (Cmd/Shift) marquee preserves baseline and adds new hits
    vm.applyMarqueeSelection([c], baseline: Set([a, b]), additive: true)
    #expect(vm.currentTab?.selectedPaths == Set([a, b, c]))

    // Clicking empty canvas clears selection
    vm.clearSelection()
    #expect(vm.currentTab?.selectedPaths.isEmpty == true)
    #expect(vm.currentTab?.focusedIndex == nil)
}

@MainActor
@Test func chromeBarsShowHideTogglesAndShowAllBarsPersist() async throws {
    let defaults = UserDefaults.standard
    let keys = ["ui.showTabBar", "ui.showPathBar", "ui.showStatusBar"]
    let saved = keys.map { defaults.object(forKey: $0) }
    defer {
        for (k, val) in zip(keys, saved) {
            if let val { defaults.set(val, forKey: k) } else { defaults.removeObject(forKey: k) }
        }
    }

    let vm = ExplorerViewModel(initialDir: FileManager.default.temporaryDirectory)
    vm.showAllBars()
    #expect(vm.showTabBar && vm.showPathBar && vm.showStatusBar)
    #expect(!vm.hasHiddenBars)

    vm.toggleTabBar()
    vm.togglePathBar()
    vm.toggleStatusBar()
    #expect(!vm.showTabBar && !vm.showPathBar && !vm.showStatusBar)
    #expect(vm.hasHiddenBars)
    #expect(defaults.bool(forKey: "ui.showTabBar") == false)
    #expect(defaults.bool(forKey: "ui.showPathBar") == false)
    #expect(defaults.bool(forKey: "ui.showStatusBar") == false)

    vm.showAllBars()
    #expect(vm.showTabBar && vm.showPathBar && vm.showStatusBar)
    #expect(!vm.hasHiddenBars)
}
