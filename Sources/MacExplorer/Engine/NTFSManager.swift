import Foundation
import Darwin

public struct NTFSDriverStatus: Sendable {
    public let ntfs3gPath: String?
    public let hasFuseT: Bool
    public let hasMacFUSE: Bool
    public let hasHomebrew: Bool

    public var canRemountRW: Bool {
        ntfs3gPath != nil && (hasFuseT || hasMacFUSE)
    }

    public var summary: String {
        if canRemountRW {
            let fuseLabel = hasFuseT ? "FUSE-T (kextless)" : "macFUSE"
            return "Ready (\(fuseLabel) + ntfs-3g)"
        }
        var missing: [String] = []
        if !hasFuseT && !hasMacFUSE { missing.append("FUSE-T") }
        if ntfs3gPath == nil { missing.append("ntfs-3g") }
        return "Missing: " + missing.joined(separator: ", ")
    }

    public var installCommand: String {
        if hasHomebrew {
            return "brew install --cask fuse-t && brew tap gromgit/homebrew-fuse && brew install ntfs-3g-mac"
        }
        return #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" && brew install --cask fuse-t && brew tap gromgit/homebrew-fuse && brew install ntfs-3g-mac"#
    }
}

/// Pure user-space NTFS volume detector, remount helper (FUSE-T / macFUSE + ntfs-3g), and safe ejector.
public actor NTFSManager {
    public init() {}

    /// Fast zero-subprocess POSIX `statfs` query to get BSD device node (e.g. `/dev/disk4s1`) and read-only flag.
    public nonisolated static func statVolume(at url: URL) -> (deviceNode: String?, fsType: String?, isReadOnly: Bool) {
        var buf = statfs()
        let ok = url.path.withCString { cPath in
            statfs(cPath, &buf) == 0
        }
        guard ok else { return (nil, nil, false) }

        let dev = withUnsafePointer(to: buf.f_mntfromname) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MNAMELEN)) { String(cString: $0) }
        }
        let fsType = withUnsafePointer(to: buf.f_fstypename) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
        let isRO = (buf.f_flags & UInt32(MNT_RDONLY)) != 0
        return (dev.isEmpty ? nil : dev, fsType.isEmpty ? nil : fsType, isRO)
    }

    /// Validates a BSD device node strictly (`/dev/diskNsM`) before passing to any mount/unmount command (ECC security).
    public nonisolated static func isValidBSDDeviceNode(_ dev: String) -> Bool {
        let pattern = #"^/dev/disk[0-9]+s[0-9]+$"#
        return dev.range(of: pattern, options: .regularExpression) != nil
    }

    public func detectDriverStatus() -> NTFSDriverStatus {
        let fm = FileManager.default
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
            ntfs3gPath: ntfsPath,
            hasFuseT: hasFuseT,
            hasMacFUSE: hasMacFUSE,
            hasHomebrew: hasBrew
        )
    }

    /// Remounts a read-only NTFS volume in Read-Write mode via `ntfs-3g` using macOS native admin auth dialog.
    public func remountReadWrite(drive: DriveInfo) async throws -> URL {
        let status = detectDriverStatus()
        guard let ntfs3g = status.ntfs3gPath, status.canRemountRW else {
            throw "NTFS Read-Write driver not installed (\(status.summary))."
        }
        guard let deviceNode = drive.deviceNode, Self.isValidBSDDeviceNode(deviceNode) else {
            throw "Invalid BSD device node for volume '\(drive.name)'."
        }

        // Sanitize volume name for mount point under /Volumes/
        let safeVolName = drive.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "\\", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let mountName = safeVolName.isEmpty ? "NTFS_Volume" : safeVolName
        let mountPoint = "/Volumes/\(mountName)"

        // Build strictly quoted shell command executed via macOS native admin prompt (Touch ID / password)
        let sh = """
        /usr/sbin/diskutil unmount '\(deviceNode)' && \
        /bin/mkdir -p '\(mountPoint)' && \
        '\(ntfs3g)' '\(deviceNode)' '\(mountPoint)' -o local,allow_other,auto_xattr,volname='\(mountName)'
        """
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
        return URL(fileURLWithPath: mountPoint).standardizedFileURL
    }

    /// Safely flushes and ejects an external/NTFS volume.
    public func ejectVolume(drive: DriveInfo) async throws {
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
