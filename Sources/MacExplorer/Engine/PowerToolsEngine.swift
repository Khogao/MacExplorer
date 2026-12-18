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
}
