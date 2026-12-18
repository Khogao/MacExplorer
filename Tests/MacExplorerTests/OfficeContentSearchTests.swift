import Testing
import Foundation
import AppKit
import CoreText
@testable import MacExplorer

private let nfdHungLong = "Hu\u{031B}ng Long" // "Hưng Long" with a combining horn, as macOS file names/text often are

private func tempFolder(_ tag: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mx-office-\(tag)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@discardableResult
private func run(_ exe: String, _ args: [String], in dir: URL? = nil) throws -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    if let dir { p.currentDirectoryURL = dir }
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    return p.terminationStatus
}

/// Builds an OOXML package with the system `zip` (parts: path inside the package -> XML body).
private func makeOOXML(_ dest: URL, parts: [String: String]) throws {
    let src = dest.deletingLastPathComponent().appendingPathComponent(".src-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: src) }
    for (path, body) in parts {
        let f = src.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: f, atomically: true, encoding: .utf8)
    }
    #expect(try run("/usr/bin/zip", ["-q", "-r", "-X", dest.path] + parts.keys.sorted(), in: src) == 0)
}

private func makePDF(_ url: URL, text: String) {
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
    ctx.beginPDFPage(nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14)]))
    ctx.textPosition = CGPoint(x: 72, y: 700)
    CTLineDraw(line, ctx)
    ctx.endPDFPage()
    ctx.closePDF()
}

@Test func aiNaturalDocumentRequestsExtractCorePhrase() {
    let ai = AIAssistant()
    #expect(ai.parseInstantViewAction("tìm tài liệu có liên quan công ty Hưng Long", entries: []) == .searchContent("Hưng Long"))
    #expect(ai.parseInstantViewAction("Tìm các hồ sơ nói về Thủ Thiêm?", entries: []) == .searchContent("Thủ Thiêm"))
    #expect(ai.parseInstantViewAction("find documents about Hưng Long", entries: []) == .searchContent("Hưng Long"))
    #expect(ai.parseInstantViewAction("search for files containing \"hợp đồng thuê\"", entries: []) == .searchContent("hợp đồng thuê"))
    // Typed in macOS-decomposed form, the phrase still comes back whole and composed.
    #expect(ai.parseInstantViewAction("tìm tài liệu liên quan \(nfdHungLong)", entries: []) == .searchContent("Hưng Long"))
    // No document/content wording: stays a recursive file-name search, as before.
    #expect(ai.parseInstantViewAction("tìm file video", entries: []) == .searchFolder("file video"))
    #expect(ai.parseInstantViewAction("find video files", entries: []) == .searchFolder("video files"))
    #expect(ai.parseInstantViewAction("tìm tài liệu", entries: []) == .searchFolder("tài liệu"))
}

@Test func contentSearchFindsPhraseInNamesAndOfficePdfDocCaseAndAccentInsensitive() async throws {
    let root = try tempFolder("e2e")
    defer { try? FileManager.default.removeItem(at: root) }
    let sub = root.appendingPathComponent("Hồ sơ/2024")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

    // .docx in a subfolder: NFD text, phrase split across Word runs.
    try makeOOXML(sub.appendingPathComponent("hop dong.docx"), parts: [
        "word/document.xml": "<w:document><w:body><w:p><w:r><w:t>Bên B: Công ty Hư</w:t></w:r><w:r><w:t>ng Long</w:t></w:r></w:p><w:p><w:r><w:t>Đại diện: \(nfdHungLong)</w:t></w:r></w:p></w:body></w:document>",
    ])
    // .xlsx: upper-case phrase in shared strings.
    try makeOOXML(root.appendingPathComponent("bang gia.xlsx"), parts: [
        "xl/sharedStrings.xml": "<sst><si><t>Khách hàng</t></si><si><t>CÔNG TY HƯNG LONG</t></si></sst>",
        "xl/worksheets/sheet1.xml": "<worksheet><sheetData><row><c t=\"s\"><v>1</v></c></row></sheetData></worksheet>",
    ])
    // .pdf (PDFKit) and legacy .doc (textutil) are read by the Swift side.
    makePDF(root.appendingPathComponent("bien ban.pdf"), text: "Biên bản làm việc với Công ty Hưng Long ngày 5/6")
    let txtForDoc = root.appendingPathComponent("cu.txt")
    try "Thư mời \(nfdHungLong) dự họp".write(to: txtForDoc, atomically: true, encoding: .utf8)
    #expect(try run("/usr/bin/textutil", ["-convert", "doc", "-output", root.appendingPathComponent("thu moi.doc").path, txtForDoc.path]) == 0)
    try FileManager.default.removeItem(at: txtForDoc)
    // Name-only match, and a phrase-only negative (both words, not adjacent).
    try "nothing relevant".write(to: root.appendingPathComponent("Báo giá \(nfdHungLong).txt"), atomically: true, encoding: .utf8)
    try "Hưng Thịnh và Long An".write(to: root.appendingPathComponent("khong lien.txt"), atomically: true, encoding: .utf8)

    let engine = ContentSearchEngine()
    let (hits, _) = await engine.search(query: "HƯNG LONG", in: root)
    let found = hits.map { "\($0.relativePath)#\($0.lineNumber)" }
    #expect(hits.first?.isNameMatch == true, "name match first: \(found)")
    #expect(hits.first?.fileName.precomposedStringWithCanonicalMapping == "Báo giá Hưng Long.txt", "\(found)")
    #expect(found.contains("Hồ sơ/2024/hop dong.docx#1"), "\(found)")
    #expect(found.contains("Hồ sơ/2024/hop dong.docx#2"), "\(found)")
    #expect(found.contains("bang gia.xlsx#2"), "\(found)")
    #expect(found.contains { $0.hasPrefix("bien ban.pdf#") }, "\(found)")
    #expect(found.contains { $0.hasPrefix("thu moi.doc#") }, "\(found)")
    #expect(!found.contains { $0.hasPrefix("khong lien.txt") }, "phrase-only: \(found)")
    let docxHit = hits.first { $0.fileName == "hop dong.docx" && $0.lineNumber == 1 }
    #expect(docxHit?.snippet == "Bên B: Công ty Hưng Long")

    let (lowerNFD, _) = await engine.search(query: nfdHungLong.lowercased(), in: root)
    #expect(lowerNFD.map(\.id).sorted() == hits.map(\.id).sorted(), "same hits for NFD lower-case query")
}

@Test func corruptDocAndPdfReturnNilQuickly() async throws {
    let root = try tempFolder("corrupt")
    defer { try? FileManager.default.removeItem(at: root) }
    let doc = root.appendingPathComponent("hong.doc")
    let pdf = root.appendingPathComponent("hong.pdf")
    try Data(repeating: 0xAB, count: 64 * 1024).write(to: doc)
    try Data("%PDF-1.4 garbage".utf8).write(to: pdf)
    let start = Date()
    #expect(await ContentSearchEngine.extractText(doc)?.contains("Hưng") != true)
    #expect(await ContentSearchEngine.extractText(pdf) == nil)
    #expect(Date().timeIntervalSince(start) < 6, "doc timeout bounds the wait")
}
