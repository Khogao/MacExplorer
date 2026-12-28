import Foundation
import AppKit
import Darwin

/// High-speed Darwin `getattrlistbulk` directory enumerator & storage scanner for local APFS/HFS+ volumes.
///
/// Key properties:
/// - Single-syscall batched attribute retrieval (`getattrlistbulk`) with strict `attrreference_t` bounds checking.
/// - Zero iCloud hydration: checks `SF_DATALESS` (`0x40000000`) and never opens/reads dataless files.
/// - Hard-link deduplication during storage scans via `ATTR_FILE_LINKCOUNT > 1` + `ATTR_CMN_FILEID`.
/// - Graceful `nil` return on non-APFS/HFS+ or `ENOTSUP`/`EINVAL` so callers seamlessly fall back to `FileManager` / Rust.
public enum DarwinFastEnumerator {
    private static let sfDatalessFlag: UInt32 = 0x4000_0000
    private static let ufHiddenFlag: UInt32 = 0x0000_8000
    private static let batchBufferSize = 65_536

    public static func supportsFastEnumeration(at url: URL) -> Bool {
        if RemoteVolumeGuard.isNetworkFilesystem(at: url) {
            return false
        }
        var st = statfs()
        guard statfs(url.path, &st) == 0 else { return false }
        let fsName = withUnsafePointer(to: &st.f_fstypename) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { cStr in
                String(cString: cStr).lowercased()
            }
        }
        return fsName == "apfs" || fsName == "hfs"
    }

    /// Fast directory listing using `getattrlistbulk`.
    /// Returns `nil` when fast enumeration is unsupported or fails with `ENOTSUP`/`EINVAL`/`ELOOP` so callers can fall back.
    public static func listDirectory(at url: URL) -> [FileEntry]? {
        guard supportsFastEnumeration(at: url) else { return nil }

        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            attrgroup_t(ATTR_CMN_RETURNED_ATTRS) |
            attrgroup_t(ATTR_CMN_NAME) |
            attrgroup_t(ATTR_CMN_OBJTYPE) |
            attrgroup_t(ATTR_CMN_FLAGS) |
            attrgroup_t(ATTR_CMN_MODTIME) |
            attrgroup_t(ATTR_CMN_CRTIME) |
            attrgroup_t(ATTR_CMN_FILEID)
        attrList.fileattr = attrgroup_t(ATTR_FILE_DATALENGTH)

        let buf = UnsafeMutableRawPointer.allocate(byteCount: batchBufferSize, alignment: 8)
        defer { buf.deallocate() }

        let stdDir = url.standardizedFileURL
        let dirPath = stdDir.path
        let inICloudMobileDocs = dirPath.hasSuffix("/Library/Mobile Documents")
            || dirPath.hasSuffix("/Library/Mobile Documents/com~apple~CloudDocs")

        var results: [FileEntry] = []

        while true {
            let count = Int(getattrlistbulk(fd, &attrList, buf, batchBufferSize, 0))
            if count < 0 {
                let err = errno
                if err == ENOTSUP || err == EINVAL {
                    return nil
                }
                return nil
            }
            if count == 0 {
                break
            }

            var entryOffset = 0
            for _ in 0..<count {
                guard entryOffset + 4 <= batchBufferSize else { break }
                let entryLen = Int(buf.loadUnaligned(fromByteOffset: entryOffset, as: UInt32.self))
                guard entryLen >= 4, entryOffset + entryLen <= batchBufferSize else { break }

                let entryEnd = entryOffset + entryLen
                var cursor = entryOffset + 4

                // 1. ATTR_CMN_RETURNED_ATTRS (always first)
                guard cursor + MemoryLayout<attribute_set_t>.size <= entryEnd else {
                    entryOffset = entryEnd
                    continue
                }
                let returned = buf.loadUnaligned(fromByteOffset: cursor, as: attribute_set_t.self)
                cursor += MemoryLayout<attribute_set_t>.size

                // 2. ATTR_CMN_NAME (0x00000001)
                var rawName = ""
                if (returned.commonattr & attrgroup_t(ATTR_CMN_NAME)) != 0 {
                    guard cursor + MemoryLayout<attrreference_t>.size <= entryEnd else {
                        entryOffset = entryEnd
                        continue
                    }
                    let ref = buf.loadUnaligned(fromByteOffset: cursor, as: attrreference_t.self)
                    let strStart = cursor + Int(ref.attr_dataoffset)
                    let strLen = Int(ref.attr_length)
                    if strLen > 0, strStart >= entryOffset, strStart + strLen <= entryEnd {
                        let data = Data(bytes: buf.advanced(by: strStart), count: strLen)
                        if let nulIdx = data.firstIndex(of: 0) {
                            rawName = String(decoding: data[..<nulIdx], as: UTF8.self)
                        } else {
                            rawName = String(decoding: data, as: UTF8.self)
                        }
                    }
                    cursor += MemoryLayout<attrreference_t>.size
                }

                // 3. ATTR_CMN_OBJTYPE (0x00000008)
                var objType: UInt32 = 0
                if (returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE)) != 0 {
                    guard cursor + 4 <= entryEnd else { entryOffset = entryEnd; continue }
                    objType = buf.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
                    cursor += 4
                }

                // 4. ATTR_CMN_CRTIME (0x00000200)
                var crDate: Date? = nil
                if (returned.commonattr & attrgroup_t(ATTR_CMN_CRTIME)) != 0 {
                    guard cursor + MemoryLayout<timespec>.size <= entryEnd else { entryOffset = entryEnd; continue }
                    let ts = buf.loadUnaligned(fromByteOffset: cursor, as: timespec.self)
                    crDate = Date(timeIntervalSince1970: TimeInterval(ts.tv_sec) + TimeInterval(ts.tv_nsec) / 1_000_000_000)
                    cursor += MemoryLayout<timespec>.size
                }

                // 5. ATTR_CMN_MODTIME (0x00000400)
                var modDate: Date? = nil
                if (returned.commonattr & attrgroup_t(ATTR_CMN_MODTIME)) != 0 {
                    guard cursor + MemoryLayout<timespec>.size <= entryEnd else { entryOffset = entryEnd; continue }
                    let ts = buf.loadUnaligned(fromByteOffset: cursor, as: timespec.self)
                    modDate = Date(timeIntervalSince1970: TimeInterval(ts.tv_sec) + TimeInterval(ts.tv_nsec) / 1_000_000_000)
                    cursor += MemoryLayout<timespec>.size
                }

                // 6. ATTR_CMN_FLAGS (0x00040000)
                var flags: UInt32 = 0
                if (returned.commonattr & attrgroup_t(ATTR_CMN_FLAGS)) != 0 {
                    guard cursor + 4 <= entryEnd else { entryOffset = entryEnd; continue }
                    flags = buf.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
                    cursor += 4
                }

                // 7. ATTR_CMN_FILEID (0x02000000)
                if (returned.commonattr & attrgroup_t(ATTR_CMN_FILEID)) != 0 {
                    guard cursor + 8 <= entryEnd else { entryOffset = entryEnd; continue }
                    cursor += 8
                }

                // 8. ATTR_FILE_DATALENGTH (0x00000200)
                var dataLength: UInt64 = 0
                if (returned.fileattr & attrgroup_t(ATTR_FILE_DATALENGTH)) != 0 {
                    guard cursor + 8 <= entryEnd else { entryOffset = entryEnd; continue }
                    let rawLen = buf.loadUnaligned(fromByteOffset: cursor, as: Int64.self)
                    dataLength = UInt64(max(0, rawLen))
                    cursor += 8
                }

                entryOffset = entryEnd
                guard !rawName.isEmpty else { continue }

                let itemURL = stdDir.appendingPathComponent(rawName)
                let isDataless = (flags & sfDatalessFlag) != 0

                var rawIsDir = (objType == UInt32(VDIR.rawValue))
                if objType == UInt32(VLNK.rawValue) {
                    var linkStat = stat()
                    if stat(itemURL.path, &linkStat) == 0 {
                        rawIsDir = (linkStat.st_mode & S_IFMT) == S_IFDIR
                        if !rawIsDir && dataLength == 0 {
                            dataLength = UInt64(max(0, linkStat.st_size))
                        }
                    }
                }

                var isPackage = false
                if rawIsDir && rawName.contains(".") {
                    isPackage = NSWorkspace.shared.isFilePackage(atPath: itemURL.path)
                }
                let isDir = rawIsDir && !isPackage

                let cloudMeta = isDir ? nil : parseICloudPlaceholder(rawName: rawName, url: itemURL)
                let name = cloudMeta?.displayName ?? rawName
                let extLower = isDir ? "" : (cloudMeta?.extensionLower ?? itemURL.pathExtension.lowercased())
                let isPhotosLib = isPackage && (extLower == "photoslibrary" || extLower == "migratedphotolibrary")
                let kind: FileKind = isPhotosLib ? .image : (isPackage ? .executable : classifyFile(isDir: isDir, extLower: extLower))
                let size = isDir ? 0 : (cloudMeta?.fileSize ?? dataLength)
                let isCloudOnly = (cloudMeta != nil) || isDataless
                let isSystemICloudContainer = inICloudMobileDocs && isDir && PowerToolsEngine.isICloudContainerDirectoryName(rawName)
                let isHidden = isCloudOnly ? false : (((flags & ufHiddenFlag) != 0) || name.hasPrefix(".") || name.hasPrefix("$") || isSystemICloudContainer)
                let nativeTag = readNativeTag(at: itemURL.path)

                results.append(FileEntry(
                    name: name,
                    path: itemURL.standardizedFileURL,
                    isDir: isDir,
                    size: size,
                    modified: modDate,
                    created: crDate,
                    extensionLower: extLower,
                    kind: kind,
                    isHidden: isHidden,
                    nativeTag: nativeTag,
                    isCloudOnly: isCloudOnly
                ))
            }
        }

        return results
    }

    /// Fast recursive storage breakdown for local APFS/HFS+ directories.
    /// Deduplicates hard links (`linkCount > 1` + `fileID`) and skips `SF_DATALESS` cloud placeholders without hydrating.
    public static func scanStorage(at rootURL: URL) -> [StorageEntryItem]? {
        guard supportsFastEnumeration(at: rootURL) else { return nil }
        guard let topEntries = listDirectory(at: rootURL) else { return nil }

        var seenInodes = Set<UInt64>()
        var items: [StorageEntryItem] = []
        items.reserveCapacity(topEntries.count)

        for entry in topEntries {
            if Task.isCancelled { return nil }
            if entry.isDir {
                let (bytes, count) = recursiveDirUsage(at: entry.path, seenInodes: &seenInodes)
                items.append(StorageEntryItem(
                    url: entry.path,
                    name: entry.name,
                    isDir: true,
                    bytes: bytes,
                    itemCount: count
                ))
            } else {
                let bytes = entry.isCloudOnly ? 0 : singleFileAllocatedSize(at: entry.path, seenInodes: &seenInodes, fallbackSize: entry.size)
                items.append(StorageEntryItem(
                    url: entry.path,
                    name: entry.name,
                    isDir: false,
                    bytes: bytes,
                    itemCount: 1
                ))
            }
        }

        return items.sorted { $0.bytes > $1.bytes }
    }

    private static func singleFileAllocatedSize(at url: URL, seenInodes: inout Set<UInt64>, fallbackSize: UInt64) -> UInt64 {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return fallbackSize }
        if (st.st_flags & sfDatalessFlag) != 0 {
            return 0
        }
        if st.st_nlink > 1 {
            if !seenInodes.insert(st.st_ino).inserted {
                return 0
            }
        }
        let alloc = UInt64(max(0, Int64(st.st_blocks) * 512))
        return alloc > 0 ? alloc : UInt64(max(0, st.st_size))
    }

    private static func recursiveDirUsage(at dirURL: URL, seenInodes: inout Set<UInt64>) -> (UInt64, Int) {
        var totalBytes: UInt64 = 0
        var totalItems = 0
        var stack: [URL] = [dirURL]

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            attrgroup_t(ATTR_CMN_RETURNED_ATTRS) |
            attrgroup_t(ATTR_CMN_NAME) |
            attrgroup_t(ATTR_CMN_OBJTYPE) |
            attrgroup_t(ATTR_CMN_FLAGS) |
            attrgroup_t(ATTR_CMN_FILEID)
        attrList.fileattr =
            attrgroup_t(ATTR_FILE_LINKCOUNT) |
            attrgroup_t(ATTR_FILE_DATALENGTH) |
            attrgroup_t(ATTR_FILE_ALLOCSIZE)

        let buf = UnsafeMutableRawPointer.allocate(byteCount: batchBufferSize, alignment: 8)
        defer { buf.deallocate() }

        while let currentDir = stack.popLast() {
            if Task.isCancelled { break }
            let fd = open(currentDir.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard fd >= 0 else { continue }
            defer { close(fd) }

            while true {
                let count = Int(getattrlistbulk(fd, &attrList, buf, batchBufferSize, 0))
                if count <= 0 { break }

                var entryOffset = 0
                for _ in 0..<count {
                    guard entryOffset + 4 <= batchBufferSize else { break }
                    let entryLen = Int(buf.loadUnaligned(fromByteOffset: entryOffset, as: UInt32.self))
                    guard entryLen >= 4, entryOffset + entryLen <= batchBufferSize else { break }
                    let entryEnd = entryOffset + entryLen
                    var cursor = entryOffset + 4

                    guard cursor + MemoryLayout<attribute_set_t>.size <= entryEnd else {
                        entryOffset = entryEnd
                        continue
                    }
                    let returned = buf.loadUnaligned(fromByteOffset: cursor, as: attribute_set_t.self)
                    cursor += MemoryLayout<attribute_set_t>.size

                    var name = ""
                    if (returned.commonattr & attrgroup_t(ATTR_CMN_NAME)) != 0 {
                        guard cursor + MemoryLayout<attrreference_t>.size <= entryEnd else { entryOffset = entryEnd; continue }
                        let ref = buf.loadUnaligned(fromByteOffset: cursor, as: attrreference_t.self)
                        let strStart = cursor + Int(ref.attr_dataoffset)
                        let strLen = Int(ref.attr_length)
                        if strLen > 0, strStart >= entryOffset, strStart + strLen <= entryEnd {
                            let data = Data(bytes: buf.advanced(by: strStart), count: strLen)
                            if let nulIdx = data.firstIndex(of: 0) {
                                name = String(decoding: data[..<nulIdx], as: UTF8.self)
                            } else {
                                name = String(decoding: data, as: UTF8.self)
                            }
                        }
                        cursor += MemoryLayout<attrreference_t>.size
                    }

                    var objType: UInt32 = 0
                    if (returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE)) != 0 {
                        guard cursor + 4 <= entryEnd else { entryOffset = entryEnd; continue }
                        objType = buf.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
                        cursor += 4
                    }

                    var flags: UInt32 = 0
                    if (returned.commonattr & attrgroup_t(ATTR_CMN_FLAGS)) != 0 {
                        guard cursor + 4 <= entryEnd else { entryOffset = entryEnd; continue }
                        flags = buf.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
                        cursor += 4
                    }

                    var fileID: UInt64 = 0
                    if (returned.commonattr & attrgroup_t(ATTR_CMN_FILEID)) != 0 {
                        guard cursor + 8 <= entryEnd else { entryOffset = entryEnd; continue }
                        fileID = buf.loadUnaligned(fromByteOffset: cursor, as: UInt64.self)
                        cursor += 8
                    }

                    var linkCount: UInt32 = 1
                    if (returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT)) != 0 {
                        guard cursor + 4 <= entryEnd else { entryOffset = entryEnd; continue }
                        linkCount = buf.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
                        cursor += 4
                    }

                    var allocSize: UInt64 = 0
                    if (returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE)) != 0 {
                        guard cursor + 8 <= entryEnd else { entryOffset = entryEnd; continue }
                        allocSize = UInt64(max(0, buf.loadUnaligned(fromByteOffset: cursor, as: Int64.self)))
                        cursor += 8
                    }

                    var dataLen: UInt64 = 0
                    if (returned.fileattr & attrgroup_t(ATTR_FILE_DATALENGTH)) != 0 {
                        guard cursor + 8 <= entryEnd else { entryOffset = entryEnd; continue }
                        dataLen = UInt64(max(0, buf.loadUnaligned(fromByteOffset: cursor, as: Int64.self)))
                        cursor += 8
                    }

                    entryOffset = entryEnd
                    guard !name.isEmpty else { continue }
                    totalItems += 1

                    if objType == UInt32(VDIR.rawValue) {
                        stack.append(currentDir.appendingPathComponent(name))
                    } else if objType == UInt32(VREG.rawValue) {
                        if (flags & sfDatalessFlag) != 0 { continue }
                        if linkCount > 1, fileID != 0 {
                            if !seenInodes.insert(fileID).inserted {
                                continue
                            }
                        }
                        totalBytes += (allocSize > 0 ? allocSize : dataLen)
                    }
                }
            }
        }

        return (totalBytes, totalItems)
    }

    private static func readNativeTag(at path: String) -> FinderTag? {
        let attrName = "com.apple.metadata:_kMDItemUserTags"
        let size = getxattr(path, attrName, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 && size <= 16_384 else { return nil }
        var data = Data(count: size)
        let readBytes = data.withUnsafeMutableBytes { rawBuf -> Int in
            guard let base = rawBuf.baseAddress else { return -1 }
            return getxattr(path, attrName, base, size, 0, XATTR_NOFOLLOW)
        }
        guard readBytes > 0 else { return nil }
        if readBytes < size { data.removeSubrange(readBytes..<size) }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else {
            return nil
        }
        let cleaned = plist.map { item -> String in
            if let nl = item.firstIndex(of: "\n") {
                return String(item[..<nl])
            }
            return item
        }
        return FinderTag.fromNativeTagNames(cleaned)
    }

    private static func parseICloudPlaceholder(rawName: String, url: URL) -> (displayName: String, extensionLower: String, fileSize: UInt64?)? {
        guard rawName.hasPrefix("."), rawName.hasSuffix(".icloud"), rawName.count > 8 else {
            return nil
        }
        let start = rawName.index(after: rawName.startIndex)
        let end = rawName.index(rawName.endIndex, offsetBy: -7)
        guard start < end else { return nil }
        let displayName = String(rawName[start..<end])
        let ext = URL(fileURLWithPath: displayName).pathExtension.lowercased()
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
        let size = vals?.fileSize.map { UInt64(max(0, $0)) }
        return (displayName, ext, size)
    }
}
