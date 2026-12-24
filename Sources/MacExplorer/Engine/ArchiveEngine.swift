import Foundation

public struct ArchiveListing: Sendable {
    public let formatLabel: String
    public let entries: [String]
    public let totalEntries: Int
}

/// Read-only virtual archive / disk-image inspector & safe extractor (`.zip`, `.tar`, `.tgz`, `.tar.gz`, `.tar.xz`, `.tar.bz2`, `.iso`)
/// using macOS built-in `/usr/bin/bsdtar` and `/usr/bin/zipinfo` with strict Zip-Slip defense (ECC Security).
public actor ArchiveEngine {
    private static let maxListedEntries = 2_000
    private static let supportedExts: Set<String> = ["zip", "tar", "tgz", "gz", "bz2", "xz", "iso"]

    public init() {}

    public nonisolated static func isSupportedArchive(url: URL) -> Bool {
        let lower = url.lastPathComponent.lowercased()
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tar.bz2") || lower.hasSuffix(".tar.xz") {
            return true
        }
        let ext = url.pathExtension.lowercased()
        return ext == "zip" || ext == "tar" || ext == "tgz" || ext == "iso"
    }

    public nonisolated static func formatLabel(for url: URL) -> String {
        let lower = url.lastPathComponent.lowercased()
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") { return "TAR.GZ Archive" }
        if lower.hasSuffix(".tar.bz2") { return "TAR.BZ2 Archive" }
        if lower.hasSuffix(".tar.xz") { return "TAR.XZ Archive" }
        switch url.pathExtension.lowercased() {
        case "zip": return "ZIP Archive"
        case "tar": return "TAR Archive"
        case "iso": return "ISO Disk Image"
        default: return "Archive"
        }
    }

    /// Strict Zip-Slip validator: rejects absolute paths, `..` traversal, and control chars.
    public nonisolated static func isSafeArchiveEntryPath(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("/") || trimmed.hasPrefix("\\") {
            return false
        }
        let normalized = trimmed.replacingOccurrences(of: "\\", with: "/")
        let comps = normalized.split(separator: "/").map(String.init)
        if comps.contains("..") { return false }
        if trimmed.rangeOfCharacter(from: .controlCharacters) != nil { return false }
        return true
    }

    /// Returns all raw entry paths inside the archive (uncapped, used for full Zip-Slip validation).
    private func listAllRawEntries(of url: URL) -> [String]? {
        let ext = url.pathExtension.lowercased()
        let exe = (ext == "zip") ? "/usr/bin/zipinfo" : "/usr/bin/bsdtar"
        let args = (ext == "zip") ? ["-1", url.path] : ["-tf", url.path]
        guard let output = runCapture(executable: exe, arguments: args) else {
            return nil
        }
        return output
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func listContents(of url: URL) -> ArchiveListing? {
        guard let allLines = listAllRawEntries(of: url) else {
            return nil
        }
        let capped = Array(allLines.prefix(Self.maxListedEntries))
        return ArchiveListing(
            formatLabel: Self.formatLabel(for: url),
            entries: capped,
            totalEntries: allLines.count
        )
    }

    /// Safely extracts the entire archive into a new sibling subfolder `<stem>/` (never overwrites parent dir; checks ALL entries for Zip-Slip first).
    public func extractAll(archiveURL: URL, into parentDir: URL) async throws -> URL {
        let lower = archiveURL.lastPathComponent.lowercased()
        let destFolder = uniqueExtractFolder(for: archiveURL, in: parentDir)

        // Fast native Rust extractor for .zip / .tar / .tar.gz / .tgz (cleanly skips __MACOSX & .DS_Store)
        if lower.hasSuffix(".zip") || lower.hasSuffix(".tar") || lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") {
            let rustRes = await RustCoreBridge.extractArchiveClean(archiveURL: archiveURL, destDir: destFolder)
            if rustRes.ok {
                return destFolder.standardizedFileURL
            }
            if let err = rustRes.error,
               err.localizedCaseInsensitiveContains("Zip-Slip")
               || err.localizedCaseInsensitiveContains("Zip-Bomb")
               || err.localizedCaseInsensitiveContains("safety ceiling")
               || err.localizedCaseInsensitiveContains("exceeds safe entry limit") {
                try? FileManager.default.removeItem(at: destFolder)
                throw err
            }
            // Fallback to bsdtar if needed for exotic zip variants
        }

        guard let allEntries = listAllRawEntries(of: archiveURL) else {
            throw "Cannot inspect archive '\(archiveURL.lastPathComponent)'."
        }
        for entry in allEntries {
            guard Self.isSafeArchiveEntryPath(entry) else {
                throw "Blocked unsafe archive entry (Zip-Slip protection): '\(entry)'"
            }
        }

        try FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)

        let (code, stderr) = try runStatus(
            executable: "/usr/bin/bsdtar",
            arguments: ["-xf", archiveURL.path, "-C", destFolder.path]
        )
        guard code == 0 else {
            throw "Extract failed: \(stderr.isEmpty ? "exit \(code)" : stderr)"
        }
        return destFolder.standardizedFileURL
    }

    /// Safely extracts a single entry from the archive into `destDir` without unpacking the whole archive.
    public func extractSingleEntry(_ entryPath: String, from archiveURL: URL, into destDir: URL) throws -> URL {
        guard Self.isSafeArchiveEntryPath(entryPath), !entryPath.hasSuffix("/") else {
            throw "Cannot extract unsafe or directory entry '\(entryPath)'."
        }

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacExplorerExtract-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let (code, stderr) = try runStatus(
            executable: "/usr/bin/bsdtar",
            arguments: ["-xf", archiveURL.path, "-C", tmp.path, "--", entryPath]
        )
        guard code == 0 else {
            throw "Extract entry failed: \(stderr.isEmpty ? "exit \(code)" : stderr)"
        }

        let extracted = tmp.appendingPathComponent(entryPath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: extracted.path) else {
            throw "Extracted file not found for '\(entryPath)'."
        }

        let fileName = extracted.lastPathComponent
        var finalDest = destDir.appendingPathComponent(fileName)
        let fm = FileManager.default
        if fm.fileExists(atPath: finalDest.path) {
            let ext = finalDest.pathExtension
            let stem = ext.isEmpty ? fileName : finalDest.deletingPathExtension().lastPathComponent
            for i in 1...999 {
                let candidate = ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)"
                let url = destDir.appendingPathComponent(candidate)
                if !fm.fileExists(atPath: url.path) {
                    finalDest = url
                    break
                }
            }
        }
        try fm.moveItem(at: extracted, to: finalDest)
        return finalDest.standardizedFileURL
    }

    private func uniqueExtractFolder(for archiveURL: URL, in parentDir: URL) -> URL {
        let lower = archiveURL.lastPathComponent.lowercased()
        var stem = archiveURL.deletingPathExtension().lastPathComponent
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tar.bz2") || lower.hasSuffix(".tar.xz") {
            stem = URL(fileURLWithPath: stem).deletingPathExtension().lastPathComponent
        }
        if stem.isEmpty { stem = "Extracted" }

        let fm = FileManager.default
        let first = parentDir.appendingPathComponent(stem, isDirectory: true)
        if !fm.fileExists(atPath: first.path) { return first }
        for i in 2...999 {
            let candidate = parentDir.appendingPathComponent("\(stem) \(i)", isDirectory: true)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return parentDir.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(5))", isDirectory: true)
    }

    private func runCapture(executable: String, arguments: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private func runStatus(executable: String, arguments: [String]) throws -> (Int32, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (proc.terminationStatus, errText)
    }
}
