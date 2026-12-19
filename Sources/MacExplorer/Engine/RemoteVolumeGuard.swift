import Foundation
import Darwin

public enum RemoteVolumeError: Error, LocalizedError, Equatable, Sendable {
    case timedOut
    case volumeDisconnected
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .timedOut:
            return "The network volume did not respond in time."
        case .volumeDisconnected:
            return "The network volume is disconnected or no longer available."
        case .operationFailed(let message):
            return message.isEmpty ? "The network volume operation failed." : message
        }
    }
}

public enum RemoteVolumeGuard {
    private static let remoteQueue = DispatchQueue(
        label: "com.khogao.MacExplorer.remoteIO",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private final class GuardState<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?
        private var timer: DispatchSourceTimer?
        private var resumed = false
        private var preCancelled = false

        func attach(continuation: CheckedContinuation<T, Error>) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if preCancelled {
                return false
            }
            self.continuation = continuation
            return true
        }

        func attachTimer(_ timer: DispatchSourceTimer) {
            lock.lock()
            if resumed || preCancelled {
                lock.unlock()
                timer.cancel()
                return
            }
            self.timer = timer
            lock.unlock()
        }

        func markCancelled() {
            lock.lock()
            preCancelled = true
            guard !resumed else {
                lock.unlock()
                return
            }
            resumed = true
            let cont = continuation
            continuation = nil
            let activeTimer = timer
            timer = nil
            lock.unlock()

            activeTimer?.cancel()
            cont?.resume(throwing: CancellationError())
        }

        func resumeOnce(with result: Result<T, Error>) {
            lock.lock()
            guard !resumed else {
                lock.unlock()
                return
            }
            resumed = true
            let cont = continuation
            continuation = nil
            let activeTimer = timer
            timer = nil
            lock.unlock()

            activeTimer?.cancel()
            cont?.resume(with: result)
        }
    }

    /// O(1) zero-subprocess check whether `url` resides on a remote network filesystem.
    /// Excludes local `anylinuxfs` / loopback NFS mounts.
    public static func isNetworkFilesystem(at url: URL) -> Bool {
        let stdPath = url.standardizedFileURL.path
        var buf = statfs()
        let rc: Int32 = stdPath.withCString { cPath in
            statfs(cPath, &buf)
        }
        if rc != 0 {
            let code = errno
            // If statfs itself fails on a /Volumes/ path with a remote disconnect errno,
            // treat as network filesystem so callers route through guarded timeout/disconnect handling.
            if stdPath.hasPrefix("/Volumes/"),
               code == ENOTCONN || code == ESTALE || code == ENXIO || code == ETIMEDOUT {
                return true
            }
            return false
        }

        let isLocal = (buf.f_flags & UInt32(MNT_LOCAL)) != 0
        if isLocal {
            return false
        }

        let mountedFrom = withUnsafePointer(to: buf.f_mntfromname) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MNAMELEN)) { String(cString: $0) }
        }
        let fsType = withUnsafePointer(to: buf.f_fstypename) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
        if LinuxVolumeInfo.isLocalLinuxNFS(mountedFrom: mountedFrom, fsType: fsType) {
            return false
        }
        return true
    }

    /// Executes `operation` on a dedicated non-cooperative concurrent DispatchQueue with a bounded timeout.
    /// Guarantees the underlying `CheckedContinuation` resumes at most once.
    public static func runOffPool<T: Sendable>(
        timeoutSeconds: TimeInterval,
        operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await runOffPoolInternal(timeoutSeconds: timeoutSeconds, targetURL: nil, operation: operation)
    }

    /// Variant that retains `targetURL` for accurate `ENOENT`-on-dead-mount detection.
    public static func runOffPool<T: Sendable>(
        timeoutSeconds: TimeInterval,
        at targetURL: URL,
        operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await runOffPoolInternal(timeoutSeconds: timeoutSeconds, targetURL: targetURL, operation: operation)
    }

    private static func runOffPoolInternal<T: Sendable>(
        timeoutSeconds: TimeInterval,
        targetURL: URL?,
        operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        if Task.isCancelled {
            throw CancellationError()
        }

        let clampedTimeout = max(0.05, timeoutSeconds)
        let state = GuardState<T>()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard state.attach(continuation: continuation) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: remoteQueue)
                timer.schedule(deadline: .now() + clampedTimeout)
                timer.setEventHandler {
                    state.resumeOnce(with: .failure(RemoteVolumeError.timedOut))
                }
                state.attachTimer(timer)
                timer.resume()

                remoteQueue.async {
                    do {
                        let value = try operation()
                        state.resumeOnce(with: .success(value))
                    } catch {
                        let mapped = mapRemoteError(error, targetURL: targetURL)
                        state.resumeOnce(with: .failure(mapped))
                    }
                }
            }
        } onCancel: {
            state.markCancelled()
        }
    }

    public static func mapRemoteError(_ error: Error, targetURL: URL? = nil) -> RemoteVolumeError {
        if let remoteErr = error as? RemoteVolumeError {
            return remoteErr
        }

        if let code = extractPOSIXErrno(from: error) {
            switch code {
            case ENOTCONN, ESTALE, ENXIO, EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH, ESHUTDOWN:
                return .volumeDisconnected
            case ETIMEDOUT:
                return .timedOut
            case ENOENT:
                if isDeadMount(for: targetURL ?? extractURL(from: error)) {
                    return .volumeDisconnected
                }
            default:
                break
            }
        }

        let nsErr = error as NSError
        if nsErr.domain == NSCocoaErrorDomain &&
            (nsErr.code == NSFileNoSuchFileError || nsErr.code == NSFileReadNoSuchFileError) {
            if isDeadMount(for: targetURL ?? extractURL(from: error)) {
                return .volumeDisconnected
            }
        }

        return .operationFailed(error.localizedDescription)
    }

    private static func extractPOSIXErrno(from error: Error) -> Int32? {
        if let posix = error as? POSIXError {
            return posix.code.rawValue
        }
        let nsErr = error as NSError
        if nsErr.domain == NSPOSIXErrorDomain {
            return Int32(nsErr.code)
        }
        if let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? Error {
            return extractPOSIXErrno(from: underlying)
        }
        return nil
    }

    private static func extractURL(from error: Error) -> URL? {
        let nsErr = error as NSError
        if let url = nsErr.userInfo[NSURLErrorKey] as? URL {
            return url
        }
        if let path = nsErr.userInfo[NSFilePathErrorKey] as? String, !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        if let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? Error {
            return extractURL(from: underlying)
        }
        return nil
    }

    private static func isDeadMount(for url: URL?) -> Bool {
        guard let url else { return false }
        let std = url.standardizedFileURL.path
        guard std.hasPrefix("/Volumes/") else { return false }
        let comps = std.split(separator: "/", omittingEmptySubsequences: true)
        guard comps.count >= 2 else { return false }
        let mountRoot = "/\(comps[0])/\(comps[1])"

        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: mountRoot, isDirectory: &isDir) {
            return true
        }
        var buf = statfs()
        let rc: Int32 = mountRoot.withCString { statfs($0, &buf) }
        if rc != 0 {
            let code = errno
            return code == ENOTCONN || code == ESTALE || code == ENXIO || code == ENOENT || code == ETIMEDOUT
        }
        // If `/Volumes/<name>` resolved back to the local root `/` filesystem, the remote share is no longer mounted there.
        let mountOn = withUnsafePointer(to: buf.f_mntonname) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MNAMELEN)) { String(cString: $0) }
        }
        return mountOn == "/"
    }
}
