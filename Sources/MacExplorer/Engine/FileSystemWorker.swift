import Foundation
import AppKit
import NetFS

public actor FileSystemWorker {
    public init() {}

    public func listDirectory(at url: URL) async throws -> [FileEntry] {
        if RemoteVolumeGuard.isNetworkFilesystem(at: url) {
            return try await RemoteVolumeGuard.runOffPool(timeoutSeconds: 8.0, at: url) {
                try Self.performListDirectory(at: url)
            }
        }
        return try Self.performListDirectory(at: url)
    }

    private nonisolated static func performListDirectory(at url: URL) throws -> [FileEntry] {
        if let fastEntries = DarwinFastEnumerator.listDirectory(at: url) {
            return fastEntries
        }
        let fm = FileManager.default
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isPackageKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .creationDateKey,
            .isHiddenKey,
            .tagNamesKey,
            .nameKey,
        ]
        let urls = try fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: []
        )
        var results: [FileEntry] = []
        results.reserveCapacity(urls.count)

        let dirPath = url.standardizedFileURL.path
        let inICloudMobileDocs = dirPath.hasSuffix("/Library/Mobile Documents")
            || dirPath.hasSuffix("/Library/Mobile Documents/com~apple~CloudDocs")

        for itemURL in urls {
            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            let rawName = values?.name ?? itemURL.lastPathComponent
            let isPackage = values?.isPackage ?? false
            let rawIsDir = values?.isDirectory ?? false
            let isDir = rawIsDir && !isPackage
            let cloudMeta = isDir ? nil : Self.parseICloudPlaceholder(rawName: rawName, url: itemURL)
            let name = cloudMeta?.displayName ?? rawName
            let extLower = isDir ? "" : (cloudMeta?.extensionLower ?? itemURL.pathExtension.lowercased())
            let isPhotosLib = isPackage && (extLower == "photoslibrary" || extLower == "migratedphotolibrary")
            let kind: FileKind = isPhotosLib ? .image : (isPackage ? .executable : classifyFile(isDir: isDir, extLower: extLower))
            let size = isDir ? 0 : (cloudMeta?.fileSize ?? UInt64(max(0, values?.fileSize ?? 0)))
            let modified = values?.contentModificationDate
            let created = values?.creationDate
            let isCloudOnly = cloudMeta != nil
            let isSystemICloudContainer = inICloudMobileDocs && isDir && PowerToolsEngine.isICloudContainerDirectoryName(rawName)
            let isHidden = isCloudOnly ? false : ((values?.isHidden ?? false) || name.hasPrefix(".") || name.hasPrefix("$") || isSystemICloudContainer)
            let nativeTag = values?.tagNames.flatMap { FinderTag.fromNativeTagNames($0) }

            results.append(FileEntry(
                name: name,
                path: itemURL.standardizedFileURL,
                isDir: isDir,
                size: size,
                modified: modified,
                created: created,
                extensionLower: extLower,
                kind: kind,
                isHidden: isHidden,
                nativeTag: nativeTag,
                isCloudOnly: isCloudOnly
            ))
        }
        return results
    }

    public func listEntries(for paths: [URL]) -> [FileEntry] {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isPackageKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .creationDateKey,
            .isHiddenKey,
            .tagNamesKey,
            .nameKey,
        ]
        var results: [FileEntry] = []
        let fm = FileManager.default
        for itemURL in paths {
            guard fm.fileExists(atPath: itemURL.path) else { continue }
            let values = try? itemURL.resourceValues(forKeys: keys)
            let name = values?.name ?? itemURL.lastPathComponent
            let isPackage = values?.isPackage ?? false
            let isDir = (values?.isDirectory ?? false) && !isPackage
            let extLower = isDir ? "" : itemURL.pathExtension.lowercased()
            let isPhotosLib = isPackage && (extLower == "photoslibrary" || extLower == "migratedphotolibrary")
            let kind: FileKind = isPhotosLib ? .image : (isPackage ? .executable : classifyFile(isDir: isDir, extLower: extLower))
            let size = isDir ? 0 : UInt64(max(0, values?.fileSize ?? 0))
            let modified = values?.contentModificationDate
            let created = values?.creationDate
            let isHidden = (values?.isHidden ?? false) || name.hasPrefix(".") || name.hasPrefix("$")
            let nativeTag = values?.tagNames.flatMap { FinderTag.fromNativeTagNames($0) }

            results.append(FileEntry(
                name: name,
                path: itemURL.standardizedFileURL,
                isDir: isDir,
                size: size,
                modified: modified,
                created: created,
                extensionLower: extLower,
                kind: kind,
                isHidden: isHidden,
                nativeTag: nativeTag
            ))
        }
        return results
    }

    /// `linuxFsTypes`: mount path → fs type from `anylinuxfs status`, used to badge Linux volumes served over local NFS.
    public func listVolumes(linuxFsTypes: [String: String] = [:]) async -> [DriveInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeLocalizedFormatDescriptionKey,
            .volumeIsLocalKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsInternalKey,
        ]
        guard let rawURLs = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil,
            options: []
        ) else {
            return []
        }

        let skipSystemVolumeNames: Set<String> = ["Recovery", "Preboot", "Update", "VM", "xarts", "iSCPreboot", "Hardware"]
        var seenPaths = Set<String>()
        let urls = rawURLs.filter { url in
            let path = url.standardizedFileURL.path
            if path == "/" {
                return seenPaths.insert(path).inserted
            }
            guard path.hasPrefix("/Volumes/") else { return false }
            let name = url.lastPathComponent
            if skipSystemVolumeNames.contains(name) || name.hasPrefix(".") {
                return false
            }
            return seenPaths.insert(path).inserted
        }

        var drives: [DriveInfo] = []
        for url in urls {
            if RemoteVolumeGuard.isNetworkFilesystem(at: url) {
                if let drive = try? await RemoteVolumeGuard.runOffPool(timeoutSeconds: 4.0, at: url, operation: {
                    Self.inspectVolume(at: url, keys: keys, linuxFsTypes: linuxFsTypes)
                }) {
                    drives.append(drive)
                } else {
                    let stat = NTFSManager.statVolume(at: url)
                    let formatShort = Self.resolveFormatLabel(rawFormat: "", fsType: stat.fsType)
                    drives.append(DriveInfo(
                        name: url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent,
                        root: url.standardizedFileURL,
                        formatName: formatShort,
                        totalBytes: stat.totalBytes,
                        freeBytes: stat.freeBytes,
                        isNetwork: true,
                        isRemovable: false,
                        isNTFS: false,
                        isReadOnly: stat.isReadOnly,
                        deviceNode: stat.deviceNode,
                        linuxSourceDevice: nil,
                        remoteURL: stat.deviceNode
                    ))
                }
            } else {
                drives.append(Self.inspectVolume(at: url, keys: keys, linuxFsTypes: linuxFsTypes))
            }
        }
        return drives
    }

    private nonisolated static func inspectVolume(
        at url: URL,
        keys: [URLResourceKey],
        linuxFsTypes: [String: String]
    ) -> DriveInfo {
        let values = try? url.resourceValues(forKeys: Set(keys))
        let name = values?.volumeName ?? url.lastPathComponent
        let stat = NTFSManager.statVolume(at: url)
        let capacity = Self.resolveVolumeCapacity(
            totalResource: values?.volumeTotalCapacity.map { Int64($0) },
            freeImportant: values?.volumeAvailableCapacityForImportantUsage,
            freeStandard: values?.volumeAvailableCapacity.map { Int64($0) },
            statTotal: stat.totalBytes,
            statFree: stat.freeBytes
        )
        let total = capacity.totalBytes
        let free = capacity.freeBytes
        let rawFormat = values?.volumeLocalizedFormatDescription ?? "APFS"
        let formatShort = Self.resolveFormatLabel(rawFormat: rawFormat, fsType: stat.fsType)

        let mountedFrom = stat.deviceNode ?? ""
        let isLocalLinuxNFS = LinuxVolumeInfo.isLocalLinuxNFS(mountedFrom: mountedFrom, fsType: stat.fsType)
        let linuxFsType = linuxFsTypes[url.standardizedFileURL.path]
        let isLocal = (values?.volumeIsLocal ?? true) || isLocalLinuxNFS
        let isNetwork = !isLocal
        // Fixed USB/Thunderbolt disks report removable = ejectable = false; only isInternal tells them apart.
        let isRemovable = (values?.volumeIsRemovable ?? false) || (values?.volumeIsEjectable ?? false)
            || values?.volumeIsInternal == false || isLocalLinuxNFS
        let isNTFS = formatShort == "NTFS"
            || (isLocalLinuxNFS && (linuxFsType?.lowercased().hasPrefix("ntfs") ?? false))
            || (stat.fsType?.localizedCaseInsensitiveContains("ntfs") ?? false)
            || (stat.fsType?.localizedCaseInsensitiveContains("fuse") ?? false && rawFormat.localizedCaseInsensitiveContains("ntfs"))
        let isReadOnly = stat.isReadOnly

        let remoteURL: String?
        if isNetwork {
            let remountCF = NetFSCopyURLForRemountingVolume(url as CFURL)?.takeRetainedValue()
            let remountStr = (remountCF as URL?)?.absoluteString
            if let remountStr, !remountStr.isEmpty {
                remoteURL = remountStr
            } else {
                remoteURL = stat.deviceNode
            }
        } else {
            remoteURL = nil
        }

        return DriveInfo(
            name: name.isEmpty ? url.path : name,
            root: url.standardizedFileURL,
            formatName: isNTFS ? "NTFS" : (isLocalLinuxNFS ? (LinuxVolumeInfo.badge(fsType: linuxFsType) ?? "Linux") : formatShort),
            totalBytes: total,
            freeBytes: free,
            isNetwork: isNetwork,
            isRemovable: isRemovable,
            isNTFS: isNTFS,
            isReadOnly: isReadOnly,
            deviceNode: isLocalLinuxNFS ? nil : stat.deviceNode,
            linuxSourceDevice: isLocalLinuxNFS ? (LinuxVolumeInfo.anylinuxfsSourceDevice(mountedFrom: mountedFrom) ?? mountedFrom) : nil,
            remoteURL: remoteURL
        )
    }

    public nonisolated static func resolveFormatLabel(rawFormat: String, fsType: String?) -> String {
        let fsLower = (fsType ?? "").lowercased()
        if rawFormat.localizedCaseInsensitiveContains("APFS") {
            return "APFS"
        }
        if fsLower == "smbfs" || rawFormat.localizedCaseInsensitiveContains("SMB") {
            return "SMB"
        }
        if fsLower == "nfs" || rawFormat.localizedCaseInsensitiveContains("NFS") {
            return "NFS"
        }
        if fsLower == "webdav" || rawFormat.localizedCaseInsensitiveContains("WebDAV") {
            return "WebDAV"
        }
        if rawFormat.localizedCaseInsensitiveContains("ExFAT") {
            return "ExFAT"
        }
        if rawFormat.localizedCaseInsensitiveContains("NTFS") {
            return "NTFS"
        }
        if rawFormat.localizedCaseInsensitiveContains("HFS") {
            return "HFS+"
        }
        return rawFormat.isEmpty ? "Network" : String(rawFormat.prefix(8))
    }

    /// Resolves total & available bytes for a mounted volume.
    /// FSKit / non-APFS volumes (such as NTFS) frequently return `0` (non-nil) for
    /// `volumeAvailableCapacityForImportantUsageKey`; fall back to `volumeAvailableCapacityKey`
    /// and kernel-level POSIX `statfs` when needed.
    public nonisolated static func resolveVolumeCapacity(
        totalResource: Int64?,
        freeImportant: Int64?,
        freeStandard: Int64?,
        statTotal: UInt64,
        statFree: UInt64
    ) -> (totalBytes: UInt64, freeBytes: UInt64) {
        let totalFromRes = totalResource.flatMap { $0 > 0 ? UInt64($0) : nil }
        let total = totalFromRes ?? statTotal

        let free: UInt64
        if let imp = freeImportant, imp > 0 {
            free = UInt64(imp)
        } else if let std = freeStandard, std > 0 {
            free = UInt64(std)
        } else {
            free = statFree
        }

        let clampedFree = total > 0 ? min(free, total) : free
        return (total, clampedFree)
    }

    /// Detects an evicted iCloud Drive placeholder file (`.filename.ext.icloud`) and extracts
    /// its real display name, extension, and remote file size (from the placeholder plist when available).
    public nonisolated static func parseICloudPlaceholder(
        rawName: String,
        url: URL?
    ) -> (displayName: String, extensionLower: String, fileSize: UInt64)? {
        let suffix = ".icloud"
        guard rawName.hasPrefix("."),
              rawName.hasSuffix(suffix),
              rawName.count > suffix.count + 1 else {
            return nil
        }
        let stripped = String(rawName.dropFirst().dropLast(suffix.count))
        guard !stripped.isEmpty else { return nil }

        var displayName = stripped
        var remoteSize: UInt64 = 0
        if let url,
           let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
           data.count <= 16_384,
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            if let plistName = plist["NSURLNameKey"] as? String, !plistName.isEmpty {
                displayName = plistName
            }
            if let sizeNum = plist["NSURLFileSizeKey"] as? NSNumber, sizeNum.int64Value > 0 {
                remoteSize = UInt64(sizeNum.int64Value)
            }
        }
        let extLower = URL(fileURLWithPath: displayName).pathExtension.lowercased()
        return (displayName, extLower, remoteSize)
    }

    public func createFolder(named rawName: String, in directory: URL) throws -> URL {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
            throw "Invalid folder name"
        }
        let target = directory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return target.standardizedFileURL
    }

    public func rename(from source: URL, to rawNewName: String) throws -> URL {
        let newName = rawNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, !newName.contains("/"), newName != ".", newName != ".." else {
            throw "Invalid file name"
        }
        let dest = source.deletingLastPathComponent().appendingPathComponent(newName)
        if source.standardizedFileURL == dest.standardizedFileURL {
            return dest
        }
        try FileManager.default.moveItem(at: source, to: dest)
        return dest.standardizedFileURL
    }

    public func paste(mode: ClipboardMode, sources: [URL], destDir: URL) throws -> (count: Int, movedPairs: [(from: URL, to: URL)]) {
        let fm = FileManager.default
        let stdDest = destDir.standardizedFileURL
        var completed = 0
        var movedPairs: [(from: URL, to: URL)] = []
        for rawSrc in sources {
            let src = rawSrc.standardizedFileURL
            guard fm.fileExists(atPath: src.path) else { continue }
            // Never copy/move a folder into itself or one of its descendants
            if stdDest == src || stdDest.path.hasPrefix(src.path + "/") {
                continue
            }
            var target = stdDest.appendingPathComponent(src.lastPathComponent)
            if target.standardizedFileURL == src {
                if mode == .cut {
                    continue
                }
                target = uniqueDestinationURL(for: target)
            } else if fm.fileExists(atPath: target.path) {
                target = uniqueDestinationURL(for: target)
            }

            switch mode {
            case .copy:
                try fm.copyItem(at: src, to: target)
            case .cut:
                try fm.moveItem(at: src, to: target)
                movedPairs.append((from: src.standardizedFileURL, to: target.standardizedFileURL))
            }
            completed += 1
        }
        return (completed, movedPairs)
    }

    public func moveItems(_ sources: [URL], into destDir: URL) throws -> [(from: URL, to: URL)] {
        let result = try paste(mode: .cut, sources: sources, destDir: destDir)
        return result.movedPairs
    }

    public func trashItems(_ paths: [URL]) throws -> Int {
        let fm = FileManager.default
        var count = 0
        for url in paths {
            guard fm.fileExists(atPath: url.path) else { continue }
            try fm.trashItem(at: url, resultingItemURL: nil)
            count += 1
        }
        return count
    }

    public func permanentlyDelete(_ paths: [URL]) throws -> Int {
        let fm = FileManager.default
        var count = 0
        for url in paths {
            guard fm.fileExists(atPath: url.path) else { continue }
            try fm.removeItem(at: url)
            count += 1
        }
        return count
    }

    public func getProperties(for url: URL) async throws -> FileProperties {
        if RemoteVolumeGuard.isNetworkFilesystem(at: url) {
            return try await RemoteVolumeGuard.runOffPool(timeoutSeconds: 8.0, at: url) {
                try Self.performGetProperties(for: url)
            }
        }
        return try Self.performGetProperties(for: url)
    }

    private nonisolated static func performGetProperties(for url: URL) throws -> FileProperties {
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: url.path)
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey])
        let isPackage = values?.isPackage ?? false
        let isDir = (values?.isDirectory ?? false) && !isPackage
        let extLower = isDir ? "" : url.pathExtension.lowercased()
        let kind = isPackage ? FileKind.executable : classifyFile(isDir: isDir, extLower: extLower)
        let sizeBytes = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let created = attrs[.creationDate] as? Date
        let modified = attrs[.modificationDate] as? Date
        let posix = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let perms = String(format: "%03o", posix)
        let isHidden = (values?.isHidden ?? false) || url.lastPathComponent.hasPrefix(".")

        var itemCount: Int?
        if isDir {
            itemCount = (try? fm.contentsOfDirectory(atPath: url.path))?.count
        }

        return FileProperties(
            name: url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent,
            path: url.standardizedFileURL,
            kindLabel: kind.label,
            isDir: isDir,
            sizeBytes: sizeBytes,
            itemCount: itemCount,
            created: created,
            modified: modified,
            permissionsOctal: perms,
            isHidden: isHidden
        )
    }

    private func uniqueDestinationURL(for target: URL) -> URL {
        let fm = FileManager.default
        let dir = target.deletingLastPathComponent()
        let ext = target.pathExtension
        let stem = ext.isEmpty ? target.lastPathComponent : target.deletingPathExtension().lastPathComponent

        for idx in 1...999 {
            let suffix = idx == 1 ? " copy" : " copy \(idx)"
            let candidateName = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            let candidate = dir.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return dir.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6))")
    }
}

public enum MacSystemActions {
    public static func openDefault(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    public static func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    public static func openTerminal(at directory: URL) {
        let dir = directory.hasDirectoryPath ? directory : directory.deletingLastPathComponent()
        // Prefer iTerm if installed, otherwise macOS Terminal.app
        let fm = FileManager.default
        let itermPath = "/Applications/iTerm.app"
        let terminalAppURL = fm.fileExists(atPath: itermPath)
            ? URL(fileURLWithPath: itermPath)
            : URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")

        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([dir], withApplicationAt: terminalAppURL, configuration: config)
    }

    public static func openSMBAddress(_ address: String) {
        guard let url = URL(string: address) else { return }
        NSWorkspace.shared.open(url)
    }
}
