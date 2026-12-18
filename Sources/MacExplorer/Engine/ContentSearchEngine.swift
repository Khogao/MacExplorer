import Foundation
import PDFKit

public struct ContentSearchHit: Identifiable, Hashable, Sendable {
    public var id: String { "\(url.path):\(lineNumber)" }
    public let url: URL
    public let fileName: String
    public let relativePath: String
    public let lineNumber: Int
    public let snippet: String
}

/// Fast, cancellable, secret-safe in-file content search for the active folder (up to 5 levels deep).
public actor ContentSearchEngine {
    private static let maxDepth = 5
    private static let maxFileBytes = 512 * 1024
    private static let maxRichDocBytes = 10 * 1024 * 1024
    public static let maxHits = 120
    private static let maxFilesScanned = 4_000

    private static let richDocExts: Set<String> = ["pdf", "docx", "xlsx"]

    private static let skipDirs: Set<String> = [
        ".git", ".build", "target", "node_modules", ".venv", "venv", "__pycache__",
        ".ssh", ".aws", ".gnupg", ".kube", ".azure", ".Trash", "DerivedData", "Pods", ".next", "dist"
    ]

    private static let searchableExts: Set<String> = [
        "swift", "rs", "py", "js", "jsx", "ts", "tsx", "c", "h", "cpp", "hpp", "m", "mm", "go",
        "java", "kt", "rb", "php", "sh", "bash", "zsh", "json", "toml", "yaml", "yml", "xml",
        "plist", "html", "htm", "css", "scss", "sql", "md", "markdown", "mdx", "txt", "log",
        "csv", "tsv", "ini", "cfg", "conf", "pine"
    ]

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

    public func search(query: String, in rootDir: URL, limit: Int = maxHits) async -> (hits: [ContentSearchHit], elapsedMs: Int) {
        let start = CFAbsoluteTimeGetCurrent()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            return ([], 0)
        }

        let tokens = trimmed.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return ([], 0) }

        let stdRoot = rootDir.standardizedFileURL
        let basePrefix = stdRoot.path.hasSuffix("/") ? stdRoot.path : (stdRoot.path + "/")

        // Fast parallel Rust ripgrep-style text search for single-phrase queries
        var hits: [ContentSearchHit] = []
        hits.reserveCapacity(min(limit, 64))
        var seenPaths = Set<String>()

        if tokens.count == 1 {
            let rustHits = await RustCoreBridge.fastContentSearch(at: stdRoot, query: trimmed, maxHits: UInt32(min(limit, 250)))
            for rh in rustHits {
                let u = URL(fileURLWithPath: rh.path).standardizedFileURL
                if Self.isSensitiveFileName(rh.file_name) { continue }
                let rel = u.path.hasPrefix(basePrefix) ? String(u.path.dropFirst(basePrefix.count)) : rh.file_name
                hits.append(ContentSearchHit(
                    url: u,
                    fileName: rh.file_name,
                    relativePath: rel,
                    lineNumber: rh.line_number,
                    snippet: rh.snippet
                ))
                seenPaths.insert(u.path)
            }
            if hits.count >= limit {
                let elapsed = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
                return (hits, elapsed)
            }
        }

        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .nameKey]

        guard let enumerator = fm.enumerator(
            at: stdRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            let elapsed = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
            return (hits, elapsed)
        }

        var filesScanned = 0

        while let rawURL = enumerator.nextObject() as? URL {
            if Task.isCancelled || hits.count >= limit || filesScanned >= Self.maxFilesScanned {
                break
            }

            let values = try? rawURL.resourceValues(forKeys: Set(keys))
            let name = values?.name ?? rawURL.lastPathComponent
            let isPackage = values?.isPackage ?? false
            let isDir = (values?.isDirectory ?? false) && !isPackage

            if isDir {
                if Self.skipDirs.contains(name) || enumerator.level > Self.maxDepth {
                    enumerator.skipDescendants()
                }
                continue
            }

            if Self.isSensitiveFileName(name) { continue }
            if seenPaths.contains(rawURL.standardizedFileURL.path) { continue }
            let ext = rawURL.pathExtension.lowercased()
            let isRichDoc = Self.richDocExts.contains(ext)
            guard isRichDoc || Self.searchableExts.contains(ext) else { continue }
            let size = values?.fileSize ?? 0
            let maxAllowed = isRichDoc ? Self.maxRichDocBytes : Self.maxFileBytes
            guard size > 0 && size <= maxAllowed else { continue }

            filesScanned += 1
            guard let text = extractSearchableText(from: rawURL, ext: ext) else { continue }

            // Fast whole-file pre-check before splitting lines
            let lowerText = text.lowercased()
            guard tokens.allSatisfy({ lowerText.contains($0) }) else { continue }

            let stdFile = rawURL.standardizedFileURL
            let relPath = stdFile.path.hasPrefix(basePrefix)
                ? String(stdFile.path.dropFirst(basePrefix.count))
                : name

            let lines = text.components(separatedBy: .newlines)
            var matchedInFile = 0
            for (idx, line) in lines.enumerated() {
                let lowerLine = line.lowercased()
                if tokens.allSatisfy({ lowerLine.contains($0) }) || (tokens.count > 1 && lowerLine.contains(tokens[0])) {
                    let snippet = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    let clipped = snippet.count > 140 ? String(snippet.prefix(140)) + "…" : snippet
                    hits.append(ContentSearchHit(
                        url: stdFile,
                        fileName: name,
                        relativePath: relPath,
                        lineNumber: idx + 1,
                        snippet: clipped
                    ))
                    matchedInFile += 1
                    if matchedInFile >= 2 || hits.count >= limit { break }
                }
            }
        }

        let elapsed = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
        return (hits, elapsed)
    }

    private func extractSearchableText(from url: URL, ext: String) -> String? {
        if ext == "pdf" {
            guard let doc = PDFDocument(url: url) else { return nil }
            let maxPages = min(doc.pageCount, 40)
            var out = ""
            for i in 0..<maxPages {
                if let pageText = doc.page(at: i)?.string {
                    out += pageText + "\n"
                    if out.utf8.count >= Self.maxFileBytes { break }
                }
            }
            return out.isEmpty ? nil : out
        }

        if ext == "docx" || ext == "xlsx" {
            let entryPath = (ext == "docx") ? "word/document.xml" : "xl/sharedStrings.xml"
            return extractOfficeXMLText(from: url, zipEntry: entryPath)
        }

        guard let handle = try? FileHandle(forReadingFrom: url),
              let data = try? handle.read(upToCount: Self.maxFileBytes) else { return nil }
        try? handle.close()
        if data.contains(0) { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func extractOfficeXMLText(from url: URL, zipEntry: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-p", url.path, zipEntry]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readData(ofLength: Self.maxFileBytes)
            if proc.isRunning { proc.terminate() }
            proc.waitUntilExit()
            guard !data.isEmpty, let xml = String(data: data, encoding: .utf8) else { return nil }
            // Strip XML tags cleanly into newline-separated text runs
            let withBreaks = xml
                .replacingOccurrences(of: "</w:p>", with: "\n")
                .replacingOccurrences(of: "</si>", with: "\n")
            let stripped = withBreaks.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            return stripped
        } catch {
            return nil
        }
    }
}
