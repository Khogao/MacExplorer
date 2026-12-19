import Foundation
import NetFS
import AppKit
import Darwin

public enum NetworkMountError: Error, LocalizedError, Equatable, Sendable {
    case invalidAddress(String)
    case cancelled
    case timedOut
    case authFailed(String)
    case serverUnreachable(String)
    case mountFailed(String)
    case unmountFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress(let message):
            return message.isEmpty ? "Invalid network address." : message
        case .cancelled:
            return "Connection was cancelled."
        case .timedOut:
            return "Connection timed out while mounting network share."
        case .authFailed(let message):
            return message.isEmpty ? "Authentication failed. Check username and password." : message
        case .serverUnreachable(let message):
            return message.isEmpty ? "Network server is unreachable." : message
        case .mountFailed(let message):
            return message.isEmpty ? "Failed to mount network share." : message
        case .unmountFailed(let message):
            return message.isEmpty ? "Failed to disconnect network share." : message
        }
    }
}

public protocol NetworkMounting: Sendable {
    func mount(
        address: String,
        authMode: NetworkAuthMode,
        username: String?,
        password: String?,
        allowSystemAuthUI: Bool,
        timeoutSeconds: TimeInterval
    ) async throws -> URL

    func unmount(mountPoint: URL) async throws
}

extension NetworkMounting {
    public func mount(
        address: String,
        authMode: NetworkAuthMode,
        username: String?,
        password: String?,
        allowSystemAuthUI: Bool = false,
        timeoutSeconds: TimeInterval = 15.0
    ) async throws -> URL {
        try await mount(
            address: address,
            authMode: authMode,
            username: username,
            password: password,
            allowSystemAuthUI: allowSystemAuthUI,
            timeoutSeconds: timeoutSeconds
        )
    }
}

public final class NetFSNetworkMountManager: NetworkMounting, @unchecked Sendable {
    private static let mountQueue = DispatchQueue(
        label: "com.khogao.MacExplorer.netfs",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private final class MountRequestState: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<URL, Error>?
        private var requestID: AsyncRequestID?
        private var timer: DispatchSourceTimer?
        private var resumed = false
        private var cancelledOrTimedOut = false
        private var completedNaturally = false

        func attach(continuation: CheckedContinuation<URL, Error>) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if cancelledOrTimedOut {
                return false
            }
            self.continuation = continuation
            return true
        }

        func setRequestID(_ id: AsyncRequestID?) {
            guard let id else { return }
            lock.lock()
            if cancelledOrTimedOut {
                lock.unlock()
                _ = NetFSMountURLCancel(id)
                return
            }
            if !resumed && !completedNaturally {
                self.requestID = id
            }
            lock.unlock()
        }

        func setTimer(_ timer: DispatchSourceTimer) {
            lock.lock()
            if resumed || cancelledOrTimedOut || completedNaturally {
                lock.unlock()
                timer.cancel()
                return
            }
            self.timer = timer
            lock.unlock()
        }

        func cancelAndResume(error: Error) {
            lock.lock()
            cancelledOrTimedOut = true
            guard !resumed else {
                lock.unlock()
                return
            }
            resumed = true
            let cont = continuation
            continuation = nil
            let req = requestID
            requestID = nil
            let activeTimer = timer
            timer = nil
            lock.unlock()

            activeTimer?.cancel()
            if let req {
                _ = NetFSMountURLCancel(req)
            }
            cont?.resume(throwing: error)
        }

        func complete(with result: Result<URL, Error>) {
            lock.lock()
            completedNaturally = true
            guard !resumed else {
                lock.unlock()
                return
            }
            resumed = true
            let cont = continuation
            continuation = nil
            requestID = nil
            let activeTimer = timer
            timer = nil
            lock.unlock()

            activeTimer?.cancel()
            cont?.resume(with: result)
        }
    }

    private let commandRunner: NetworkCommandRunning

    public init(commandRunner: NetworkCommandRunning = DefaultNetworkCommandRunner()) {
        self.commandRunner = commandRunner
    }

    public static func buildMountURL(from address: String) throws -> URL {
        let normalized: NormalizedNetworkAddress
        switch normalizeNetworkAddress(address, defaultProtocol: .smb, allowServerOnly: true) {
        case .success(let value):
            normalized = value
        case .failure(let reason):
            throw NetworkMountError.invalidAddress(reason)
        }

        var components = URLComponents()
        components.scheme = normalized.protocolKind.scheme
        components.host = normalized.host
        components.port = normalized.port
        if !normalized.path.isEmpty {
            components.path = normalized.path
        }

        if let url = components.url {
            return url
        }
        if let fallback = URLComponents(string: normalized.canonicalURL)?.url {
            return fallback
        }
        throw NetworkMountError.invalidAddress("Could not construct a valid network URL.")
    }

    public func mount(
        address: String,
        authMode: NetworkAuthMode,
        username: String?,
        password: String?,
        allowSystemAuthUI: Bool = false,
        timeoutSeconds: TimeInterval = 15.0
    ) async throws -> URL {
        if Task.isCancelled {
            throw NetworkMountError.cancelled
        }

        let mountURL = try Self.buildMountURL(from: address)
        let clampedTimeout = max(1.0, timeoutSeconds)

        let cleanUser = username?.trimmingCharacters(in: .whitespacesAndNewlines)
        let userCF: CFString? = (authMode == .registered && cleanUser?.isEmpty == false)
            ? (cleanUser as CFString?)
            : nil
        let passCF: CFString? = (authMode == .registered && password?.isEmpty == false)
            ? (password as CFString?)
            : nil

        let openOptions = NSMutableDictionary()
        if authMode == .guest {
            openOptions[kNetFSUseGuestKey as String] = kCFBooleanTrue
        }
        openOptions[kNAUIOptionKey as String] = allowSystemAuthUI ? kNAUIOptionAllowUI : kNAUIOptionNoUI

        let mountOptions = NSMutableDictionary()
        mountOptions[kNetFSSoftMountKey as String] = kCFBooleanTrue

        let state = MountRequestState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard state.attach(continuation: continuation) else {
                    continuation.resume(throwing: NetworkMountError.cancelled)
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: Self.mountQueue)
                timer.schedule(deadline: .now() + clampedTimeout)
                timer.setEventHandler {
                    state.cancelAndResume(error: NetworkMountError.timedOut)
                }
                state.setTimer(timer)
                timer.resume()

                var rawRequestID: AsyncRequestID?
                let startStatus = NetFSMountURLAsync(
                    mountURL as CFURL,
                    nil,
                    userCF,
                    passCF,
                    openOptions as CFMutableDictionary,
                    mountOptions as CFMutableDictionary,
                    &rawRequestID,
                    Self.mountQueue
                ) { status, _, mountpoints in
                    if status == 0 {
                        let paths = (mountpoints as? [Any])?.compactMap { $0 as? String } ?? []
                        if let firstPath = paths.first, !firstPath.isEmpty {
                            state.complete(with: .success(URL(fileURLWithPath: firstPath).standardizedFileURL))
                        } else {
                            state.complete(
                                with: .failure(NetworkMountError.mountFailed("Mount succeeded without a local mount point."))
                            )
                        }
                    } else {
                        state.complete(with: .failure(Self.mapNetFSError(status)))
                    }
                }

                if startStatus != 0 {
                    state.complete(with: .failure(Self.mapNetFSError(startStatus)))
                    return
                }

                state.setRequestID(rawRequestID)
            }
        } onCancel: {
            state.cancelAndResume(error: NetworkMountError.cancelled)
        }
    }

    public func unmount(mountPoint: URL) async throws {
        let stdMount = mountPoint.standardizedFileURL
        do {
            try await RemoteVolumeGuard.runOffPool(timeoutSeconds: 10.0) {
                try NSWorkspace.shared.unmountAndEjectDevice(at: stdMount)
            }
            return
        } catch let wsError {
            if wsError is CancellationError {
                throw NetworkMountError.cancelled
            }
            let result: (exitCode: Int32, stdout: String, stderr: String)
            do {
                result = try await commandRunner.run(
                    executable: "/sbin/umount",
                    arguments: [stdMount.path],
                    timeoutSeconds: 8.0
                )
            } catch is CancellationError {
                throw NetworkMountError.cancelled
            } catch let discoveryErr as NetworkDiscoveryError {
                switch discoveryErr {
                case .timedOut:
                    throw NetworkMountError.unmountFailed("Unmount timed out.")
                default:
                    throw NetworkMountError.unmountFailed(discoveryErr.localizedDescription)
                }
            } catch {
                throw NetworkMountError.unmountFailed(error.localizedDescription)
            }
            if result.exitCode == 0 {
                return
            }
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NetworkMountError.unmountFailed(
                detail.isEmpty ? wsError.localizedDescription : detail
            )
        }
    }

    public static func mapNetFSError(_ status: Int32) -> NetworkMountError {
        switch status {
        case -128, ECANCELED:
            return .cancelled
        case -6003, -5998:
            return .mountFailed("No shares available")
        case EACCES, EPERM, EAUTH, -5045, -5046, -5997, -5999, -6004:
            return .authFailed("Authentication failed (code \(status)).")
        case ECONNREFUSED, EHOSTDOWN, ENETDOWN, ETIMEDOUT, EHOSTUNREACH, ENETUNREACH, ENXIO, EADDRNOTAVAIL:
            return .serverUnreachable("Server is unreachable (code \(status)).")
        default:
            return .mountFailed("Mount failed (code \(status)).")
        }
    }
}

public enum NetworkLocationMatcher {
    public static func mountedDrive(
        for location: NetworkLocation,
        in drives: [DriveInfo]
    ) -> DriveInfo? {
        guard case .success(let locNorm) = normalizeNetworkAddress(
            location.address,
            defaultProtocol: location.protocolKind,
            allowServerOnly: true
        ) else {
            return nil
        }

        // For SMB and NFS, a location without a share/export path cannot match a specific mounted share.
        if (locNorm.protocolKind == .smb || locNorm.protocolKind == .nfs) && locNorm.path.isEmpty {
            return nil
        }

        for drive in drives where drive.isNetwork {
            let rawRemote = (drive.remoteURL?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                $0.isEmpty ? nil : $0
            } ?? drive.deviceNode

            guard let rawRemote,
                  !rawRemote.isEmpty,
                  case .success(let drvNorm) = normalizeNetworkAddress(
                      rawRemote,
                      defaultProtocol: inferredProtocol(for: drive, fallback: locNorm.protocolKind),
                      allowServerOnly: true
                  ) else {
                continue
            }

            guard locNorm.protocolKind.scheme == drvNorm.protocolKind.scheme else {
                continue
            }
            guard hostsMatch(locNorm.host, drvNorm.host) else {
                continue
            }
            if !portsCompatible(locNorm.port, drvNorm.port, protocolKind: locNorm.protocolKind) {
                continue
            }
            if pathsMatch(locNorm.path, drvNorm.path, protocolKind: locNorm.protocolKind) {
                return drive
            }
        }
        return nil
    }

    public static func isPath(_ url: URL, insideVolume root: URL) -> Bool {
        let p = url.standardizedFileURL.path.precomposedStringWithCanonicalMapping
        let r = root.standardizedFileURL.path.precomposedStringWithCanonicalMapping
        if r == "/" {
            return p.hasPrefix("/")
        }
        return p == r || p.hasPrefix(r + "/")
    }

    private static func inferredProtocol(for drive: DriveInfo, fallback: NetworkProtocol) -> NetworkProtocol {
        let fmt = drive.formatName.lowercased()
        if fmt.contains("nfs") { return .nfs }
        if fmt.contains("webdavs") { return .webdavs }
        if fmt.contains("webdav") { return .webdav }
        if fmt.contains("smb") { return .smb }
        return fallback
    }

    private static func hostsMatch(_ lhs: String, _ rhs: String) -> Bool {
        let a = normalizeHost(lhs)
        let b = normalizeHost(rhs)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b {
            return true
        }
        let aBase = stripOptionalDotLocal(a)
        let bBase = stripOptionalDotLocal(b)
        // Strip optional trailing .local only when the base hostname matches (e.g. "mynas.local" vs "mynas").
        return (a != aBase || b != bBase) && aBase == bBase
    }

    private static func normalizeHost(_ raw: String) -> String {
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while host.hasSuffix(".") {
            host.removeLast()
        }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = host.replacingOccurrences(of: "%25", with: "%")
        }
        return host
    }

    private static func stripOptionalDotLocal(_ host: String) -> String {
        if host.hasSuffix(".local") && host.count > ".local".count {
            return String(host.dropLast(".local".count))
        }
        return host
    }

    private static func portsCompatible(_ lhs: Int?, _ rhs: Int?, protocolKind: NetworkProtocol) -> Bool {
        let effectiveLhs = lhs ?? protocolKind.defaultPort
        let effectiveRhs = rhs ?? protocolKind.defaultPort
        if lhs != nil && rhs != nil {
            return effectiveLhs == effectiveRhs
        }
        return effectiveLhs == effectiveRhs
    }

    private static func pathsMatch(_ lhs: String, _ rhs: String, protocolKind: NetworkProtocol) -> Bool {
        let normL = normalizePath(lhs)
        let normR = normalizePath(rhs)

        switch protocolKind {
        case .smb:
            guard !normL.isEmpty, !normR.isEmpty else { return false }
            return normL.lowercased() == normR.lowercased()
        case .nfs:
            guard !normL.isEmpty, !normR.isEmpty else { return false }
            return normL == normR
        case .webdav, .webdavs:
            return normL == normR
        }
    }

    private static func normalizePath(_ raw: String) -> String {
        let decoded = (raw.removingPercentEncoding ?? raw).precomposedStringWithCanonicalMapping
        let segments = decoded.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        return segments.isEmpty ? "" : ("/" + segments.joined(separator: "/"))
    }
}
