import Testing
import Foundation
@testable import MacExplorer

private func tempFolder(_ tag: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mx-ebook-\(tag)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Writes an EPUB tree (path inside the book -> body) into `dir`.
private func writeEpubTree(_ dir: URL) throws {
    let parts: [String: String] = [
        "mimetype": "application/epub+zip",
        "META-INF/container.xml": #"<container><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>"#,
        "OEBPS/content.opf": """
            <package><metadata><dc:title>Truyện Kiều</dc:title><dc:creator>Nguyễn Du</dc:creator><dc:language>vi</dc:language></metadata>
            <manifest><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
            <spine><itemref idref="c1"/></spine></package>
            """,
        "OEBPS/ch1.xhtml": "<html><body><h1>Hồi 1</h1><p>Trăm năm trong cõi người ta,</p><p>Chữ tài chữ mệnh khéo là ghét nhau.</p></body></html>",
    ]
    for (path, body) in parts {
        let f = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: f, atomically: true, encoding: .utf8)
    }
}

private func zip(_ src: URL, to dest: URL) throws -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    p.arguments = ["-q", "-r", "-X", dest.path, "."]
    p.currentDirectoryURL = src
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    return p.terminationStatus
}

@Test func ebookPreviewShowsEpubFileAndAppleBooksFolder() async throws {
    let root = try tempFolder("epub")
    defer { try? FileManager.default.removeItem(at: root) }
    let tree = root.appendingPathComponent("Unpacked.epub") // Apple Books keeps EPUBs unpacked like this
    try writeEpubTree(tree)
    let file = root.appendingPathComponent("Kieu.epub")
    #expect(try zip(tree, to: file) == 0)

    for url in [file, tree] {
        guard case .ebook(_, let book, _) = await PreviewEngine().loadPreview(for: url) else {
            Issue.record("\(url.lastPathComponent) did not open as an e-book")
            continue
        }
        #expect(book.title == "Truyện Kiều")
        #expect(book.authors == ["Nguyễn Du"])
        #expect(book.message == nil)
        // The chapter heading is shown once, then each paragraph as its own block.
        #expect(book.blocks.map(\.text) == ["Hồi 1", "Trăm năm trong cõi người ta,", "Chữ tài chữ mệnh khéo là ghét nhau."])
        #expect(book.blocks.first?.isHeading == true)
    }
}

@Test func folderNamedEpubWithoutBookFallsBackAndJunkMobiExplains() async throws {
    let root = try tempFolder("fake")
    defer { try? FileManager.default.removeItem(at: root) }
    let fake = root.appendingPathComponent("Notes.epub")
    try FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
    try "hello".write(to: fake.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    if case .ebook = await PreviewEngine().loadPreview(for: fake) {
        Issue.record("a plain folder ending in .epub must keep the folder preview")
    }

    let junk = root.appendingPathComponent("broken.mobi")
    try Data("not a book".utf8).write(to: junk)
    guard case .ebook(_, let book, _) = await PreviewEngine().loadPreview(for: junk) else {
        Issue.record("a broken .mobi should show the e-book view with a reason")
        return
    }
    #expect(book.title == "broken")
    #expect(book.message != nil)
    #expect(book.blocks.isEmpty)
}
