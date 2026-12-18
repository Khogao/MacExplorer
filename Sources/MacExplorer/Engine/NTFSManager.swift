import Foundation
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

        let safeVolName = drive.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "\\", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let mountName = safeVolName.isEmpty ? "NTFS_Volume" : safeVolName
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
        if drive.isNetwork, let anylinuxfs = status.anylinuxfsPath {
            let (code, _) = try runProcess(executable: "/sbin/umount", arguments: [drive.root.path])
            if code == 0 { return }
            _ = try? runProcess(executable: anylinuxfs, arguments: ["stop"])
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

    /// Read-only scan for plugged-in unmounted external Linux partitions (`ext4` / `Btrfs` / `XFS`).
    public func listUnmountedLinuxPartitions() -> [ExternalLinuxPartition] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        proc.arguments = ["list", "external"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else {
                return []
            }
            var found: [ExternalLinuxPartition] = []
            for line in text.components(separatedBy: .newlines) {
                guard line.contains("Linux Filesystem") || line.contains("Linux") else { continue }
                let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                guard let devShort = parts.last, devShort.hasPrefix("disk") else { continue }
                let devNode = "/dev/\(devShort)"
                guard Self.isValidBSDDeviceNode(devNode) else { continue }
                let sizeLabel = parts.count >= 3 ? "\(parts[parts.count - 3]) \(parts[parts.count - 2])" : ""
                found.append(ExternalLinuxPartition(deviceNode: devNode, sizeLabel: sizeLabel, name: "Linux (\(devShort))"))
            }
            return found
        } catch {
            return []
        }
    }

    /// Mounts a Linux partition (`ext4`/`Btrfs`/`XFS`) safely via `anylinuxfs` (zero raw block writes from app).
    public func mountLinuxPartition(_ partition: ExternalLinuxPartition) async throws -> URL {
        let status = detectDriverStatus()
        guard let anylinuxfs = status.anylinuxfsPath else {
            throw "Install anylinuxfs to mount Linux partitions (\(status.installCommand))"
        }
        guard Self.isValidBSDDeviceNode(partition.deviceNode) else {
            throw "Invalid BSD device node '\(partition.deviceNode)'."
        }
        let sh = "/usr/bin/nohup '\(anylinuxfs)' '\(partition.deviceNode)' >/dev/null 2>&1 </dev/null & sleep 2"
        let escaped = sh.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        let (code, stderr) = try runProcess(executable: "/usr/bin/osascript", arguments: ["-e", script])
        guard code == 0 else {
            throw stderr.localizedCaseInsensitiveContains("User canceled") ? "Cancelled by user." : "Mount failed: \(stderr)"
        }
        return URL(fileURLWithPath: "/Volumes").standardizedFileURL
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
