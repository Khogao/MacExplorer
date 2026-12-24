import Foundation
import Network

public struct DiscoveredNetworkHost: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let serviceType: String
    public let protocolKind: NetworkProtocol
    public let domain: String
    public var resolvedHost: String?
    public var port: UInt16?
    public var txtPath: String?

    public init(
        name: String,
        serviceType: String,
        protocolKind: NetworkProtocol,
        domain: String,
        resolvedHost: String? = nil,
        port: UInt16? = nil,
        txtPath: String? = nil
    ) {
        self.id = "\(serviceType)|\(name)|\(domain)"
        self.name = name
        self.serviceType = serviceType
        self.protocolKind = protocolKind
        self.domain = domain
        self.resolvedHost = resolvedHost
        self.port = port
        self.txtPath = txtPath
    }
}

public struct RemoteShareItem: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let kindLabel: String
    public let comment: String
    public let isHiddenAdminShare: Bool

    public init(
        name: String,
        kindLabel: String,
        comment: String = "",
        isHiddenAdminShare: Bool = false
    ) {
        self.name = name
        self.kindLabel = kindLabel
        self.comment = comment
        self.isHiddenAdminShare = isHiddenAdminShare
    }
}

public enum NetworkDiscoveryError: Error, LocalizedError, Equatable, Sendable {
    case authRequired
    case unreachable(String)
    case timedOut
    case unsupportedProtocol
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .authRequired:
            return "Authentication is required to list shares on this server."
        case .unreachable(let message):
            return message.isEmpty ? "The network server is unreachable." : message
        case .timedOut:
            return "Share discovery timed out."
        case .unsupportedProtocol:
            return "Share browsing is not supported for this protocol."
        case .commandFailed(let message):
            return message.isEmpty ? "Failed to query network shares." : message
        }
    }
}

public protocol NetworkCommandRunning: Sendable {
    func run(
        executable: String,
        arguments: [String],
        timeoutSeconds: TimeInterval
    ) async throws -> (exitCode: Int32, stdout: String, stderr: String)
}

public protocol NetworkDiscovering: Sendable {
    func startDiscovery(onUpdate: @escaping @Sendable ([DiscoveredNetworkHost]) -> Void) async
    func stopDiscovery() async
    func resolveHost(_ host: DiscoveredNetworkHost, timeoutSeconds: TimeInterval) async -> DiscoveredNetworkHost
    func listShares(
        protocolKind: NetworkProtocol,
        host: String,
        port: Int?,
        authMode: NetworkAuthMode,
        username: String?,
        password: String?
    ) async throws -> [RemoteShareItem]
}

extension NetworkDiscovering {
    public func resolveHost(_ host: DiscoveredNetworkHost) async -> DiscoveredNetworkHost {
        await resolveHost(host, timeoutSeconds: 3.0)
    }
}

public struct DefaultNetworkCommandRunner: NetworkCommandRunning {
    private static let runnerQueue = DispatchQueue(
        label: "com.khogao.MacExplorer.netCmd",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private final class CommandState: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<(exitCode: Int32, stdout: String, stderr: String), Error>?
        private var process: Process?
        private var timer: DispatchSourceTimer?
        private var outHandle: FileHandle?
        private var errHandle: FileHandle?
        private var stdoutData = Data()
        private var stderrData = Data()
        private var finished = false
        private var preCancelled = false
        private var group: DispatchGroup?
        private var procLeft = false
        private var stdoutLeft = false
        private var stderrLeft = false

        func attach(
            continuation: CheckedContinuation<(exitCode: Int32, stdout: String, stderr: String), Error>,
            process: Process,
            outHandle: FileHandle,
            errHandle: FileHandle,
            group: DispatchGroup
        ) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if preCancelled {
                return false
            }
            self.continuation = continuation
            self.process = process
            self.outHandle = outHandle
            self.errHandle = errHandle
            self.group = group
            return true
        }

        func leaveProcess() {
            lock.lock()
            guard !procLeft, let g = group else {
                lock.unlock()
                return
            }
            procLeft = true
            lock.unlock()
            g.leave()
        }

        func leaveStdout() {
            lock.lock()
            guard !stdoutLeft, let g = group else {
                lock.unlock()
                return
            }
            stdoutLeft = true
            lock.unlock()
            g.leave()
        }

        func leaveStderr() {
            lock.lock()
            guard !stderrLeft, let g = group else {
                lock.unlock()
                return
            }
            stderrLeft = true
            lock.unlock()
            g.leave()
        }

        private func drainPendingGroupLeavesLocked() -> (DispatchGroup?, Int) {
            guard let g = group else { return (nil, 0) }
            var count = 0
            if !procLeft { procLeft = true; count += 1 }
            if !stdoutLeft { stdoutLeft = true; count += 1 }
            if !stderrLeft { stderrLeft = true; count += 1 }
            group = nil
            return (g, count)
        }

        func attachTimer(_ timer: DispatchSourceTimer) {
            lock.lock()
            if finished || preCancelled {
                lock.unlock()
                timer.cancel()
                return
            }
            self.timer = timer
            lock.unlock()
        }

        func appendStdout(_ chunk: Data) {
            lock.lock()
            if !finished {
                stdoutData.append(chunk)
            }
            lock.unlock()
        }

        func appendStderr(_ chunk: Data) {
            lock.lock()
            if !finished {
                stderrData.append(chunk)
            }
            lock.unlock()
        }

        func complete(process proc: Process) {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            let cont = continuation
            continuation = nil
            let activeTimer = timer
            timer = nil
            let outH = outHandle
            let errH = errHandle
            outHandle = nil
            errHandle = nil
            process = nil
            group = nil
            let outStr = String(decoding: stdoutData, as: UTF8.self)
            let errStr = String(decoding: stderrData, as: UTF8.self)
            lock.unlock()

            let exitCode = proc.isRunning ? -1 : proc.terminationStatus
            activeTimer?.cancel()
            outH?.readabilityHandler = nil
            errH?.readabilityHandler = nil
            try? outH?.close()
            try? errH?.close()
            cont?.resume(returning: (exitCode: exitCode, stdout: outStr, stderr: errStr))
        }

        func launchIfNotFinished(_ proc: Process) throws -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !finished && !preCancelled else {
                return false
            }
            try proc.run()
            return true
        }

        func fail(error: Error, terminateProcess: Bool) {
            lock.lock()
            if terminateProcess {
                preCancelled = true
            }
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            let cont = continuation
            continuation = nil
            let activeTimer = timer
            timer = nil
            let proc = process
            process = nil
            let outH = outHandle
            let errH = errHandle
            outHandle = nil
            errHandle = nil
            let (pendingGroup, pendingLeaves) = drainPendingGroupLeavesLocked()
            lock.unlock()

            activeTimer?.cancel()
            outH?.readabilityHandler = nil
            errH?.readabilityHandler = nil
            try? outH?.close()
            try? errH?.close()
            if terminateProcess, let proc, proc.isRunning {
                proc.terminate()
            }
            if let pendingGroup, pendingLeaves > 0 {
                for _ in 0..<pendingLeaves {
                    pendingGroup.leave()
                }
            }
            cont?.resume(throwing: error)
        }
    }

    public init() {}

    public func run(
        executable: String,
        arguments: [String],
        timeoutSeconds: TimeInterval
    ) async throws -> (exitCode: Int32, stdout: String, stderr: String) {
        if Task.isCancelled {
            throw CancellationError()
        }
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw NetworkDiscoveryError.commandFailed("Required system tool not found: \(executable)")
        }

        let clampedTimeout = max(0.1, timeoutSeconds)
        let state = CommandState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                proc.standardInput = FileHandle.nullDevice

                let outHandle = outPipe.fileHandleForReading
                let errHandle = errPipe.fileHandleForReading

                let group = DispatchGroup()
                group.enter() // process termination
                group.enter() // stdout EOF
                group.enter() // stderr EOF

                guard state.attach(
                    continuation: continuation,
                    process: proc,
                    outHandle: outHandle,
                    errHandle: errHandle,
                    group: group
                ) else {
                    try? outHandle.close()
                    try? errHandle.close()
                    group.leave()
                    group.leave()
                    group.leave()
                    continuation.resume(throwing: CancellationError())
                    return
                }

                outHandle.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.leaveStdout()
                    } else {
                        state.appendStdout(chunk)
                    }
                }

                errHandle.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.leaveStderr()
                    } else {
                        state.appendStderr(chunk)
                    }
                }

                proc.terminationHandler = { _ in
                    state.leaveProcess()
                }

                group.notify(queue: Self.runnerQueue) {
                    state.complete(process: proc)
                }

                let timer = DispatchSource.makeTimerSource(queue: Self.runnerQueue)
                timer.schedule(deadline: .now() + clampedTimeout)
                timer.setEventHandler {
                    state.fail(error: NetworkDiscoveryError.timedOut, terminateProcess: true)
                }
                state.attachTimer(timer)
                timer.resume()

                Self.runnerQueue.async {
                    do {
                        let launched = try state.launchIfNotFinished(proc)
                        if !launched {
                            outHandle.readabilityHandler = nil
                            errHandle.readabilityHandler = nil
                        }
                    } catch {
                        outHandle.readabilityHandler = nil
                        errHandle.readabilityHandler = nil
                        state.fail(
                            error: NetworkDiscoveryError.commandFailed(error.localizedDescription),
                            terminateProcess: false
                        )
                    }
                }
            }
        } onCancel: {
            state.fail(error: CancellationError(), terminateProcess: true)
        }
    }
}

public actor NetworkDiscoveryEngine: NetworkDiscovering {
    private static let monitoredServices: [(serviceType: String, protocolKind: NetworkProtocol)] = [
        ("_smb._tcp", .smb),
        ("_nfs._tcp", .nfs),
        ("_webdav._tcp", .webdav),
        ("_webdavs._tcp", .webdavs),
    ]

    private let commandRunner: NetworkCommandRunning
    private let browserQueue = DispatchQueue(
        label: "com.khogao.MacExplorer.bonjour",
        qos: .userInitiated
    )
    private var browsers: [NWBrowser] = []
    private var hostsByID: [String: DiscoveredNetworkHost] = [:]
    private var onUpdate: (@Sendable ([DiscoveredNetworkHost]) -> Void)?
    private var generation: UInt64 = 0

    public init(commandRunner: NetworkCommandRunning = DefaultNetworkCommandRunner()) {
        self.commandRunner = commandRunner
    }

    public func startDiscovery(onUpdate: @escaping @Sendable ([DiscoveredNetworkHost]) -> Void) async {
        stopBrowsersLocked()
        generation &+= 1
        let activeGen = generation
        self.onUpdate = onUpdate
        hostsByID.removeAll()

        var startedBrowsers: [NWBrowser] = []
        for item in Self.monitoredServices {
            let params = NWParameters()
            params.includePeerToPeer = true
            let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(
                type: item.serviceType,
                domain: "local."
            )
            let browser = NWBrowser(for: descriptor, using: params)
            let serviceType = item.serviceType
            let protocolKind = item.protocolKind
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                Task {
                    await self?.handleBrowseResults(
                        results,
                        serviceType: serviceType,
                        protocolKind: protocolKind,
                        generation: activeGen
                    )
                }
            }
            browser.start(queue: browserQueue)
            startedBrowsers.append(browser)
        }
        self.browsers = startedBrowsers
    }

    public func stopDiscovery() async {
        stopBrowsersLocked()
        generation &+= 1
        hostsByID.removeAll()
        onUpdate = nil
    }

    private func stopBrowsersLocked() {
        for browser in browsers {
            browser.browseResultsChangedHandler = nil
            browser.cancel()
        }
        browsers.removeAll()
    }

    private func handleBrowseResults(
        _ results: Set<NWBrowser.Result>,
        serviceType: String,
        protocolKind: NetworkProtocol,
        generation: UInt64
    ) {
        guard generation == self.generation else { return }

        hostsByID = hostsByID.filter { _, host in host.serviceType != serviceType }
        for result in results {
            guard case let .service(name, type, domain, _) = result.endpoint else { continue }
            var txtPath: String? = nil
            if case let .bonjour(txtRecord) = result.metadata,
               let rawPath = txtRecord.dictionary["path"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawPath.isEmpty {
                txtPath = rawPath
            }
            let host = DiscoveredNetworkHost(
                name: name,
                serviceType: type,
                protocolKind: protocolKind,
                domain: domain,
                resolvedHost: nil,
                port: nil,
                txtPath: txtPath
            )
            hostsByID[host.id] = host
        }

        let sorted = hostsByID.values.sorted { lhs, rhs in
            let nameCmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameCmp != .orderedSame {
                return nameCmp == .orderedAscending
            }
            return lhs.protocolKind.rawValue < rhs.protocolKind.rawValue
        }
        onUpdate?(sorted)
    }

    public func resolveHost(
        _ host: DiscoveredNetworkHost,
        timeoutSeconds: TimeInterval = 3.0
    ) async -> DiscoveredNetworkHost {
        let clampedTimeout = max(0.3, timeoutSeconds)
        let startTime = Date()
        let primary = await probeServiceEndpoint(
            host: host,
            ipv4Only: false,
            timeoutSeconds: clampedTimeout
        )

        if let resolved = primary {
            // Prefer .local or IPv4 over IPv6 link-local when IPv4 is also reachable within remaining time.
            if resolved.isIPv6LinkLocal {
                let elapsed = Date().timeIntervalSince(startTime)
                let remaining = clampedTimeout - elapsed
                if remaining >= 0.4,
                   let ipv4Result = await probeServiceEndpoint(
                       host: host,
                       ipv4Only: true,
                       timeoutSeconds: min(1.0, remaining)
                   ) {
                    var updated = host
                    updated.resolvedHost = ipv4Result.hostString
                    updated.port = ipv4Result.port ?? resolved.port
                    return updated
                }
            }

            var updated = host
            updated.resolvedHost = resolved.hostString
            updated.port = resolved.port
            return updated
        }

        var fallback = host
        fallback.resolvedHost = Self.fallbackLocalHostname(for: host.name)
        return fallback
    }

    private struct ResolvedEndpoint: Sendable {
        let hostString: String
        let port: UInt16?
        let isIPv6LinkLocal: Bool
    }

    private final class ProbeState: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<ResolvedEndpoint?, Never>?
        private var connection: NWConnection?
        private var timer: DispatchSourceTimer?
        private var finished = false
        private var preCancelled = false

        func attach(
            continuation: CheckedContinuation<ResolvedEndpoint?, Never>,
            connection: NWConnection
        ) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if preCancelled {
                return false
            }
            self.continuation = continuation
            self.connection = connection
            return true
        }

        func attachTimer(_ timer: DispatchSourceTimer) {
            lock.lock()
            if finished || preCancelled {
                lock.unlock()
                timer.cancel()
                return
            }
            self.timer = timer
            lock.unlock()
        }

        func finishOnce(with result: ResolvedEndpoint?) {
            lock.lock()
            if result == nil {
                preCancelled = true
            }
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            let cont = continuation
            continuation = nil
            let activeTimer = timer
            timer = nil
            let conn = connection
            connection = nil
            lock.unlock()

            activeTimer?.cancel()
            conn?.stateUpdateHandler = nil
            conn?.cancel()
            cont?.resume(returning: result)
        }
    }

    private func probeServiceEndpoint(
        host: DiscoveredNetworkHost,
        ipv4Only: Bool,
        timeoutSeconds: TimeInterval
    ) async -> ResolvedEndpoint? {
        if Task.isCancelled { return nil }

        let endpoint = NWEndpoint.service(
            name: host.name,
            type: host.serviceType,
            domain: host.domain,
            interface: nil
        )
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        if ipv4Only, let ipOptions = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }

        let state = ProbeState()
        let queue = browserQueue

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let connection = NWConnection(to: endpoint, using: params)
                guard state.attach(continuation: continuation, connection: connection) else {
                    connection.cancel()
                    continuation.resume(returning: nil)
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    state.finishOnce(with: nil)
                }
                state.attachTimer(timer)
                timer.resume()

                connection.stateUpdateHandler = { connState in
                    switch connState {
                    case .ready:
                        let resolved = Self.extractHostPort(from: connection.currentPath?.remoteEndpoint)
                        state.finishOnce(with: resolved)
                    case .failed, .cancelled:
                        state.finishOnce(with: nil)
                    case .waiting(let nwError):
                        if case .posix(let code) = nwError, code == .ECONNREFUSED || code == .ENETDOWN {
                            state.finishOnce(with: nil)
                        }
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            state.finishOnce(with: nil)
        }
    }

    private nonisolated static func extractHostPort(from endpoint: NWEndpoint?) -> ResolvedEndpoint? {
        guard case let .hostPort(nwHost, nwPort) = endpoint else { return nil }
        let portValue: UInt16? = nwPort.rawValue > 0 ? nwPort.rawValue : nil

        switch nwHost {
        case .name(let hostname, _):
            let trimmed = hostname.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !trimmed.isEmpty else { return nil }
            return ResolvedEndpoint(hostString: trimmed, port: portValue, isIPv6LinkLocal: false)

        case .ipv4(let addr):
            return ResolvedEndpoint(hostString: addr.debugDescription, port: portValue, isIPv6LinkLocal: false)

        case .ipv6(let addr):
            let raw = addr.debugDescription
            let escaped = escapeIPv6Zone(raw)
            let bracketed = escaped.hasPrefix("[") ? escaped : "[\(escaped)]"
            return ResolvedEndpoint(
                hostString: bracketed,
                port: portValue,
                isIPv6LinkLocal: addr.isLinkLocal
            )

        @unknown default:
            return nil
        }
    }

    private nonisolated static func escapeIPv6Zone(_ raw: String) -> String {
        guard let pctIdx = raw.firstIndex(of: "%") else { return raw }
        let afterPct = raw[raw.index(after: pctIdx)...]
        if afterPct.hasPrefix("25") {
            return raw
        }
        return "\(raw[..<pctIdx])%25\(afterPct)"
    }

    public nonisolated static func fallbackLocalHostname(for serviceName: String) -> String {
        let trimmed = serviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasSuffix(".local") {
            return trimmed
        }
        var result = ""
        var prevHyphen = false
        for ch in trimmed {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                result.append(ch)
                prevHyphen = false
            } else if ch.isWhitespace || ch == "-" || ch == "_" {
                if !result.isEmpty && !prevHyphen {
                    result.append("-")
                    prevHyphen = true
                }
            }
        }
        let cleaned = result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "\(cleaned.isEmpty ? "nas" : cleaned).local"
    }

    public func listShares(
        protocolKind: NetworkProtocol,
        host: String,
        port: Int?,
        authMode: NetworkAuthMode,
        username: String?,
        password: String?
    ) async throws -> [RemoteShareItem] {
        _ = password // Security invariant: never pass plaintext password in Process.arguments.
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else {
            throw NetworkDiscoveryError.unreachable("Server host cannot be empty.")
        }

        switch protocolKind {
        case .webdav, .webdavs:
            throw NetworkDiscoveryError.unsupportedProtocol

        case .smb:
            let authorityHost = formatHostForSMB(cleanHost, port: port)
            var args = ["view", "-N"]
            switch authMode {
            case .guest:
                args.append("-G")
                args.append("//\(authorityHost)")
            case .registered:
                if let cleanUser = username?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !cleanUser.isEmpty {
                    var allowed = CharacterSet.urlUserAllowed
                    allowed.remove(charactersIn: "@:/\\")
                    let encodedUser = cleanUser.addingPercentEncoding(withAllowedCharacters: allowed) ?? cleanUser
                    args.append("//\(encodedUser)@\(authorityHost)")
                } else {
                    args.append("//\(authorityHost)")
                }
            }

            let result = try await commandRunner.run(
                executable: "/usr/bin/smbutil",
                arguments: args,
                timeoutSeconds: 6.0
            )
            if result.exitCode != 0 {
                throw mapSMBUtilError(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode)
            }
            return Self.parseSMBUtilViewOutput(result.stdout)

        case .nfs:
            let targetHost = stripIPv6Brackets(cleanHost)
            guard !targetHost.isEmpty, !targetHost.hasPrefix("-") else {
                throw NetworkDiscoveryError.commandFailed("Invalid NFS host '\(cleanHost)'")
            }
            let result = try await commandRunner.run(
                executable: "/usr/bin/showmount",
                arguments: ["-e", targetHost],
                timeoutSeconds: 6.0
            )
            if result.exitCode != 0 {
                throw mapShowmountError(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode)
            }
            return Self.parseShowmountOutput(result.stdout)
        }
    }

    private func formatHostForSMB(_ host: String, port: Int?) -> String {
        let baseHost: String
        if host.contains(":") && !host.hasPrefix("[") {
            baseHost = "[\(Self.escapeIPv6Zone(host))]"
        } else {
            baseHost = host
        }
        if let port, port > 0, port != NetworkProtocol.smb.defaultPort {
            return "\(baseHost):\(port)"
        }
        return baseHost
    }

    private func stripIPv6Brackets(_ host: String) -> String {
        var h = host
        if h.hasPrefix("[") && h.hasSuffix("]") && h.count >= 2 {
            h = String(h.dropFirst().dropLast())
        }
        if let pctRange = h.range(of: "%25") {
            h.replaceSubrange(pctRange, with: "%")
        }
        return h
    }

    private func mapSMBUtilError(stdout: String, stderr: String, exitCode: Int32) -> NetworkDiscoveryError {
        let rawDetail = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = (stderr + "\n" + stdout).lowercased()

        if lower.contains("authentication error")
            || lower.contains("status_logon_failure")
            || lower.contains("logon failure")
            || lower.contains("permission denied")
            || lower.contains("authentication failed")
            || lower.contains("no authentication") {
            return .authRequired
        }
        if lower.contains("timed out") {
            return .timedOut
        }
        if lower.contains("no route to host")
            || lower.contains("connection refused")
            || lower.contains("host is down")
            || lower.contains("server connection")
            || lower.contains("could not connect")
            || lower.contains("network is unreachable")
            || lower.contains("unknown host")
            || lower.contains("cannot resolve") {
            return .unreachable(rawDetail)
        }
        return .commandFailed(rawDetail.isEmpty ? "smbutil exited with status \(exitCode)." : rawDetail)
    }

    private func mapShowmountError(stdout: String, stderr: String, exitCode: Int32) -> NetworkDiscoveryError {
        let rawDetail = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = (stderr + "\n" + stdout).lowercased()

        if lower.contains("timed out") {
            return .timedOut
        }
        if lower.contains("can't export")
            || lower.contains("cannot contact")
            || lower.contains("rpc:")
            || lower.contains("unknown host")
            || lower.contains("connection refused")
            || lower.contains("no route to host") {
            return .unreachable(rawDetail)
        }
        return .commandFailed(rawDetail.isEmpty ? "showmount exited with status \(exitCode)." : rawDetail)
    }

    /// Parses `smbutil view` output into `RemoteShareItem` entries.
    /// Keeps `Disk` shares (supporting spaces in share names), skips `IPC`/`Printer`/`Pipe`,
    /// and marks `$`-suffixed names as hidden admin shares.
    public nonisolated static func parseSMBUtilViewOutput(_ output: String) -> [RemoteShareItem] {
        var items: [RemoteShareItem] = []
        var seen = Set<String>()
        var typeColumnOffset: Int? = nil

        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            // Skip separator lines (e.g. "-------------------------------")
            if trimmed.allSatisfy({ $0 == "-" || $0 == "=" }) {
                continue
            }

            // Detect header line: "Share   Type   Comments"
            let lower = trimmed.lowercased()
            if lower.hasPrefix("share") && lower.contains("type") {
                if let range = rawLine.range(of: "Type", options: .caseInsensitive) {
                    typeColumnOffset = rawLine.distance(from: rawLine.startIndex, to: range.lowerBound)
                }
                continue
            }

            // Skip trailing summary line like "5 shares listed"
            if lower.hasSuffix("shares listed") || lower.hasSuffix("share listed") {
                continue
            }

            guard let parsed = parseSMBRow(rawLine, typeColumnOffset: typeColumnOffset) else {
                continue
            }

            let kindLower = parsed.type.lowercased()
            guard kindLower == "disk" else {
                // Skip IPC, Printer, Pipe, Comm, Device
                continue
            }
            guard !parsed.name.isEmpty, seen.insert(parsed.name).inserted else { continue }

            items.append(
                RemoteShareItem(
                    name: parsed.name,
                    kindLabel: "Disk",
                    comment: parsed.comment,
                    isHiddenAdminShare: parsed.name.hasSuffix("$")
                )
            )
        }

        return items
    }

    private nonisolated static func parseSMBRow(
        _ line: String,
        typeColumnOffset: Int?
    ) -> (name: String, type: String, comment: String)? {
        let trimmedEnd = line.replacingOccurrences(
            of: #"\s+$"#,
            with: "",
            options: .regularExpression
        )
        guard !trimmedEnd.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        // Primary: split on 2+ whitespace or tab boundaries so share names with single spaces stay intact.
        let columns = splitByColumnGap(trimmedEnd)
        if columns.count >= 2 {
            let name = columns[0].trimmingCharacters(in: .whitespaces)
            let type = columns[1].trimmingCharacters(in: .whitespaces)
            let comment = columns.count >= 3
                ? columns.dropFirst(2).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                : ""
            if !name.isEmpty && !type.isEmpty {
                return (name, type, comment)
            }
        }

        // Secondary: use fixed header column offset if a long share name left only 1 space before Type.
        if let offset = typeColumnOffset,
           trimmedEnd.count > offset {
            let splitIdx = trimmedEnd.index(trimmedEnd.startIndex, offsetBy: offset)
            let leftPart = String(trimmedEnd[..<splitIdx]).trimmingCharacters(in: .whitespaces)
            let rightPart = String(trimmedEnd[splitIdx...]).trimmingCharacters(in: .whitespaces)
            if !leftPart.isEmpty, let firstSpace = rightPart.firstIndex(where: \.isWhitespace) {
                let typeToken = String(rightPart[..<firstSpace])
                let comment = String(rightPart[firstSpace...]).trimmingCharacters(in: .whitespaces)
                return (leftPart, typeToken, comment)
            } else if !leftPart.isEmpty && !rightPart.isEmpty {
                return (leftPart, rightPart, "")
            }
        }

        // Fallback: match known share type token separated by single whitespace.
        let pattern = #"^(.+?)\s+(Disk|IPC|Printer|Pipe|Comm|Device)(?:\s+(.*))?$"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: trimmedEnd, range: NSRange(trimmedEnd.startIndex..., in: trimmedEnd)),
           let r1 = Range(match.range(at: 1), in: trimmedEnd),
           let r2 = Range(match.range(at: 2), in: trimmedEnd) {
            let name = String(trimmedEnd[r1]).trimmingCharacters(in: .whitespaces)
            let type = String(trimmedEnd[r2]).trimmingCharacters(in: .whitespaces)
            var comment = ""
            if match.range(at: 3).location != NSNotFound,
               let r3 = Range(match.range(at: 3), in: trimmedEnd) {
                comment = String(trimmedEnd[r3]).trimmingCharacters(in: .whitespaces)
            }
            return (name, type, comment)
        }

        return nil
    }

    private nonisolated static func splitByColumnGap(_ line: String) -> [String] {
        var columns: [String] = []
        var current = ""
        var runCount = 0

        for ch in line.trimmingCharacters(in: .whitespaces) {
            if ch == "\t" {
                if !current.isEmpty {
                    columns.append(current)
                    current = ""
                }
                runCount = 0
            } else if ch == " " {
                runCount += 1
                if runCount == 1 {
                    current.append(ch)
                } else if runCount == 2 {
                    if current.hasSuffix(" ") {
                        current.removeLast()
                    }
                    if !current.isEmpty {
                        columns.append(current)
                        current = ""
                    }
                }
            } else {
                runCount = 0
                current.append(ch)
            }
        }
        let trailing = current.trimmingCharacters(in: .whitespaces)
        if !trailing.isEmpty {
            columns.append(trailing)
        }
        return columns
    }

    /// Parses `showmount -e <host>` output into NFS `RemoteShareItem` entries.
    public nonisolated static func parseShowmountOutput(_ output: String) -> [RemoteShareItem] {
        var items: [RemoteShareItem] = []
        var seen = Set<String>()

        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            let lower = trimmed.lowercased()
            if lower.hasPrefix("exports list on") {
                continue
            }

            let columns = splitByColumnGap(trimmed)
            let exportPath: String
            let comment: String

            if columns.count >= 2 {
                exportPath = columns[0].trimmingCharacters(in: .whitespaces)
                comment = columns.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
            } else if let firstSpace = trimmed.firstIndex(where: \.isWhitespace) {
                exportPath = String(trimmed[..<firstSpace])
                comment = String(trimmed[firstSpace...]).trimmingCharacters(in: .whitespaces)
            } else {
                exportPath = trimmed
                comment = ""
            }

            guard exportPath.hasPrefix("/"), seen.insert(exportPath).inserted else {
                continue
            }

            items.append(
                RemoteShareItem(
                    name: exportPath,
                    kindLabel: "NFS Export",
                    comment: comment,
                    isHiddenAdminShare: false
                )
            )
        }

        return items
    }
}
