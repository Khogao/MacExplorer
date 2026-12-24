import Foundation
import DiskArbitration
import Darwin

public enum NTFSBackend: String, Sendable {
    case anylinuxfs = "anylinuxfs (Linux ntfs3)"
    case fuseT = "FUSE-T + ntfs-3g"
    case macFUSE = "macFUSE + ntfs-3g"
    case none = "Not Installed"
}

public struct NTFSDriverStatus: Sendable {
    public let anylinuxfsPath: String?
    public let ntfs3gPath: String?
    public let hasFuseT: Bool
    public let hasMacFUSE: Bool
    public let hasHomebrew: Bool

    public init(
        anylinuxfsPath: String?,
        ntfs3gPath: String?,
        hasFuseT: Bool,
        hasMacFUSE: Bool,
        hasHomebrew: Bool
    ) {
        self.anylinuxfsPath = anylinuxfsPath
        self.ntfs3gPath = ntfs3gPath
        self.hasFuseT = hasFuseT
        self.hasMacFUSE = hasMacFUSE
        self.hasHomebrew = hasHomebrew
    }

    public var preferredBackend: NTFSBackend {
        if anylinuxfsPath != nil { return .anylinuxfs }
        if ntfs3gPath != nil && hasFuseT { return .fuseT }
        if ntfs3gPath != nil && hasMacFUSE { return .macFUSE }
        return .none
    }

    public var canRemountRW: Bool {
        preferredBackend != .none
    }

    public var summary: String {
        switch preferredBackend {
        case .anylinuxfs:
            return "Ready — anylinuxfs (Fast Linux ntfs3, kextless)"
        case .fuseT:
            return "Ready — FUSE-T + ntfs-3g (kextless)"
        case .macFUSE:
            return "Ready — macFUSE + ntfs-3g"
        case .none:
            return "Not installed (Recommended: anylinuxfs)"
        }
    }

    /// Recommended fastest free install command (anylinuxfs — Linux kernel ntfs3, zero kext, zero SIP change).
    public var installCommand: String {
        if hasHomebrew {
            return "brew tap nohajc/anylinuxfs && brew install anylinuxfs"
        }
        return #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" && eval "$(/opt/homebrew/bin/brew shellenv)" && brew tap nohajc/anylinuxfs && brew install anylinuxfs"#
    }

    /// Lightweight fallback install command (FUSE-T + ntfs-3g).
    public var fallbackInstallCommand: String {
        "brew install --cask fuse-t && brew tap gromgit/homebrew-fuse && brew install ntfs-3g-mac"
    }
}

public struct ExternalLinuxPartition: Identifiable, Hashable, Sendable {
    public var id: String { deviceNode }
    public let deviceNode: String
    public let sizeLabel: String
    public let name: String
    public var sizeBytes: UInt64 = 0
}

/// Linux volumes seen through `anylinuxfs`, which serves a partition from a microVM over NFS
/// (`disk5s3.local:/mnt/fedora`) so macOS reports it as a non-local network share.
public enum LinuxVolumeInfo {
    /// Partitions smaller than this are hidden from the sidebar: Linux `/boot` (Fedora ~1–2 GB) and similar system parts.
    public static let minListedPartitionBytes: UInt64 = 4 * 1_000_000_000

    /// `/dev/diskNsM` behind an anylinuxfs NFS mount (`diskNsM.local:/…`), else `nil`.
    public static func anylinuxfsSourceDevice(mountedFrom: String) -> String? {
        guard let match = mountedFrom.range(of: #"^disk[0-9]+s[0-9]+(?=\.local:/)"#, options: .regularExpression) else {
            return nil
        }
        return "/dev/" + mountedFrom[match]
    }

    /// NFS served from this Mac itself (anylinuxfs microVM or a loopback export), not from another computer.
    public static func isLocalLinuxNFS(mountedFrom: String, fsType: String?) -> Bool {
        guard fsType?.lowercased() == "nfs" else { return false }
        if anylinuxfsSourceDevice(mountedFrom: mountedFrom) != nil { return true }
        let host = mountedFrom.split(separator: ":", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    /// `anylinuxfs status` lines (`/dev/disk5s3 on /Volumes/fedora (btrfs, mounted by phile) VM[…]`) → mount path : fs type.
    public static func parseAnylinuxfsStatus(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            // The fs-type group is the last " (" before ") VM[" (or the line end), so names like "Data (2)" stay whole.
            let body = line.range(of: ") VM[").map { line[..<$0.upperBound] } ?? line[...]
            guard let on = body.range(of: " on "),
                  let open = body.range(of: " (", options: .backwards, range: on.upperBound..<body.endIndex),
                  let close = body[open.upperBound...].firstIndex(where: { $0 == "," || $0 == ")" }) else { continue }
            let mountPath = String(line[on.upperBound..<open.lowerBound])
            out[URL(fileURLWithPath: mountPath).standardizedFileURL.path] = String(line[open.upperBound..<close])
        }
        return out
    }

    /// Sidebar badge for a Linux file system type; `nil` for NTFS (handled by the NTFS badge).
    public static func badge(fsType: String?) -> String? {
        let t = (fsType ?? "").lowercased()
        if t.hasPrefix("ntfs") { return nil }
        if t == "btrfs" { return "Btrfs" }
        if t == "ext4" || t == "ext3" || t == "ext2" { return t }
        if t == "xfs" { return "XFS" }
        if t == "f2fs" { return "F2FS" }
        return "Linux"
    }

    /// Linux partitions from `diskutil list -plist external` (swap excluded).
    public static func parsePartitions(plist data: Data) -> [ExternalLinuxPartition] {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let disks = root["AllDisksAndPartitions"] as? [[String: Any]] else { return [] }
        var found: [ExternalLinuxPartition] = []
        for disk in disks {
            for part in disk["Partitions"] as? [[String: Any]] ?? [] {
                let content = part["Content"] as? String ?? ""
                guard content.localizedCaseInsensitiveContains("Linux"), !content.localizedCaseInsensitiveContains("swap"),
                      let ident = part["DeviceIdentifier"] as? String else { continue }
                let node = "/dev/\(ident)"
                guard NTFSManager.isValidBSDDeviceNode(node) else { continue }
                let bytes = (part["Size"] as? NSNumber)?.uint64Value ?? 0
                let size = ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
                found.append(ExternalLinuxPartition(deviceNode: node, sizeLabel: size, name: "Linux · \(size) (\(ident))", sizeBytes: bytes))
            }
        }
        return found
    }

    /// Hides partitions already mounted (natively or via anylinuxfs) and small boot/system partitions.
    public static func visiblePartitions(_ all: [ExternalLinuxPartition], mountedDevices: Set<String>) -> [ExternalLinuxPartition] {
        all.filter { !mountedDevices.contains($0.deviceNode) && $0.sizeBytes >= minListedPartitionBytes }
    }
}

/// Pure user-space NTFS volume detector, remount helper (prioritizing `anylinuxfs` Linux `ntfs3`,
/// with fallback to `FUSE-T / macFUSE + ntfs-3g`), and safe ejector.
public actor NTFSManager {
    public init() {}

    /// Fast zero-subprocess POSIX `statfs` query to get BSD device node (e.g. `/dev/disk4s1`),
    /// filesystem type, read-only flag, and kernel-accurate total/available bytes.
    public nonisolated static func statVolume(at url: URL) -> (
        deviceNode: String?,
        fsType: String?,
        isReadOnly: Bool,
        totalBytes: UInt64,
        freeBytes: UInt64
    ) {
        var buf = statfs()
        let ok = url.path.withCString { cPath in
            statfs(cPath, &buf) == 0
        }
        guard ok else { return (nil, nil, false, 0, 0) }

        let dev = withUnsafePointer(to: buf.f_mntfromname) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MNAMELEN)) { String(cString: $0) }
        }
        let fsType = withUnsafePointer(to: buf.f_fstypename) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
        let isRO = (buf.f_flags & UInt32(MNT_RDONLY)) != 0
        let blockSize = UInt64(buf.f_bsize)
        let total = UInt64(buf.f_blocks).multipliedReportingOverflow(by: blockSize)
        let free = UInt64(buf.f_bavail).multipliedReportingOverflow(by: blockSize)
        return (
            dev.isEmpty ? nil : dev,
            fsType.isEmpty ? nil : fsType,
            isRO,
            total.overflow ? 0 : total.partialValue,
            free.overflow ? 0 : free.partialValue
        )
    }

    /// Validates a BSD device node strictly (`/dev/diskNsM`) before passing to any mount/unmount command (ECC security).
    public nonisolated static func isValidBSDDeviceNode(_ dev: String) -> Bool {
        let pattern = #"^/dev/disk[0-9]+s[0-9]+$"#
        return dev.range(of: pattern, options: .regularExpression) != nil
    }

    public func detectDriverStatus() -> NTFSDriverStatus {
        let fm = FileManager.default
        let anylinuxfsCandidates = [
            "/opt/homebrew/bin/anylinuxfs",
            "/usr/local/bin/anylinuxfs",
        ]
        let anylinuxfsPath = anylinuxfsCandidates.first { fm.isExecutableFile(atPath: $0) }

        let ntfsCandidates = [
            "/opt/homebrew/bin/ntfs-3g",
            "/usr/local/bin/ntfs-3g",
            "/opt/homebrew/sbin/ntfs-3g",
            "/usr/local/sbin/ntfs-3g",
        ]
        let ntfsPath = ntfsCandidates.first { fm.isExecutableFile(atPath: $0) }
        let hasFuseT = fm.fileExists(atPath: "/Library/Application Support/fuse-t")
            || fm.fileExists(atPath: "/usr/local/lib/libfuse-t.dylib")
            || fm.fileExists(atPath: "/opt/homebrew/lib/libfuse-t.dylib")
        let hasMacFUSE = fm.fileExists(atPath: "/Library/Filesystems/macfuse.fs")
            || fm.fileExists(atPath: "/Library/Frameworks/macFUSE.framework")
        let hasBrew = fm.isExecutableFile(atPath: "/opt/homebrew/bin/brew")
            || fm.isExecutableFile(atPath: "/usr/local/bin/brew")

        return NTFSDriverStatus(
            anylinuxfsPath: anylinuxfsPath,
            ntfs3gPath: ntfsPath,
            hasFuseT: hasFuseT,
            hasMacFUSE: hasMacFUSE,
            hasHomebrew: hasBrew
        )
    }

    /// Remounts a read-only NTFS volume in Read-Write mode:
    /// 1) Prefers `anylinuxfs` (Linux kernel `ntfs3`, fastest, kextless)
    /// 2) Falls back to `FUSE-T / macFUSE + ntfs-3g`
    public func remountReadWrite(drive: DriveInfo) async throws -> URL {
        let status = detectDriverStatus()
        guard status.canRemountRW else {
            throw "NTFS Read-Write driver not installed (\(status.summary))."
        }
        guard let deviceNode = drive.deviceNode, Self.isValidBSDDeviceNode(deviceNode) else {
            throw "Invalid BSD device node for volume '\(drive.name)'."
        }

        // Strict allowlist for FUSE volname & /Volumes/<name> (blocks ',' mount-option injection and '..' traversal)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 _.-")
        let filtered = String(drive.name.unicodeScalars.filter { allowed.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let mountName = (filtered.isEmpty || filtered == "." || filtered == ".." || filtered.hasPrefix("."))
            ? "NTFS_Volume"
            : filtered
        let mountPoint = "/Volumes/\(mountName)"

        let sh: String
        if let anylinuxfs = status.anylinuxfsPath {
            // Unmount read-only macOS FSKit mount synchronously first; abort if unmount fails.
            // Then launch anylinuxfs (Linux kernel ntfs3) in background.
            sh = """
            /usr/sbin/diskutil unmount '\(deviceNode)' || exit 1; \
            /usr/bin/nohup '\(anylinuxfs)' '\(deviceNode)' >/dev/null 2>&1 </dev/null & \
            sleep 2
            """
        } else if let ntfs3g = status.ntfs3gPath {
            sh = """
            /usr/sbin/diskutil unmount '\(deviceNode)' || exit 1; \
            /bin/mkdir -p '\(mountPoint)' && \
            '\(ntfs3g)' '\(deviceNode)' '\(mountPoint)' -o local,allow_other,auto_xattr,volname='\(mountName)'
            """
        } else {
            throw "No supported NTFS write driver found."
        }

        let escapedForAppleScript = sh
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

        let (exitCode, stderr) = try runProcess(
            executable: "/usr/bin/osascript",
            arguments: ["-e", script]
        )
        guard exitCode == 0 else {
            if stderr.localizedCaseInsensitiveContains("User canceled") {
                throw "Cancelled by user."
            }
            throw "NTFS remount failed: \(stderr.isEmpty ? "exit \(exitCode)" : stderr)"
        }

        // Verify the volume actually mounted in Read-Write mode (poll briefly for anylinuxfs microVM)
        let fm = FileManager.default
        let diskShort = URL(fileURLWithPath: deviceNode).lastPathComponent
        let candidates = [
            URL(fileURLWithPath: mountPoint).standardizedFileURL,
            URL(fileURLWithPath: "/Volumes/\(diskShort)").standardizedFileURL,
        ]
        for attempt in 0..<6 {
            for candidate in candidates where fm.fileExists(atPath: candidate.path) {
                let st = Self.statVolume(at: candidate)
                if st.fsType != nil && !st.isReadOnly {
                    return candidate
                }
            }
            if attempt < 5 {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        throw "Volume '\(drive.name)' did not mount in Read-Write mode. Check if another NTFS driver or process is holding the disk."
    }

    /// Safely flushes and ejects an external/NTFS volume (handles both standard disks and anylinuxfs mounts).
    public func ejectVolume(drive: DriveInfo) async throws {
        let status = detectDriverStatus()
        if drive.linuxSourceDevice != nil {
            let (code, _) = try runProcess(executable: "/sbin/umount", arguments: [drive.root.path])
            if code == 0 { return }
            if let anylinuxfs = status.anylinuxfsPath {
                _ = try? runProcess(executable: anylinuxfs, arguments: ["stop"])
            }
        } else if drive.isNetwork {
            let (code, _) = try runProcess(executable: "/sbin/umount", arguments: [drive.root.path])
            if code == 0 { return }
        }

        let target: String
        if let dev = drive.deviceNode, Self.isValidBSDDeviceNode(dev) {
            target = dev
        } else {
            target = drive.root.path
        }
        let (exitCode, stderr) = try runProcess(
            executable: "/usr/sbin/diskutil",
            arguments: ["eject", target]
        )
        guard exitCode == 0 else {
            throw "Eject failed: \(stderr.isEmpty ? "exit \(exitCode)" : stderr)"
        }
    }

    /// Read-only scan for plugged-in external Linux partitions (`ext4` / `Btrfs` / `XFS`) that are not mounted yet
    /// and are large enough to be data partitions. `mountedDevices`: device nodes behind the current volumes.
    public func listUnmountedLinuxPartitions(mountedDevices: Set<String>) -> [ExternalLinuxPartition] {
        guard let data = try? runProcessOutput(executable: "/usr/sbin/diskutil", arguments: ["list", "-plist", "external"]) else {
            return []
        }
        return LinuxVolumeInfo.visiblePartitions(LinuxVolumeInfo.parsePartitions(plist: data), mountedDevices: mountedDevices)
    }

    /// Mount path → Linux fs type for volumes served by `anylinuxfs` (empty when it is not installed or idle).
    public func anylinuxfsMountTypes() -> [String: String] {
        guard let anylinuxfs = detectDriverStatus().anylinuxfsPath,
              let data = try? runProcessOutput(executable: anylinuxfs, arguments: ["status"]) else { return [:] }
        return LinuxVolumeInfo.parseAnylinuxfsStatus(String(decoding: data, as: UTF8.self))
    }

    /// Verifies that a BSD device node is syntactically safe and still present in devfs (`/dev/diskXsY`).
    public nonisolated static func isDeviceNodeConnected(
        _ deviceNode: String,
        existsCheck: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        isValidBSDDeviceNode(deviceNode) && existsCheck(deviceNode)
    }

    /// Confirms an external Linux partition is still physically attached right now (both `/dev` node and `diskutil`).
    public func isLinuxPartitionConnected(_ partition: ExternalLinuxPartition) -> Bool {
        guard Self.isDeviceNodeConnected(partition.deviceNode) else { return false }
        guard let data = try? runProcessOutput(executable: "/usr/sbin/diskutil", arguments: ["list", "-plist", "external"]) else {
            return false
        }
        return LinuxVolumeInfo.parsePartitions(plist: data).contains { $0.deviceNode == partition.deviceNode }
    }

    /// Shown to the user before mounting, and exactly what runs (with administrator rights).
    public nonisolated static func linuxMountCommand(anylinuxfsPath: String, deviceNode: String, readOnly: Bool) -> String {
        readOnly ? "\(anylinuxfsPath) mount -o ro \(deviceNode)" : "\(anylinuxfsPath) mount \(deviceNode)"
    }

    /// Mounts a Linux partition (`ext4`/`Btrfs`/`XFS`) safely via `anylinuxfs` (zero raw block writes from app).
    public func mountLinuxPartition(_ partition: ExternalLinuxPartition, readOnly: Bool) async throws -> URL {
        guard Self.isValidBSDDeviceNode(partition.deviceNode) else {
            throw "Invalid BSD device node '\(partition.deviceNode)'."
        }
        guard Self.isDeviceNodeConnected(partition.deviceNode) else {
            throw "Drive is no longer connected."
        }
        let status = detectDriverStatus()
        guard let anylinuxfs = status.anylinuxfsPath else {
            throw "Install anylinuxfs to mount Linux partitions (\(status.installCommand))"
        }
        let roFlag = readOnly ? " -o ro" : ""
        let sh = "/usr/bin/nohup '\(anylinuxfs)' mount\(roFlag) '\(partition.deviceNode)' >/dev/null 2>&1 </dev/null & sleep 2"
        let escaped = sh.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        let (code, stderr) = try runProcess(executable: "/usr/bin/osascript", arguments: ["-e", script])
        guard code == 0 else {
            throw stderr.localizedCaseInsensitiveContains("User canceled") ? "Cancelled by user." : "Mount failed: \(stderr)"
        }
        return URL(fileURLWithPath: "/Volumes").standardizedFileURL
    }

    /// Stdout of a short read-only command; throws on a non-zero exit.
    private func runProcessOutput(executable: String, arguments: [String]) throws -> Data {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { throw "\(executable) exited \(proc.terminationStatus)" }
        return data
    }

    private func runProcess(executable: String, arguments: [String]) throws -> (Int32, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let errText = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (proc.terminationStatus, errText)
    }
}

/// Watches macOS DiskArbitration for physical disk plug/unplug events (including unmounted Linux disks
/// that never emit `NSWorkspace.didMountNotification` / `didUnmountNotification`).
public final class DiskArbitrationMonitor: @unchecked Sendable {
    private final class CallbackState: @unchecked Sendable {
        let queue: DispatchQueue
        private let lock = NSLock()
        private var isActive = true
        private var pendingWork: DispatchWorkItem?
        private var onDiskChange: (@Sendable () -> Void)?

        init(queue: DispatchQueue, onDiskChange: @escaping @Sendable () -> Void) {
            self.queue = queue
            self.onDiskChange = onDiskChange
        }

        func scheduleRefresh() {
            lock.lock()
            guard isActive, let handler = onDiskChange else {
                lock.unlock()
                return
            }
            pendingWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.stillActive() else { return }
                handler()
            }
            pendingWork = work
            lock.unlock()
            queue.asyncAfter(deadline: .now() + .milliseconds(300), execute: work)
        }

        private func stillActive() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return isActive
        }

        func invalidate() {
            lock.lock()
            isActive = false
            pendingWork?.cancel()
            pendingWork = nil
            onDiskChange = nil
            lock.unlock()
        }
    }

    private let queue = DispatchQueue(label: "com.khogao.MacExplorer.diskArbitration", qos: .utility)
    private let session: DASession?
    private let state: CallbackState
    private let retainedContext: UnsafeMutableRawPointer?

    public init(onDiskChange: @escaping @Sendable () -> Void) {
        let state = CallbackState(queue: queue, onDiskChange: onDiskChange)
        self.state = state
        self.session = DASessionCreate(kCFAllocatorDefault)
        guard let session else {
            self.retainedContext = nil
            return
        }

        // Retain `state` for the lifetime of the registered DiskArbitration callbacks; released
        // asynchronously on `queue` in `deinit` after detaching the session (0 UAF, 0 deadlock).
        let ctx = Unmanaged.passRetained(state).toOpaque()
        self.retainedContext = ctx
        let callback: DADiskAppearedCallback = { _, rawCtx in
            guard let rawCtx else { return }
            let s = Unmanaged<CallbackState>.fromOpaque(rawCtx).takeUnretainedValue()
            s.scheduleRefresh()
        }
        DARegisterDiskAppearedCallback(session, nil, callback, ctx)
        DARegisterDiskDisappearedCallback(session, nil, callback, ctx)
        DASessionSetDispatchQueue(session, queue)
    }

    deinit {
        state.invalidate()
        if let session {
            DASessionSetDispatchQueue(session, nil)
        }
        if let ctx = retainedContext {
            let unmanaged = Unmanaged<CallbackState>.fromOpaque(ctx)
            queue.async {
                unmanaged.release()
            }
        }
    }
}
