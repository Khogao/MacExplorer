import Foundation
@preconcurrency import PDFKit

public struct ContentSearchHit: Identifiable, Hashable, Sendable {
    public var id: String { "\(url.path):\(lineNumber)" }
    public let url: URL
    public let fileName: String
    public let relativePath: String
    /// 1-based line/paragraph of the match; 0 when the file name (not its content) matched.
    public let lineNumber: Int
    public let snippet: String

    public var isNameMatch: Bool { lineNumber == 0 }
}

/// Phrase search over file names and contents of the active folder and its subfolders.
/// The Rust core walks the tree once and reads text + `.docx`/`.xlsx`/`.pptx`; this engine then reads the
/// `.pdf` (PDFKit) and legacy `.doc` (`textutil`) files the core handed back, on a background queue.
public actor ContentSearchEngine {
    public static let maxHits = 120
    private static let maxHitsPerFile = 3
    private static let maxHostExtractFiles = 400
    private static let maxExtractedChars = 2_000_000
    private static let maxPDFPages = 300
    private static let maxDocOutputBytes = 4 * 1024 * 1024
    private static let docTimeout: TimeInterval = 4
    private static let snippetChars = 160

    /// Serial: one PDF/DOC at a time keeps spinning disks (NTFS HDD) from thrashing and never touches the main thread.
    private static let extractQueue = DispatchQueue(label: "com.khogao.MacExplorer.contentExtract", qos: .userInitiated)

    public init() {}

    public static func isSensitiveFileName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower == ".env" || lower.hasPrefix(".env.") || lower.hasSuffix(".env") { return true }
        if lower.hasSuffix(".pem") || lower.hasSuffix(".key") || lower.hasSuffix(".p12") || lower.hasSuffix(".pfx") { return true }
        if lower.contains("secret") || lower.contains("credential") || lower.contains("token") || lower.contains("id_rsa") || lower.contains("id_ed25519") {
            return true
        }
        return false
    }

    /// Same canonical form as the Rust core: NFC, lowercase, whitespace runs collapsed to one space.
    public static func normalizeForMatch(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    public func search(query: String, in rootDir: URL, limit: Int = maxHits) async -> (hits: [ContentSearchHit], elapsedMs: Int) {
        let start = CFAbsoluteTimeGetCurrent()
        let needle = Self.normalizeForMatch(query)
        guard needle.count >= 2 else { return ([], 0) }

        let stdRoot = rootDir.standardizedFileURL
        let basePrefix = stdRoot.path.hasSuffix("/") ? stdRoot.path : (stdRoot.path + "/")
        func relative(_ u: URL) -> String {
            u.path.hasPrefix(basePrefix) ? String(u.path.dropFirst(basePrefix.count)) : u.lastPathComponent
        }

        let rust = await RustCoreBridge.fastContentSearch(at: stdRoot, query: query, maxHits: UInt32(min(max(limit, 1), 500)))
        var hits: [ContentSearchHit] = rust.hits.compactMap { rh in
            if Self.isSensitiveFileName(rh.file_name) { return nil }
            let u = URL(fileURLWithPath: rh.path).standardizedFileURL
            return ContentSearchHit(url: u, fileName: rh.file_name, relativePath: relative(u), lineNumber: rh.line_number, snippet: rh.snippet)
        }

        for path in rust.host_extract_paths.prefix(Self.maxHostExtractFiles) {
            if Task.isCancelled || hits.count >= limit { break }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            if Self.isSensitiveFileName(url.lastPathComponent) { continue }
            guard let text = await Self.extractText(url) else { continue }
            hits += Self.lineHits(in: text, needle: needle, url: url, relativePath: relative(url))
        }

        if Task.isCancelled { return ([], 0) }
        hits.sort { a, b in
            if a.isNameMatch != b.isNameMatch { return a.isNameMatch }
            if a.relativePath != b.relativePath { return a.relativePath < b.relativePath }
            return a.lineNumber < b.lineNumber
        }
        if hits.count > limit { hits.removeSubrange(limit...) }
        let elapsed = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
        return (hits, elapsed)
    }

    static func lineHits(in text: String, needle: String, url: URL, relativePath: String) -> [ContentSearchHit] {
        var out: [ContentSearchHit] = []
        var lineNo = 0
        text.enumerateLines { line, stop in
            lineNo += 1
            let norm = normalizeForMatch(line)
            guard let r = norm.range(of: needle) else { return }
            let display = line.precomposedStringWithCanonicalMapping
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let matchAt = norm.distance(from: norm.startIndex, to: r.lowerBound)
            let begin = min(max(0, matchAt - snippetChars / 3), display.count)
            var snippet = String(display.dropFirst(begin).prefix(snippetChars))
            if begin > 0 { snippet = "…" + snippet }
            if begin + snippetChars < display.count { snippet += "…" }
            out.append(ContentSearchHit(url: url, fileName: url.lastPathComponent, relativePath: relativePath, lineNumber: lineNo, snippet: snippet))
            if out.count >= maxHitsPerFile { stop = true }
        }
        return out
    }

    /// Reads `.pdf` / `.doc` text on `extractQueue` so neither the main thread nor the Swift cooperative pool blocks.
    static func extractText(_ url: URL) async -> String? {
        await withCheckedContinuation { continuation in
            extractQueue.async {
                let ext = url.pathExtension.lowercased()
                let text: String?
                switch ext {
                case "pdf": text = extractPDFText(url)
                case "doc": text = extractDocText(url)
                default: text = nil
                }
                continuation.resume(returning: text)
            }
        }
    }

    static func extractPDFText(_ url: URL) -> String? {
        guard let doc = PDFDocument(url: url) else { return nil }
        var out = ""
        for i in 0..<min(doc.pageCount, maxPDFPages) {
            autoreleasepool {
                if let pageText = doc.page(at: i)?.string {
                    out += pageText + "\n"
                }
            }
            if out.utf8.count >= maxExtractedChars { break }
        }
        return out.isEmpty ? nil : out
    }

    /// Legacy Word `.doc` via `textutil`, killed after `docTimeout` so a corrupt file cannot stall the search.
    static func extractDocText(_ url: URL) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        proc.arguments = ["-convert", "txt", "-encoding", "UTF-8", "-stdout", url.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { return nil }

        let box = OutputBox()
        let done = DispatchSemaphore(value: 0)
        let reader = pipe.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            // Bounded read: returns at maxDocOutputBytes or EOF (process exit / termination).
            box.set(reader.readData(ofLength: maxDocOutputBytes))
            done.signal()
        }
        if done.wait(timeout: .now() + docTimeout) == .timedOut {
            proc.terminate()
            _ = done.wait(timeout: .now() + 1)
        }
        if proc.isRunning { proc.terminate() }
        let data = box.get()
        guard !data.isEmpty else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    private final class OutputBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }
}
