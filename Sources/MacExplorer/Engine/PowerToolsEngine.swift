import Foundation
import AppKit
import ImageIO
import Vision
import CryptoKit
import UniformTypeIdentifiers

public struct CloudDriveItem: Identifiable, Hashable, Sendable {
    public var id: String { path.path }
    public let label: String
    public let sfSymbol: String
    public let path: URL
}

public struct StorageEntryItem: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let isDir: Bool
    public let bytes: UInt64
    public let itemCount: Int
}

public enum BatchRenameMode: String, CaseIterable, Sendable {
    case findReplace = "Find & Replace"
    case prefixSuffix = "Prefix / Suffix"
    case sequence = "Numbering"
    case letterCase = "Change Case"
}

public enum BatchRenameCaseStyle: String, CaseIterable, Sendable {
    case lower = "lowercase"
    case upper = "UPPERCASE"
    case title = "Title Case"
}

public struct BatchRenamePreviewRow: Identifiable, Hashable, Sendable {
    public var id: String { source.path }
    public let source: URL
    public let originalName: String
    public let proposedName: String
    public let hasConflict: Bool
    public let isChanged: Bool
}

public enum ImageExportFormat: String, CaseIterable, Sendable {
    case png = "PNG"
    case jpeg = "JPEG"
    case heic = "HEIC"

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        }
    }

    public var utType: CFString {
        switch self {
        case .png: return UTType.png.identifier as CFString
        case .jpeg: return UTType.jpeg.identifier as CFString
        case .heic: return UTType.heic.identifier as CFString
        }
    }
}

/// Native macOS Power Tools: Offline Vision OCR, Streaming SHA-256 Checksum,
/// Quick Image Convert / Strip GPS-EXIF, Cloud Drive Detection, Storage Breakdown, and Batch Rename.
public enum PowerToolsEngine {

    // MARK: - 1. Auto-detect Cloud Storage Folders (iCloud, Google Drive, OneDrive, Dropbox)

    /// Formats a macOS `~/Library/CloudStorage` provider folder name cleanly, keeping account suffixes
    /// when multiple accounts share the same provider (e.g. `GoogleDrive-work@co.com` → `Google Drive (work@co.com)`).
    public static func formatCloudStorageLabel(folderName: String, siblingNames: [String]) -> (label: String, symbol: String) {
        let providers: [(prefix: String, title: String, symbol: String)] = [
            ("GoogleDrive", "Google Drive", "externaldrive.badge.icloud"),
            ("OneDrive", "OneDrive", "cloud"),
            ("Dropbox", "Dropbox", "shippingbox"),
            ("Box", "Box", "archivebox"),
            ("pCloud", "pCloud", "cloud"),
        ]
        for provider in providers where folderName.hasPrefix(provider.prefix) {
            let matchingSiblings = siblingNames.filter { $0.hasPrefix(provider.prefix) }
            let remainder = String(folderName.dropFirst(provider.prefix.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "-_ "))
            if matchingSiblings.count > 1, !remainder.isEmpty {
                return ("\(provider.title) (\(remainder))", provider.symbol)
            }
            return (provider.title, provider.symbol)
        }
        return (folderName, "cloud")
    }

    public static func detectCloudFolders() -> [CloudDriveItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var items: [CloudDriveItem] = []
        var seen = Set<String>()

        func addIfExists(_ label: String, symbol: String, url: URL) {
            let std = url.standardizedFileURL
            guard !seen.contains(std.path) else { return }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue {
                seen.insert(std.path)
                items.append(CloudDriveItem(label: label, sfSymbol: symbol, path: std))
            }
        }

        // iCloud Drive — verify user is actually signed in to iCloud before showing leftover directory
        if fm.ubiquityIdentityToken != nil {
            let iCloudURL = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
            addIfExists("iCloud Drive", symbol: "icloud", url: iCloudURL)
        }

        // macOS FileProvider CloudStorage (Google Drive, OneDrive, Dropbox, Box, pCloud)
        let cloudRoot = home.appendingPathComponent("Library/CloudStorage")
        if let children = try? fm.contentsOfDirectory(at: cloudRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            let sorted = children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            let siblingNames = sorted.map(\.lastPathComponent)
            for child in sorted {
                let formatted = formatCloudStorageLabel(folderName: child.lastPathComponent, siblingNames: siblingNames)
                addIfExists(formatted.label, symbol: formatted.symbol, url: child)
            }
        }

        // Legacy ~/Dropbox or ~/OneDrive
        addIfExists("Dropbox", symbol: "shippingbox", url: home.appendingPathComponent("Dropbox"))
        addIfExists("OneDrive", symbol: "cloud", url: home.appendingPathComponent("OneDrive"))

        return items
    }

    // MARK: - 2. Offline Vision OCR (Vietnamese + English on Apple Silicon Neural Engine)

    public static func recognizeText(in cgImage: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["vi-VN", "en-US"]
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            let observations = request.results ?? []
            let lines = observations.compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n")
        }.value
    }

    public static func recognizeText(in nsImage: NSImage) async throws -> String {
        guard let cg = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw "Could not extract bitmap for OCR."
        }
        return try await recognizeText(in: cg)
    }

    // MARK: - 3. Streaming SHA-256 Checksum (zero RAM spike on multi-GB files)

    public static func computeSHA256(for url: URL) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hasher = SHA256()
            let chunkSize = 1024 * 1024 // 1 MB chunks
            while true {
                try Task.checkCancellation()
                let data = try handle.read(upToCount: chunkSize) ?? Data()
                if data.isEmpty { break }
                hasher.update(data: data)
            }
            let digest = hasher.finalize()
            return digest.map { String(format: "%02x", $0) }.joined()
        }.value
    }

    // MARK: - 4. Quick Image Convert (PNG / JPEG / HEIC) & Strip GPS/EXIF

    public static func convertImage(
        sourceURL: URL,
        format: ImageExportFormat,
        stripMetadata: Bool,
        quality: Double = 0.88
    ) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            guard let src = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                throw "Cannot decode image '\(sourceURL.lastPathComponent)'."
            }

            let fm = FileManager.default
            let parent = sourceURL.deletingLastPathComponent()
            let stem = sourceURL.deletingPathExtension().lastPathComponent
            let suffixTag = stripMetadata ? "_clean" : ""
            var dest = parent.appendingPathComponent("\(stem)\(suffixTag).\(format.fileExtension)")
            var n = 2
            while fm.fileExists(atPath: dest.path) {
                dest = parent.appendingPathComponent("\(stem)\(suffixTag) (\(n)).\(format.fileExtension)")
                n += 1
            }

            guard let destination = CGImageDestinationCreateWithURL(dest as CFURL, format.utType, 1, nil) else {
                throw "Failed to create \(format.rawValue) encoder."
            }

            var props: [CFString: Any] = [:]
            if format == .jpeg || format == .heic {
                props[kCGImageDestinationLossyCompressionQuality] = quality
            }
            if !stripMetadata, let origProps = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
                for (k, v) in origProps {
                    props[k] = v
                }
            }
            // Explicitly drop GPS & EXIF when stripMetadata == true
            if stripMetadata {
                props[kCGImagePropertyGPSDictionary] = kCFNull
                props[kCGImagePropertyExifDictionary] = kCFNull
            }

            CGImageDestinationAddImage(destination, cgImage, props as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                throw "Failed to write converted image."
            }
            return dest
        }.value
    }

    // MARK: - 5. Storage Breakdown (Native Rust jwalk + rayon Parallel Scanner)

    public static func scanStorage(at rootDir: URL) async -> [StorageEntryItem] {
        await RustCoreBridge.scanStorage(at: rootDir)
    }

    // MARK: - 6. Batch Rename Preview & Execution

    public static func computeBatchRenamePreview(
        targets: [URL],
        mode: BatchRenameMode,
        findText: String,
        replaceText: String,
        prefixText: String,
        suffixText: String,
        baseName: String,
        startNumber: Int,
        padDigits: Int,
        caseStyle: BatchRenameCaseStyle
    ) -> [BatchRenamePreviewRow] {
        let sorted = targets.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var proposedNames: [String] = []
        proposedNames.reserveCapacity(sorted.count)

        for (idx, url) in sorted.enumerated() {
            let orig = url.lastPathComponent
            let ext = url.pathExtension
            let stem = ext.isEmpty ? orig : url.deletingPathExtension().lastPathComponent

            var newStem = stem
            switch mode {
            case .findReplace:
                if !findText.isEmpty {
                    newStem = stem.replacingOccurrences(of: findText, with: replaceText)
                }
            case .prefixSuffix:
                newStem = "\(prefixText)\(stem)\(suffixText)"
            case .sequence:
                let num = startNumber + idx
                let formatted = String(format: "%0\(max(1, min(6, padDigits)))d", num)
                let cleanBase = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
                newStem = cleanBase.isEmpty ? "\(stem)_\(formatted)" : "\(cleanBase)_\(formatted)"
            case .letterCase:
                switch caseStyle {
                case .lower: newStem = stem.lowercased()
                case .upper: newStem = stem.uppercased()
                case .title: newStem = stem.localizedCapitalized
                }
            }

            let sanitizedStem = newStem
                .replacingOccurrences(of: "/", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName: String
            if sanitizedStem.isEmpty {
                finalName = orig
            } else {
                finalName = ext.isEmpty ? sanitizedStem : "\(sanitizedStem).\(ext)"
            }
            proposedNames.append(finalName)
        }

        // Detect duplicates in proposed names
        var counts: [String: Int] = [:]
        for name in proposedNames {
            counts[name.lowercased(), default: 0] += 1
        }

        return zip(sorted, proposedNames).map { url, proposed in
            let orig = url.lastPathComponent
            let conflict = (counts[proposed.lowercased()] ?? 0) > 1
            return BatchRenamePreviewRow(
                source: url,
                originalName: orig,
                proposedName: proposed,
                hasConflict: conflict,
                isChanged: proposed != orig
            )
        }
    }

    // MARK: - 7. Search Results Export (M3U8 Playlist & Interactive HTML Catalog)

    /// Generates a UTF-8 M3U8 playlist (compatible with VLC, IINA, QuickTime, Infuse) from file search results.
    /// Evicted `.icloud` placeholder stubs are skipped because media players cannot open them directly.
    public static func generateM3U8Playlist(items: [SearchResultItem]) -> String {
        var lines: [String] = ["#EXTM3U"]
        for item in items where !item.isDir && !isICloudPlaceholder(item.url) {
            let safeTitle = item.name
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
            lines.append("#EXTINF:-1,\(safeTitle)")
            lines.append(item.url.standardizedFileURL.path)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// An evicted iCloud file: Finder keeps a hidden `.Name.ext.icloud` stub in its place.
    public static func isICloudPlaceholder(_ url: URL) -> Bool {
        url.lastPathComponent.hasSuffix(".icloud")
    }

    public enum CopyListStyle: Sendable {
        case filenames
        case fullPaths
        case markdownLinks
    }

    /// Formats a list of file URLs, in the order given, into plain filenames, full POSIX paths, or Markdown `file://` links.
    public static func formatCopyList(urls: [URL], style: CopyListStyle) -> String {
        switch style {
        case .filenames:
            return urls.map(\.lastPathComponent).joined(separator: "\n")
        case .fullPaths:
            return urls.map { $0.standardizedFileURL.path }.joined(separator: "\n")
        case .markdownLinks:
            return urls.map { url in
                let name = url.lastPathComponent
                    .replacingOccurrences(of: "[", with: "\\[")
                    .replacingOccurrences(of: "]", with: "\\]")
                return "[\(name)](\(url.standardizedFileURL.absoluteString))"
            }.joined(separator: "\n")
        }
    }

    // MARK: - 8. Dual-Pane Folder Diff

    public enum FolderDiffStatus: String, Sendable, Equatable {
        case leftOnly
        case rightOnly
        case newerLeft
        case newerRight
        case sizeDiff
        case identical
    }

    public struct FolderDiffSummary: Sendable, Equatable {
        public let leftStatuses: [URL: FolderDiffStatus]
        public let rightStatuses: [URL: FolderDiffStatus]
        public let leftOnlyCount: Int
        public let rightOnlyCount: Int
        public let changedCount: Int
        public let identicalCount: Int
    }

    /// Compares two directory listings by NFC-normalized case-insensitive name, size, and modification time (2s tolerance).
    public static func compareFolders(left: [FileEntry], right: [FileEntry]) -> FolderDiffSummary {
        func key(_ entry: FileEntry) -> String {
            entry.name.precomposedStringWithCanonicalMapping.lowercased()
        }

        var leftMap: [String: FileEntry] = [:]
        leftMap.reserveCapacity(left.count)
        for item in left { leftMap[key(item)] = item }

        var rightMap: [String: FileEntry] = [:]
        rightMap.reserveCapacity(right.count)
        for item in right { rightMap[key(item)] = item }

        var leftStatuses: [URL: FolderDiffStatus] = [:]
        var rightStatuses: [URL: FolderDiffStatus] = [:]
        var leftOnlyCount = 0
        var rightOnlyCount = 0
        var changedCount = 0
        var identicalCount = 0

        for (k, l) in leftMap {
            guard let r = rightMap[k] else {
                leftStatuses[l.path] = .leftOnly
                leftOnlyCount += 1
                continue
            }
            if l.isDir && r.isDir {
                leftStatuses[l.path] = .identical
                rightStatuses[r.path] = .identical
                identicalCount += 1
                continue
            }
            if l.isDir != r.isDir {
                leftStatuses[l.path] = .sizeDiff
                rightStatuses[r.path] = .sizeDiff
                changedCount += 1
                continue
            }
            let dt = (l.modified?.timeIntervalSince1970 ?? 0) - (r.modified?.timeIntervalSince1970 ?? 0)
            if abs(dt) > 2.0 {
                let status: FolderDiffStatus = dt > 0 ? .newerLeft : .newerRight
                leftStatuses[l.path] = status
                rightStatuses[r.path] = status
                changedCount += 1
            } else if l.size != r.size {
                leftStatuses[l.path] = .sizeDiff
                rightStatuses[r.path] = .sizeDiff
                changedCount += 1
            } else {
                leftStatuses[l.path] = .identical
                rightStatuses[r.path] = .identical
                identicalCount += 1
            }
        }

        for (k, r) in rightMap where leftMap[k] == nil {
            rightStatuses[r.path] = .rightOnly
            rightOnlyCount += 1
        }

        return FolderDiffSummary(
            leftStatuses: leftStatuses,
            rightStatuses: rightStatuses,
            leftOnlyCount: leftOnlyCount,
            rightOnlyCount: rightOnlyCount,
            changedCount: changedCount,
            identicalCount: identicalCount
        )
    }

    /// Generates a self-contained HTML5 file catalog with clickable `file://` links, folder paths,
    /// file sizes, live search filter, and automatic Light/Dark mode.
    public static func generateHTMLFileList(
        title: String,
        query: String,
        baseDir: URL?,
        items: [SearchResultItem]
    ) -> String {
        let files = items.filter { !$0.isDir }
        let totalBytes: UInt64 = files.reduce(0) { $0 + ($1.fileSize ?? 0) }
        let rootPath = baseDir?.standardizedFileURL.path ?? ""

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&#39;")
        }

        var rows = ""
        rows.reserveCapacity(files.count * 200)
        for (idx, item) in files.enumerated() {
            let parent = item.url.deletingLastPathComponent().standardizedFileURL.path
            let folderLabel: String
            if !rootPath.isEmpty, parent.hasPrefix(rootPath) {
                let rel = String(parent.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                folderLabel = rel.isEmpty ? "." : rel
            } else {
                folderLabel = parent
            }
            let ext = item.url.pathExtension.uppercased()
            let sizeStr = item.fileSize.map { formatSize($0) } ?? "—"
            let href = esc(item.url.standardizedFileURL.absoluteString)
            rows += """
            <tr>
              <td class="num">\(idx + 1)</td>
              <td class="name"><a href="\(href)">\(esc(item.name))</a></td>
              <td class="folder">\(esc(folderLabel))</td>
              <td class="ext">\(esc(ext.isEmpty ? "FILE" : ext))</td>
              <td class="size">\(esc(sizeStr))</td>
            </tr>\n
            """
        }

        let safeTitle = esc(title.isEmpty ? "Search Results" : title)
        let safeQuery = esc(query)
        let safeRoot = esc(rootPath)
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(safeTitle)</title>
        <style>
          :root { --bg:#f8f9fb; --card:#fff; --ink:#111827; --muted:#6b7280; --border:#e5e7eb; --accent:#2563eb; }
          @media (prefers-color-scheme: dark) {
            :root { --bg:#111318; --card:#1a1d24; --ink:#f3f4f6; --muted:#9ca3af; --border:#2b303b; --accent:#60a5fa; }
          }
          body { margin:0; padding:24px; font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif; background:var(--bg); color:var(--ink); }
          .wrap { max-width:1120px; margin:0 auto; background:var(--card); border:1px solid var(--border); border-radius:12px; padding:20px 24px; }
          h1 { margin:0 0 6px; font-size:20px; }
          .meta { color:var(--muted); font-size:13px; margin-bottom:16px; display:flex; flex-wrap:wrap; gap:14px; }
          input[type="search"] { width:100%; max-width:380px; padding:8px 12px; border:1px solid var(--border); border-radius:8px; background:var(--bg); color:var(--ink); font-size:14px; margin-bottom:14px; }
          table { width:100%; border-collapse:collapse; font-size:13.5px; }
          th, td { text-align:left; padding:8px 10px; border-bottom:1px solid var(--border); }
          th { font-size:11.5px; text-transform:uppercase; letter-spacing:0.05em; color:var(--muted); }
          td.num, td.size { font-variant-numeric:tabular-nums; color:var(--muted); white-space:nowrap; }
          td.size, th.size { text-align:right; }
          td.ext { font-family:ui-monospace,SFMono-Regular,Menlo,monospace; font-size:11.5px; color:var(--muted); }
          td.folder { color:var(--muted); word-break:break-word; }
          a { color:var(--accent); text-decoration:none; font-weight:500; }
          a:hover { text-decoration:underline; }
        </style>
        </head>
        <body>
        <div class="wrap">
          <h1>\(safeTitle)</h1>
          <div class="meta">
            <span>Query: <strong>\(safeQuery)</strong></span>
            <span>Files: <strong>\(files.count)</strong></span>
            <span>Total Size: <strong>\(esc(formatSize(totalBytes)))</strong></span>
            \(safeRoot.isEmpty ? "" : "<span>Folder: <code>\(safeRoot)</code></span>")
          </div>
          <input type="search" id="q" placeholder="Filter list…" oninput="filterRows(this.value)">
          <table>
            <thead><tr><th>#</th><th>Name</th><th>Folder</th><th>Type</th><th class="size">Size</th></tr></thead>
            <tbody id="rows">
        \(rows)    </tbody>
          </table>
        </div>
        <script>
        function filterRows(v){
          const q=v.toLowerCase().trim();
          for(const tr of document.querySelectorAll('#rows tr')){
            tr.style.display=!q||tr.textContent.toLowerCase().includes(q)?'':'none';
          }
        }
        </script>
        </body>
        </html>
        """
    }
}
