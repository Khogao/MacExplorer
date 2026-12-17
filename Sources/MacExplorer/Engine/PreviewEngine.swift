import Foundation
import AppKit
import ImageIO
import Quartz

public struct DirectorySampleItem: Hashable, Sendable {
    public let name: String
    public let isDir: Bool
}

public enum JSONLeafKind: Sendable {
    case string
    case number
    case bool
    case null
    case container
}

public struct JSONTreeNode: Identifiable, Sendable {
    public let id: String
    public let key: String
    public let valueSummary: String
    public let leafKind: JSONLeafKind
    public let children: [JSONTreeNode]?
}

public enum PreviewPayload: Sendable {
    case none
    case loading(URL)
    case web(url: URL, rawLines: [String], truncated: Bool, fileSize: UInt64, label: String)
    case pdf(url: URL, fileSize: UInt64)
    case media(url: URL, isVideo: Bool, fileSize: UInt64)
    case quickLookDoc(url: URL, kindLabel: String, fileSize: UInt64)
    case csv(url: URL, headers: [String], rows: [[String]], rawLines: [String], truncated: Bool, fileSize: UInt64)
    case jsonTree(url: URL, nodes: [JSONTreeNode], rawLines: [String], truncated: Bool, fileSize: UInt64)
    case image(url: URL, cgImage: CGImage, pixelWidth: Int, pixelHeight: Int, fileSize: UInt64)
    case code(url: URL, language: String, lines: [String], truncated: Bool, fileSize: UInt64)
    case markdown(url: URL, raw: String, truncated: Bool, fileSize: UInt64)
    case archive(url: URL, entries: [String], totalEntries: Int, fileSize: UInt64)
    case directory(url: URL, folderCount: Int, fileCount: Int, sampleChildren: [DirectorySampleItem])
    case hex(url: URL, hexLines: [String], fileSize: UInt64, kindLabel: String)
    case error(url: URL, message: String)

    public var supportsSourceToggle: Bool {
        switch self {
        case .web, .markdown, .csv, .jsonTree:
            return true
        default:
            return false
        }
    }
}

public actor PreviewEngine {
    private static let maxTextBytes = 512 * 1024
    private static let maxHexBytes = 4096
    private static let maxImagePixels = 1600
    private static let maxZipEntries = 2000

    public init() {}

    public func loadPreview(for url: URL) async -> PreviewPayload {
        let fm = FileManager.default
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
        let isPackage = values?.isPackage ?? false
        let isDir = (values?.isDirectory ?? false) && !isPackage
        let fileSize = UInt64(max(0, values?.fileSize ?? 0))

        if isDir {
            return loadDirectoryPreview(url: url)
        }

        let ext = url.pathExtension.lowercased()
        let kind = isPackage ? FileKind.executable : classifyFile(isDir: false, extLower: ext)

        // 1. Live Rendered Web / SVG (WKWebView) with source toggle
        if ext == "html" || ext == "htm" || ext == "svg" {
            let (rawText, truncated) = readBoundedUTF8(url: url, maxBytes: Self.maxTextBytes) ?? ("", false)
            let lines = rawText.components(separatedBy: .newlines)
            return .web(url: url, rawLines: lines, truncated: truncated, fileSize: fileSize, label: ext == "svg" ? "SVG Vector" : "Live HTML")
        }

        // 2. Full Multi-Page Interactive PDF (PDFKit)
        if ext == "pdf" {
            return .pdf(url: url, fileSize: fileSize)
        }

        // 3. Inline Video & Audio Player (AVKit)
        let avVideoExts: Set<String> = ["mp4", "mov", "m4v"]
        let avAudioExts: Set<String> = ["mp3", "m4a", "wav", "aac", "aiff", "alac", "flac"]
        if avVideoExts.contains(ext) {
            return .media(url: url, isVideo: true, fileSize: fileSize)
        }
        if avAudioExts.contains(ext) {
            return .media(url: url, isVideo: false, fileSize: fileSize)
        }

        // 4. Office / iWork / RTF Documents via embedded native QLPreviewView
        let qlDocExts: Set<String> = ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "odt"]
        if qlDocExts.contains(ext) {
            return .quickLookDoc(url: url, kindLabel: ext.uppercased() + " Document", fileSize: fileSize)
        }

        // 5. CSV / TSV Table Preview with source toggle
        if ext == "csv" || ext == "tsv" {
            if let (text, truncated) = readBoundedUTF8(url: url, maxBytes: Self.maxTextBytes) {
                let delimiter: Character = (ext == "tsv") ? "\t" : ","
                let lines = text.components(separatedBy: .newlines)
                let parsed = parseDelimitedRows(lines: lines, delimiter: delimiter, maxRows: 200)
                let headers = parsed.first ?? []
                let bodyRows = parsed.count > 1 ? Array(parsed.dropFirst()) : []
                return .csv(url: url, headers: headers, rows: bodyRows, rawLines: lines, truncated: truncated, fileSize: fileSize)
            }
        }

        // 5b. Collapsible JSON Tree Preview with source toggle
        if ext == "json" {
            if let (text, truncated) = readBoundedUTF8(url: url, maxBytes: Self.maxTextBytes),
               let data = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                var budget = 1500
                let nodes = buildJSONNodes(key: url.lastPathComponent, value: obj, path: "root", depth: 0, budget: &budget)
                let lines = text.components(separatedBy: .newlines)
                return .jsonTree(url: url, nodes: nodes, rawLines: lines, truncated: truncated, fileSize: fileSize)
            }
        }

        // 6. Image via ImageIO (instant, bounded memory)
        if kind == .image {
            if let payload = loadImageThumbnail(url: url, fileSize: fileSize) {
                return payload
            }
        }

        // 7. ZIP archive inspection (without extracting)
        if ext == "zip" {
            if let payload = loadZipPreview(url: url, fileSize: fileSize) {
                return payload
            }
        }

        // 8. Markdown
        if kind == .markdown {
            if let (text, truncated) = readBoundedUTF8(url: url, maxBytes: Self.maxTextBytes) {
                return .markdown(url: url, raw: text, truncated: truncated, fileSize: fileSize)
            }
        }

        // 9. Code / Text (or small unknown files that are valid UTF-8)
        if kind == .code || (kind == .other && fileSize <= UInt64(Self.maxTextBytes)) {
            if let (text, truncated) = readBoundedUTF8(url: url, maxBytes: Self.maxTextBytes) {
                let lines = text.components(separatedBy: .newlines)
                let lang = languageLabel(for: ext, filename: url.lastPathComponent)
                return .code(url: url, language: lang, lines: lines, truncated: truncated, fileSize: fileSize)
            }
        }

        // 10. Fallback: 4 KB Hex + ASCII dump
        guard fm.isReadableFile(atPath: url.path) else {
            return .error(url: url, message: "Cannot read file (permission denied)")
        }
        return loadHexDump(url: url, fileSize: fileSize, kindLabel: kind.label)
    }

    private func loadDirectoryPreview(url: URL) -> PreviewPayload {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: [.skipsHiddenFiles]
        ) else {
            return .error(url: url, message: "Unable to read folder contents")
        }

        var folderCount = 0
        var fileCount = 0
        var sample: [DirectorySampleItem] = []
        let sorted = children.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for child in sorted {
            let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let childIsDir = (vals?.isDirectory ?? false) && !(vals?.isPackage ?? false)
            if childIsDir {
                folderCount += 1
            } else {
                fileCount += 1
            }
            if sample.count < 40 {
                sample.append(DirectorySampleItem(name: child.lastPathComponent, isDir: childIsDir))
            }
        }
        return .directory(url: url, folderCount: folderCount, fileCount: fileCount, sampleChildren: sample)
    }

    private func loadImageThumbnail(url: URL, fileSize: UInt64) -> PreviewPayload? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let origW = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let origH = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxImagePixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            return nil
        }
        return .image(
            url: url,
            cgImage: cgImage,
            pixelWidth: origW > 0 ? origW : cgImage.width,
            pixelHeight: origH > 0 ? origH : cgImage.height,
            fileSize: fileSize
        )
    }

    private func loadZipPreview(url: URL, fileSize: UInt64) -> PreviewPayload? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        proc.arguments = ["-1", url.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0,
                  let text = String(data: data, encoding: .utf8) else {
                return nil
            }
            let allLines = text.split(separator: "\n").map(String.init)
            let capped = Array(allLines.prefix(Self.maxZipEntries))
            return .archive(url: url, entries: capped, totalEntries: allLines.count, fileSize: fileSize)
        } catch {
            return nil
        }
    }

    private func readBoundedUTF8(url: URL, maxBytes: Int) -> (String, Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes + 1) else { return nil }
        let truncated = data.count > maxBytes
        let slice = truncated ? data.prefix(maxBytes) : data
        // Reject binary files containing NUL bytes
        if slice.contains(0) { return nil }
        guard let str = String(data: slice, encoding: .utf8) else { return nil }
        return (str, truncated)
    }

    private func loadHexDump(url: URL, fileSize: UInt64, kindLabel: String) -> PreviewPayload {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let data = try? handle.read(upToCount: Self.maxHexBytes) else {
            return .error(url: url, message: "Unable to read file bytes")
        }
        try? handle.close()

        let bytes = [UInt8](data)
        var lines: [String] = []
        lines.reserveCapacity((bytes.count + 15) / 16)
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + 16, bytes.count)
            let chunk = bytes[offset..<end]
            var hexPart = ""
            var asciiPart = ""
            for (idx, byte) in chunk.enumerated() {
                if idx == 8 { hexPart += " " }
                hexPart += String(format: "%02X ", byte)
                if byte >= 32 && byte <= 126 {
                    asciiPart.append(Character(UnicodeScalar(byte)))
                } else {
                    asciiPart.append(".")
                }
            }
            let paddedHex = hexPart.padding(toLength: 49, withPad: " ", startingAt: 0)
            lines.append(String(format: "%08X  %@ |%@|", offset, paddedHex, asciiPart))
            offset += 16
        }
        if lines.isEmpty {
            lines.append("(Empty file — 0 bytes)")
        }
        return .hex(url: url, hexLines: lines, fileSize: fileSize, kindLabel: kindLabel)
    }

    private func buildJSONNodes(key: String, value: Any, path: String, depth: Int, budget: inout Int) -> [JSONTreeNode] {
        guard budget > 0 else { return [] }
        budget -= 1

        if let dict = value as? [String: Any] {
            let sortedKeys = dict.keys.sorted()
            let children: [JSONTreeNode] = depth < 8
                ? sortedKeys.flatMap { k in
                    buildJSONNodes(key: k, value: dict[k] as Any, path: "\(path).\(k)", depth: depth + 1, budget: &budget)
                }
                : []
            return [JSONTreeNode(
                id: path,
                key: key,
                valueSummary: "{ \(dict.count) keys }",
                leafKind: .container,
                children: children.isEmpty ? nil : children
            )]
        } else if let arr = value as? [Any] {
            let children: [JSONTreeNode] = depth < 8
                ? arr.prefix(200).enumerated().flatMap { idx, item in
                    buildJSONNodes(key: "[\(idx)]", value: item, path: "\(path)[\(idx)]", depth: depth + 1, budget: &budget)
                }
                : []
            return [JSONTreeNode(
                id: path,
                key: key,
                valueSummary: "[ \(arr.count) items ]",
                leafKind: .container,
                children: children.isEmpty ? nil : children
            )]
        } else if let str = value as? String {
            return [JSONTreeNode(id: path, key: key, valueSummary: "\"\(str)\"", leafKind: .string, children: nil)]
        } else if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return [JSONTreeNode(id: path, key: key, valueSummary: num.boolValue ? "true" : "false", leafKind: .bool, children: nil)]
            }
            return [JSONTreeNode(id: path, key: key, valueSummary: "\(num)", leafKind: .number, children: nil)]
        } else {
            return [JSONTreeNode(id: path, key: key, valueSummary: "null", leafKind: .null, children: nil)]
        }
    }

    private func parseDelimitedRows(lines: [String], delimiter: Character, maxRows: Int) -> [[String]] {
        var rows: [[String]] = []
        rows.reserveCapacity(min(lines.count, maxRows))
        for rawLine in lines {
            if rows.count >= maxRows { break }
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            var cols: [String] = []
            var current = ""
            var inQuotes = false
            for ch in rawLine {
                if ch == "\"" {
                    inQuotes.toggle()
                } else if ch == delimiter && !inQuotes {
                    cols.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                } else {
                    current.append(ch)
                }
            }
            cols.append(current.trimmingCharacters(in: .whitespaces))
            rows.append(cols)
        }
        return rows
    }

    private func languageLabel(for ext: String, filename: String) -> String {
        switch ext {
        case "swift": return "Swift"
        case "rs": return "Rust"
        case "py": return "Python"
        case "js", "jsx": return "JavaScript"
        case "ts", "tsx": return "TypeScript"
        case "c", "h": return "C"
        case "cpp", "hpp", "cc": return "C++"
        case "go": return "Go"
        case "json": return "JSON"
        case "toml": return "TOML"
        case "yaml", "yml": return "YAML"
        case "html", "htm": return "HTML"
        case "css", "scss": return "CSS"
        case "sh", "bash", "zsh": return "Shell"
        case "sql": return "SQL"
        case "xml", "plist": return "XML / Plist"
        case "pine": return "Pine Script"
        default: return ext.isEmpty ? filename : ext.uppercased()
        }
    }
}

/// Bridge to native macOS Quick Look panel (QLPreviewPanel) for rich media, PDF, Keynote, Office, etc.
@MainActor
public final class NativeQuickLookController: NSObject, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    public static let shared = NativeQuickLookController()
    private var currentURLs: [URL] = []

    public func toggle(for urls: [URL]) {
        guard !urls.isEmpty else { return }
        currentURLs = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    public func updateIfVisible(for urls: [URL]) {
        guard let panel = QLPreviewPanel.shared(), panel.isVisible else { return }
        currentURLs = urls
        panel.dataSource = self
        panel.reloadData()
    }

    public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        currentURLs.count
    }

    public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard index >= 0, index < currentURLs.count else { return nil }
        return currentURLs[index] as NSURL
    }
}
