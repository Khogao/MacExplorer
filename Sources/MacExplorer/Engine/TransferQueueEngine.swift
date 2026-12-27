import Foundation

public enum TransferConflictChoice: Sendable {
    case keepBoth
    case replace
    case skip
    /// Folder-into-folder only: combine contents (Windows style); each clashing file is asked separately.
    case merge
}

public struct TransferConflictDecision: Sendable {
    public let choice: TransferConflictChoice
    public let applyToAll: Bool

    public init(choice: TransferConflictChoice, applyToAll: Bool) {
        self.choice = choice
        self.applyToAll = applyToAll
    }
}

public struct TransferConflictPrompt: Identifiable, Sendable {
    public let id: UUID
    public let jobID: UUID
    public let sourceURL: URL
    public let destURL: URL
    public let isDirectory: Bool
    /// True when both source and destination are real folders (not symlinks), so Merge is offered.
    public let canMerge: Bool
    public let sourceSize: UInt64
    public let destSize: UInt64
    public let sourceModified: Date?
    public let destModified: Date?
    public let remainingCount: Int
}

public struct TransferJobState: Identifiable, Sendable {
    public let id: UUID
    public let mode: ClipboardMode
    public let destFolderName: String
    public var totalFiles: Int
    public var completedFiles: Int
    public var currentFileName: String
    public var copiedBytes: UInt64
    public var totalBytes: UInt64
    public var bytesPerSecond: Double
    public var isPaused: Bool
    public var isCancelled: Bool
    public var isFinished: Bool
    public var errorMessage: String?

    public var fraction: Double {
        if totalBytes > 0 {
            return min(1.0, max(0.0, Double(copiedBytes) / Double(totalBytes)))
        }
        if totalFiles > 0 {
            return min(1.0, max(0.0, Double(completedFiles) / Double(totalFiles)))
        }
        return isFinished ? 1.0 : 0.0
    }

    public var speedLabel: String {
        if isPaused { return "Paused" }
        guard bytesPerSecond > 1 else { return "—" }
        return "\(formatSize(UInt64(bytesPerSecond)))/s"
    }

    public var etaLabel: String {
        if isPaused || bytesPerSecond < 1 || copiedBytes >= totalBytes { return "" }
        let remBytes = Double(totalBytes - copiedBytes)
        let secs = Int((remBytes / bytesPerSecond).rounded())
        if secs < 60 { return "\(secs)s left" }
        let m = secs / 60
        let s = secs % 60
        if m < 60 { return "\(m)m \(s)s left" }
        return "\(m / 60)h \(m % 60)m left"
    }
}

/// Thread-safe pause / cancel / conflict-resolution controller for a single transfer job.
/// Tracks accumulated paused duration so MB/s and ETA remain accurate after resuming.
public final class TransferJobController: @unchecked Sendable {
    private let lock = NSLock()
    private var paused = false
    private var pauseStart: CFAbsoluteTime? = nil
    private var accumulatedPausedSeconds: Double = 0
    private var cancelled = false
    private var conflictContinuation: CheckedContinuation<TransferConflictDecision, Never>?

    public init() {}

    public var isPaused: Bool {
        lock.withLock { paused }
    }

    public var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    public var totalPausedSeconds: Double {
        lock.withLock {
            var total = accumulatedPausedSeconds
            if let ps = pauseStart {
                total += max(0, CFAbsoluteTimeGetCurrent() - ps)
            }
            return total
        }
    }

    public func togglePause() -> Bool {
        lock.withLock {
            paused.toggle()
            let now = CFAbsoluteTimeGetCurrent()
            if paused {
                pauseStart = now
            } else if let ps = pauseStart {
                accumulatedPausedSeconds += max(0, now - ps)
                pauseStart = nil
            }
            return paused
        }
    }

    public func cancel() {
        let cont: CheckedContinuation<TransferConflictDecision, Never>? = lock.withLock {
            cancelled = true
            if let ps = pauseStart {
                accumulatedPausedSeconds += max(0, CFAbsoluteTimeGetCurrent() - ps)
                pauseStart = nil
            }
            paused = false
            let c = conflictContinuation
            conflictContinuation = nil
            return c
        }
        cont?.resume(returning: TransferConflictDecision(choice: .skip, applyToAll: true))
    }

    public func waitIfPaused() async -> Bool {
        while true {
            let (isC, isP) = lock.withLock { (cancelled, paused) }
            if isC { return false }
            if !isP { return true }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
    }

    public func waitForConflictDecision(
        present: @escaping @Sendable () -> Void
    ) async -> TransferConflictDecision {
        let waitStart = CFAbsoluteTimeGetCurrent()
        let decision = await withCheckedContinuation { cont in
            let alreadyCancelled = lock.withLock { () -> Bool in
                if cancelled { return true }
                conflictContinuation = cont
                return false
            }
            if alreadyCancelled {
                cont.resume(returning: TransferConflictDecision(choice: .skip, applyToAll: true))
            } else {
                present()
            }
        }
        // Exclude time spent waiting for user conflict choice from MB/s speed calculation
        let waited = max(0, CFAbsoluteTimeGetCurrent() - waitStart)
        lock.withLock { accumulatedPausedSeconds += waited }
        return decision
    }

    public func resolveConflict(_ decision: TransferConflictDecision) {
        let cont: CheckedContinuation<TransferConflictDecision, Never>? = lock.withLock {
            let c = conflictContinuation
            conflictContinuation = nil
            return c
        }
        cont?.resume(returning: decision)
    }
}

public struct TransferJobSummary: Sendable {
    public let completedCount: Int
    public let skippedCount: Int
    public let movedPairs: [(from: URL, to: URL)]
    public let wasCancelled: Bool
    public let errorMessage: String?
}

/// ECC-hardened streaming file transfer engine:
/// - Atomic Replace via sibling staging file (never deletes original destination before copy succeeds)
/// - Verified cross-volume Move (fsync + byte/file-count verification before removing source; isolated error handling)
/// - Real-time MB/s & ETA excluding paused/conflict wait time
public enum TransferQueueEngine {

    private static let chunkSize = 2 * 1024 * 1024 // 2 MB streaming chunks

    public static func execute(
        jobID: UUID,
        mode: ClipboardMode,
        sources: [URL],
        destDir: URL,
        controller: TransferJobController,
        allowAPFSClone: Bool = true,
        onProgress: @escaping @Sendable (TransferJobState) -> Void,
        onConflict: @escaping @Sendable (TransferConflictPrompt) -> Void
    ) async -> TransferJobSummary {
        let fm = FileManager.default
        let stdDest = destDir.standardizedFileURL

        let (totalFiles, totalBytes) = await Task.detached(priority: .userInitiated) {
            Self.measureSources(sources)
        }.value

        var state = TransferJobState(
            id: jobID,
            mode: mode,
            destFolderName: stdDest.lastPathComponent.isEmpty ? stdDest.path : stdDest.lastPathComponent,
            totalFiles: max(totalFiles, sources.count),
            completedFiles: 0,
            currentFileName: sources.first?.lastPathComponent ?? "",
            copiedBytes: 0,
            totalBytes: totalBytes,
            bytesPerSecond: 0,
            isPaused: false,
            isCancelled: false,
            isFinished: false,
            errorMessage: nil
        )
        onProgress(state)

        var completedTop = 0
        var skippedTop = 0
        var movedPairs: [(from: URL, to: URL)] = []
        var applyAllChoice: TransferConflictChoice? = nil
        var mergeAllFolders = false
        var mergedSourceDirs: [URL] = []
        var lastError: String? = nil

        let startTime = CFAbsoluteTimeGetCurrent()
        var lastReportTime = startTime
        var copiedBytesTotal: UInt64 = 0
        var completedFileCount = 0

        func emitProgress(force: Bool = false, currentName: String? = nil) {
            let now = CFAbsoluteTimeGetCurrent()
            if !force && (now - lastReportTime) < 0.09 { return }
            lastReportTime = now
            let activeElapsed = max(0.05, (now - startTime) - controller.totalPausedSeconds)
            if let currentName { state.currentFileName = currentName }
            state.copiedBytes = copiedBytesTotal
            state.completedFiles = completedFileCount
            state.bytesPerSecond = Double(copiedBytesTotal) / activeElapsed
            state.isPaused = controller.isPaused
            state.isCancelled = controller.isCancelled
            onProgress(state)
        }

        // Work queue of (item, destination folder). Merge pushes a folder's children to the front.
        var queue: [(src: URL, destDir: URL)] = sources.map { (src: $0, destDir: stdDest) }
        var queueIndex = 0

        while queueIndex < queue.count {
            let (rawSrc, itemDestDir) = queue[queueIndex]
            queueIndex += 1
            guard await controller.waitIfPaused() else { break }
            let src = rawSrc.standardizedFileURL
            guard fm.fileExists(atPath: src.path) else { continue }

            // Guard against copying/moving a folder into itself or a descendant
            if itemDestDir.path == src.path || itemDestDir.path.hasPrefix(src.path + "/") {
                lastError = "Cannot move/copy '\(src.lastPathComponent)' into itself."
                skippedTop += 1
                continue
            }

            var target = itemDestDir.appendingPathComponent(src.lastPathComponent)
            let sameParentAndName = (target.standardizedFileURL == src)
            var replacingExisting = false

            if fm.fileExists(atPath: target.path) {
                if mode == .cut && sameParentAndName {
                    skippedTop += 1
                    continue
                }
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
                let srcVals = try? src.resourceValues(forKeys: keys)
                let dstVals = try? target.resourceValues(forKeys: keys)
                let bothFolders = srcVals?.isDirectory == true && dstVals?.isDirectory == true
                    && srcVals?.isSymbolicLink != true && dstVals?.isSymbolicLink != true
                let choice: TransferConflictChoice
                if mode == .copy && sameParentAndName {
                    choice = .keepBoth
                } else if bothFolders && mergeAllFolders {
                    choice = .merge
                } else if let remembered = applyAllChoice {
                    choice = remembered
                } else {
                    let isDir = (srcVals?.isDirectory == true) || (dstVals?.isDirectory == true)
                    let prompt = TransferConflictPrompt(
                        id: UUID(),
                        jobID: jobID,
                        sourceURL: src,
                        destURL: target,
                        isDirectory: isDir,
                        canMerge: bothFolders,
                        sourceSize: UInt64(max(0, srcVals?.fileSize ?? 0)),
                        destSize: UInt64(max(0, dstVals?.fileSize ?? 0)),
                        sourceModified: srcVals?.contentModificationDate,
                        destModified: dstVals?.contentModificationDate,
                        remainingCount: max(0, queue.count - queueIndex)
                    )
                    let decision = await controller.waitForConflictDecision {
                        onConflict(prompt)
                    }
                    if controller.isCancelled { break }
                    choice = decision.choice
                    if decision.applyToAll {
                        // "Merge all" applies to folders only; clashing files inside are still asked.
                        if choice == .merge { mergeAllFolders = true } else { applyAllChoice = choice }
                    }
                }

                switch choice {
                case .skip:
                    skippedTop += 1
                    continue
                case .keepBoth:
                    target = Self.uniqueDestination(for: target, fm: fm)
                case .replace:
                    // ECC: Never remove `target` up front; stage copy and atomically swap after 100% success.
                    replacingExisting = true
                case .merge:
                    guard bothFolders,
                          let children = try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) else {
                        lastError = "Cannot merge '\(src.lastPathComponent)'."
                        skippedTop += 1
                        continue
                    }
                    queue.insert(contentsOf: children.map { (src: $0, destDir: target) }, at: queueIndex)
                    if mode == .cut { mergedSourceDirs.append(src) }
                    completedTop += 1
                    continue
                }
            }

            // Skip special non-regular files (FIFOs, sockets, device nodes) so open() never blocks forever
            if Self.isSpecialNonRegularFile(src) {
                skippedTop += 1
                lastError = "Skipped special file '\(src.lastPathComponent)'."
                emitProgress(force: true, currentName: src.lastPathComponent)
                continue
            }

            // Fast atomic move when on the exact same volume
            if mode == .cut && Self.isSameVolume(src, itemDestDir) {
                do {
                    if replacingExisting {
                        _ = try fm.replaceItemAt(target, withItemAt: src)
                    } else {
                        try fm.moveItem(at: src, to: target)
                    }
                    let (files, bytes) = Self.measureSources([target])
                    copiedBytesTotal &+= bytes
                    completedFileCount += max(1, files)
                    completedTop += 1
                    movedPairs.append((from: src, to: target))
                    emitProgress(force: true, currentName: src.lastPathComponent)
                    continue
                } catch {
                    // Fall through to streaming copy + verified delete if atomic move fails
                }
            }

            // Determine write destination: hidden sibling staging path when replacing an existing item
            let writeDest: URL = replacingExisting
                ? itemDestDir.appendingPathComponent(".macexplorer-tmp-\(UUID().uuidString)-\(target.lastPathComponent)")
                : target

            // Instant Copy-on-Write APFS clone when copying on the exact same APFS volume
            if allowAPFSClone && mode == .copy && Self.isSameVolume(src, itemDestDir) {
                // CLONE_NOFOLLOW: a symlink is cloned as a link, like the streaming path, never its target tree.
                if clonefile(src.path, writeDest.path, UInt32(CLONE_NOFOLLOW)) == 0 {
                    do {
                        if replacingExisting {
                            _ = try fm.replaceItemAt(target, withItemAt: writeDest)
                        }
                        let (files, bytes) = Self.measureSources([target])
                        copiedBytesTotal &+= bytes
                        completedFileCount += max(1, files)
                        completedTop += 1
                        emitProgress(force: true, currentName: src.lastPathComponent)
                        continue
                    } catch {
                        try? fm.removeItem(at: writeDest)
                        // Fall through to streaming copy if atomic replace failed
                    }
                } else if errno != EEXIST {
                    // Clear any partial clone before streaming. On EEXIST `writeDest` belongs to someone
                    // else (created after the conflict check), so it must never be removed.
                    try? fm.removeItem(at: writeDest)
                }
            }

            let isHeavyCrossVolume = !(allowAPFSClone && mode == .copy && Self.isSameVolume(src, itemDestDir))
            let acquiredVolumeKey: String? = isHeavyCrossVolume
                ? await DriveOperationQueue.shared.acquire(for: itemDestDir)
                : nil

            do {
                let ok = try await Self.streamCopyTree(
                    from: src,
                    to: writeDest,
                    controller: controller,
                    onBytes: { delta, fileName in
                        copiedBytesTotal &+= delta
                        emitProgress(currentName: fileName)
                    },
                    onFileDone: { fileName in
                        completedFileCount += 1
                        emitProgress(currentName: fileName)
                    }
                )
                if let acquiredVolumeKey {
                    await DriveOperationQueue.shared.release(acquiredVolumeKey)
                }
                if !ok || controller.isCancelled {
                    try? fm.removeItem(at: writeDest)
                    break
                }

                // ECC verification before swapping or removing source
                let (srcFiles, srcBytes) = Self.measureSources([src])
                let (dstFiles, dstBytes) = Self.measureSources([writeDest])
                guard dstFiles == srcFiles && dstBytes == srcBytes else {
                    try? fm.removeItem(at: writeDest)
                    throw "Verification mismatch for '\(src.lastPathComponent)' (expected \(srcBytes) B, wrote \(dstBytes) B)."
                }

                // Extra byte-for-byte verification before deleting source on cross-volume Move (NTFS / NAS safety)
                if mode == .cut {
                    guard Self.verifyTreeByteEqual(src: src, dst: writeDest) else {
                        try? fm.removeItem(at: writeDest)
                        throw "Byte verification failed for '\(src.lastPathComponent)' — original file kept safely."
                    }
                }

                if replacingExisting {
                    _ = try fm.replaceItemAt(target, withItemAt: writeDest)
                }

                // For cross-volume Move: isolate source removal so a source-permission error NEVER deletes the valid copy
                if mode == .cut {
                    do {
                        try fm.removeItem(at: src)
                        movedPairs.append((from: src, to: target))
                    } catch {
                        lastError = "Copied '\(src.lastPathComponent)' safely, but could not remove original: \(error.localizedDescription)"
                    }
                }
                completedTop += 1
                emitProgress(force: true, currentName: src.lastPathComponent)
            } catch {
                if let acquiredVolumeKey {
                    await DriveOperationQueue.shared.release(acquiredVolumeKey)
                }
                lastError = error.localizedDescription
                try? fm.removeItem(at: writeDest)
            }
        }

        // Move + Merge: drop source folders the merge left empty (deepest first); never touch non-empty ones.
        for dir in mergedSourceDirs.reversed() {
            if let rest = try? fm.contentsOfDirectory(atPath: dir.path), rest.isEmpty {
                try? fm.removeItem(at: dir)
            }
        }

        state.copiedBytes = copiedBytesTotal
        state.completedFiles = completedFileCount
        state.isPaused = false
        state.isCancelled = controller.isCancelled
        state.isFinished = true
        state.errorMessage = lastError
        onProgress(state)

        return TransferJobSummary(
            completedCount: completedTop,
            skippedCount: skippedTop,
            movedPairs: movedPairs,
            wasCancelled: controller.isCancelled,
            errorMessage: lastError
        )
    }

    private static func streamCopyTree(
        from src: URL,
        to dst: URL,
        controller: TransferJobController,
        onBytes: (UInt64, String) -> Void,
        onFileDone: (String) -> Void
    ) async throws -> Bool {
        let fm = FileManager.default
        if Self.isSpecialNonRegularFile(src) {
            return true
        }
        let vals = try? src.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        if vals?.isSymbolicLink == true {
            let linkDest = try fm.destinationOfSymbolicLink(atPath: src.path)
            try fm.createSymbolicLink(atPath: dst.path, withDestinationPath: linkDest)
            onFileDone(src.lastPathComponent)
            return true
        }

        if vals?.isDirectory == true {
            try fm.createDirectory(at: dst, withIntermediateDirectories: true)
            let children = try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil)
            for child in children {
                guard await controller.waitIfPaused() else { return false }
                let childDst = dst.appendingPathComponent(child.lastPathComponent)
                let ok = try await streamCopyTree(
                    from: child,
                    to: childDst,
                    controller: controller,
                    onBytes: onBytes,
                    onFileDone: onFileDone
                )
                if !ok { return false }
            }
            _ = copyfile(src.path, dst.path, nil, copyfile_flags_t(COPYFILE_METADATA))
            return true
        }

        return try await streamCopyFile(
            from: src,
            to: dst,
            controller: controller,
            onBytes: onBytes,
            onFileDone: onFileDone
        )
    }

    private static func streamCopyFile(
        from src: URL,
        to dst: URL,
        controller: TransferJobController,
        onBytes: (UInt64, String) -> Void,
        onFileDone: (String) -> Void
    ) async throws -> Bool {
        let fm = FileManager.default
        let name = src.lastPathComponent

        let srcHandle = try FileHandle(forReadingFrom: src)
        defer { try? srcHandle.close() }

        guard fm.createFile(atPath: dst.path, contents: nil) else {
            throw "Cannot create destination file '\(dst.lastPathComponent)'."
        }
        let dstHandle = try FileHandle(forWritingTo: dst)
        defer { try? dstHandle.close() }

        while true {
            guard await controller.waitIfPaused() else {
                try? dstHandle.close()
                try? fm.removeItem(at: dst)
                return false
            }
            // Drain the autoreleased NSData of each chunk; without this, RSS grows by the full file size.
            let chunkCount: Int = try autoreleasepool {
                let chunk = try srcHandle.read(upToCount: chunkSize) ?? Data()
                if !chunk.isEmpty { try dstHandle.write(contentsOf: chunk) }
                return chunk.count
            }
            if chunkCount == 0 { break }
            onBytes(UInt64(chunkCount), name)
        }

        // Flush buffers to disk before verifying
        try dstHandle.synchronize()

        // Preserve xattrs (Finder tags, quarantine) and ACLs; a cross-volume Move deletes the source afterwards.
        _ = copyfile(src.path, dst.path, nil, copyfile_flags_t(COPYFILE_METADATA))

        if let attrs = try? fm.attributesOfItem(atPath: src.path) {
            var keep: [FileAttributeKey: Any] = [:]
            if let mod = attrs[.modificationDate] { keep[.modificationDate] = mod }
            if let perms = attrs[.posixPermissions] { keep[.posixPermissions] = perms }
            if !keep.isEmpty {
                try? fm.setAttributes(keep, ofItemAtPath: dst.path)
            }
        }

        onFileDone(name)
        return true
    }

    private static func isSameVolume(_ a: URL, _ b: URL) -> Bool {
        let va = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        let vb = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        guard let va, let vb else { return false }
        return va.isEqual(vb)
    }

    /// Physical-drive-aware gate: serializes heavy streaming transfers targeting the same
    /// physical volume so external HDD/USB/NAS drives never thrash, while light operations
    /// (Rename, Trash, same-volume atomic Move) and transfers on other drives run concurrently.
    private actor DriveOperationQueue {
        static let shared = DriveOperationQueue()
        private var busyVolumes: Set<String> = []

        func acquire(for destDir: URL) async -> String {
            let key = Self.volumeKey(for: destDir)
            while busyVolumes.contains(key) {
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
            busyVolumes.insert(key)
            return key
        }

        func release(_ key: String) {
            busyVolumes.remove(key)
        }

        private static func volumeKey(for url: URL) -> String {
            if let vol = try? url.resourceValues(forKeys: [.volumeURLForRemountingKey, .volumeNameKey]) {
                if let remount = vol.volumeURLForRemounting { return remount.absoluteString }
                if let name = vol.volumeName { return "vol:\(name)" }
            }
            let std = url.standardizedFileURL.path
            if std.hasPrefix("/Volumes/") {
                let comps = std.split(separator: "/")
                if comps.count >= 2 { return "/Volumes/\(comps[1])" }
            }
            return "root"
        }
    }

    /// Streaming byte-for-byte verification (with 1 MB `autoreleasepool` chunks) used before
    /// deleting sources on cross-volume Moves (e.g. to NTFS FSKit or SMB/NAS).
    public static func verifyTreeByteEqual(src: URL, dst: URL) -> Bool {
        let fm = FileManager.default
        if isSpecialNonRegularFile(src) { return true }
        let srcVals = try? src.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        let dstVals = try? dst.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        if srcVals?.isSymbolicLink == true {
            return dstVals?.isSymbolicLink == true
        }
        if srcVals?.isDirectory == true {
            guard dstVals?.isDirectory == true,
                  let children = try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) else {
                return false
            }
            for child in children {
                if !verifyTreeByteEqual(src: child, dst: dst.appendingPathComponent(child.lastPathComponent)) {
                    return false
                }
            }
            return true
        }
        guard srcVals?.fileSize == dstVals?.fileSize else { return false }
        guard let h1 = try? FileHandle(forReadingFrom: src),
              let h2 = try? FileHandle(forReadingFrom: dst) else {
            return false
        }
        defer {
            try? h1.close()
            try? h2.close()
        }
        let verifyChunk = 1024 * 1024
        while true {
            let match: Int? = autoreleasepool {
                let d1 = (try? h1.read(upToCount: verifyChunk)) ?? Data()
                let d2 = (try? h2.read(upToCount: verifyChunk)) ?? Data()
                if d1 != d2 { return nil }
                return d1.count
            }
            guard let n = match else { return false }
            if n == 0 { return true }
        }
    }

    private static func uniqueDestination(for url: URL, fm: FileManager) -> URL {
        let parent = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        var candidate = parent.appendingPathComponent(ext.isEmpty ? "\(stem) copy" : "\(stem) copy.\(ext)")
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(stem) copy \(n)" : "\(stem) copy \(n).\(ext)"
            candidate = parent.appendingPathComponent(name)
            n += 1
        }
        return candidate
    }

    private static func isSpecialNonRegularFile(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        let fileType = st.st_mode & S_IFMT
        return fileType != S_IFREG && fileType != S_IFDIR && fileType != S_IFLNK
    }

    private static func measureSources(_ urls: [URL]) -> (files: Int, bytes: UInt64) {
        let fm = FileManager.default
        var files = 0
        var bytes: UInt64 = 0
        for url in urls {
            if Self.isSpecialNonRegularFile(url) { continue }
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                files += 1
                continue
            }
            if vals?.isDirectory == true {
                if let list = try? fm.subpathsOfDirectory(atPath: url.path) {
                    for rel in list {
                        let child = url.appendingPathComponent(rel)
                        let cVals = try? child.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                        if cVals?.isRegularFile == true {
                            files += 1
                            bytes &+= UInt64(max(0, cVals?.fileSize ?? 0))
                        }
                    }
                }
            } else {
                files += 1
                bytes &+= UInt64(max(0, vals?.fileSize ?? 0))
            }
        }
        return (files, bytes)
    }
}
