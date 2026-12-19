import Foundation
import AppKit
import Testing
@testable import MacExplorer

// MARK: - Hermetic Test Mocks

private final class MockNetworkCommandRunner: NetworkCommandRunning, @unchecked Sendable {
    struct Call: Sendable {
        let executable: String
        let arguments: [String]
        let timeoutSeconds: TimeInterval
    }

    private let lock = NSLock()
    private var recordedCalls: [Call] = []
    private let handler: @Sendable (String, [String], TimeInterval) async throws -> (exitCode: Int32, stdout: String, stderr: String)

    init(
        handler: @escaping @Sendable (String, [String], TimeInterval) async throws -> (exitCode: Int32, stdout: String, stderr: String)
    ) {
        self.handler = handler
    }

    var calls: [Call] {
        lock.withLock { recordedCalls }
    }

    func run(
        executable: String,
        arguments: [String],
        timeoutSeconds: TimeInterval
    ) async throws -> (exitCode: Int32, stdout: String, stderr: String) {
        lock.withLock {
            recordedCalls.append(Call(executable: executable, arguments: arguments, timeoutSeconds: timeoutSeconds))
        }
        return try await handler(executable, arguments, timeoutSeconds)
    }
}

private actor MockNetworkDiscoverer: NetworkDiscovering {
    var hostsToEmit: [DiscoveredNetworkHost] = []
    var sharesResult: Result<[RemoteShareItem], Error> = .success([])
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var lifecycleEvents: [String] = []
    private let startDelayNanoseconds: UInt64
    private let stopDelayNanoseconds: UInt64

    init(
        hostsToEmit: [DiscoveredNetworkHost] = [],
        sharesResult: Result<[RemoteShareItem], Error> = .success([]),
        startDelayNanoseconds: UInt64 = 0,
        stopDelayNanoseconds: UInt64 = 0
    ) {
        self.hostsToEmit = hostsToEmit
        self.sharesResult = sharesResult
        self.startDelayNanoseconds = startDelayNanoseconds
        self.stopDelayNanoseconds = stopDelayNanoseconds
    }

    func startDiscovery(onUpdate: @escaping @Sendable ([DiscoveredNetworkHost]) -> Void) async {
        startCount += 1
        lifecycleEvents.append("start")
        if startDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: startDelayNanoseconds)
        }
        onUpdate(hostsToEmit)
    }

    func stopDiscovery() async {
        stopCount += 1
        lifecycleEvents.append("stop")
        if stopDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: stopDelayNanoseconds)
        }
    }

    func resolveHost(_ host: DiscoveredNetworkHost, timeoutSeconds: TimeInterval) async -> DiscoveredNetworkHost {
        var resolved = host
        if resolved.resolvedHost == nil {
            resolved.resolvedHost = "\(host.name).local"
        }
        return resolved
    }

    func listShares(
        protocolKind: NetworkProtocol,
        host: String,
        port: Int?,
        authMode: NetworkAuthMode,
        username: String?,
        password: String?
    ) async throws -> [RemoteShareItem] {
        try sharesResult.get()
    }
}

private final class MockNetworkMounter: NetworkMounting, @unchecked Sendable {
    struct MountCall: Sendable {
        let address: String
        let authMode: NetworkAuthMode
        let username: String?
        let password: String?
        let allowSystemAuthUI: Bool
    }

    private let lock = NSLock()
    private var recordedMounts: [MountCall] = []
    private var recordedUnmounts: [URL] = []
    private let mountHandler: @Sendable (MountCall) async throws -> URL
    private let unmountHandler: @Sendable (URL) async throws -> Void

    init(
        mountHandler: @escaping @Sendable (MountCall) async throws -> URL,
        unmountHandler: @escaping @Sendable (URL) async throws -> Void = { _ in }
    ) {
        self.mountHandler = mountHandler
        self.unmountHandler = unmountHandler
    }

    var mountCalls: [MountCall] {
        lock.withLock { recordedMounts }
    }

    var unmountCalls: [URL] {
        lock.withLock { recordedUnmounts }
    }

    func mount(
        address: String,
        authMode: NetworkAuthMode,
        username: String?,
        password: String?,
        allowSystemAuthUI: Bool,
        timeoutSeconds: TimeInterval
    ) async throws -> URL {
        let call = MountCall(
            address: address,
            authMode: authMode,
            username: username,
            password: password,
            allowSystemAuthUI: allowSystemAuthUI
        )
        lock.withLock {
            recordedMounts.append(call)
        }
        return try await mountHandler(call)
    }

    func unmount(mountPoint: URL) async throws {
        lock.withLock {
            recordedUnmounts.append(mountPoint)
        }
        try await unmountHandler(mountPoint)
    }
}

private func makeTempDirectory(prefix: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        .standardizedFileURL
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// MARK: - 1. Multi-Protocol URL Normalization Tests

@Test func multiProtocolNormalizationCoversSMBNFSWebDAVAndSpaces() throws {
    struct Case {
        let raw: String
        let defaultProtocol: NetworkProtocol
        let expectedProto: NetworkProtocol
        let expectedHost: String
        let expectedPort: Int?
        let expectedPath: String
        let expectedCanonical: String
    }

    let cases: [Case] = [
        Case(
            raw: "smb://nas.local/Media",
            defaultProtocol: .smb,
            expectedProto: .smb,
            expectedHost: "nas.local",
            expectedPort: nil,
            expectedPath: "/Media",
            expectedCanonical: "smb://nas.local/Media"
        ),
        Case(
            raw: #"\\192.168.1.10\My Share\"#,
            defaultProtocol: .smb,
            expectedProto: .smb,
            expectedHost: "192.168.1.10",
            expectedPort: nil,
            expectedPath: "/My Share",
            expectedCanonical: "smb://192.168.1.10/My%20Share"
        ),
        Case(
            raw: "//fileserver/Projects/2026",
            defaultProtocol: .smb,
            expectedProto: .smb,
            expectedHost: "fileserver",
            expectedPort: nil,
            expectedPath: "/Projects/2026",
            expectedCanonical: "smb://fileserver/Projects/2026"
        ),
        Case(
            raw: "nfs://nas.lan/volume1/data",
            defaultProtocol: .smb,
            expectedProto: .nfs,
            expectedHost: "nas.lan",
            expectedPort: nil,
            expectedPath: "/volume1/data",
            expectedCanonical: "nfs://nas.lan/volume1/data"
        ),
        Case(
            raw: "10.0.0.20:/volume1/backup",
            defaultProtocol: .smb,
            expectedProto: .nfs,
            expectedHost: "10.0.0.20",
            expectedPort: nil,
            expectedPath: "/volume1/backup",
            expectedCanonical: "nfs://10.0.0.20/volume1/backup"
        ),
        Case(
            raw: "webdav://cloud.local:8080/dav",
            defaultProtocol: .smb,
            expectedProto: .webdav,
            expectedHost: "cloud.local",
            expectedPort: 8080,
            expectedPath: "/dav",
            expectedCanonical: "http://cloud.local:8080/dav"
        ),
        Case(
            raw: "http://dav.example.com/files",
            defaultProtocol: .smb,
            expectedProto: .webdav,
            expectedHost: "dav.example.com",
            expectedPort: nil,
            expectedPath: "/files",
            expectedCanonical: "http://dav.example.com/files"
        ),
        Case(
            raw: "webdavs://secure.local/dav",
            defaultProtocol: .smb,
            expectedProto: .webdavs,
            expectedHost: "secure.local",
            expectedPort: nil,
            expectedPath: "/dav",
            expectedCanonical: "https://secure.local/dav"
        ),
        Case(
            raw: "https://secure.local:8443/dav",
            defaultProtocol: .smb,
            expectedProto: .webdavs,
            expectedHost: "secure.local",
            expectedPort: 8443,
            expectedPath: "/dav",
            expectedCanonical: "https://secure.local:8443/dav"
        ),
    ]

    for c in cases {
        let norm = try normalizeNetworkAddress(c.raw, defaultProtocol: c.defaultProtocol, allowServerOnly: false).get()
        #expect(norm.protocolKind == c.expectedProto)
        #expect(norm.host == c.expectedHost)
        #expect(norm.port == c.expectedPort)
        #expect(norm.path == c.expectedPath)
        #expect(norm.canonicalURL == c.expectedCanonical)
    }
}

@Test func normalizationEscapesIPv6ZoneAndStripsEmbeddedPasswords() throws {
    let ipv6 = try normalizeNetworkAddress("smb://[fe80::1%en0]/Media", allowServerOnly: false).get()
    #expect(ipv6.host == "[fe80::1%25en0]")
    #expect(ipv6.canonicalURL == "smb://[fe80::1%25en0]/Media")

    let ipv6WithPort = try normalizeNetworkAddress("smb://[fe80::1%25en0]:4445/Media", allowServerOnly: false).get()
    #expect(ipv6WithPort.host == "[fe80::1%25en0]")
    #expect(ipv6WithPort.port == 4445)
    #expect(ipv6WithPort.canonicalURL == "smb://[fe80::1%25en0]:4445/Media")

    let creds = try normalizeNetworkAddress("smb://WORKGROUP;alice:s3cr3tPass@192.168.1.50/Docs", allowServerOnly: false).get()
    #expect(creds.extractedUsername == "alice")
    #expect(creds.canonicalURL == "smb://192.168.1.50/Docs")
    #expect(!creds.canonicalURL.contains("s3cr3tPass"))
    #expect(!creds.canonicalURL.contains("alice"))

    let webdavCreds = try normalizeNetworkAddress("webdavs://bob:hunter2@nas.lan:8443/webdav", allowServerOnly: false).get()
    #expect(webdavCreds.protocolKind == .webdavs)
    #expect(webdavCreds.extractedUsername == "bob")
    #expect(webdavCreds.canonicalURL == "https://nas.lan:8443/webdav")
    #expect(!webdavCreds.canonicalURL.contains("hunter2"))
}

@Test func normalizationRejectsInvalidPortsTraversalForbiddenCharsAndRespectsAllowServerOnly() throws {
    let invalidInputs: [String] = [
        "",
        "   ",
        "smb://nas:0/Share",
        "smb://nas:70000/Share",
        "smb://nas:abc/Share",
        "smb://nas/Share\nEvil",
        "smb://nas/Share*Bad",
        "smb://nas/Share?Bad",
        "smb://nas/Share\"Bad",
        "smb://nas/Share<Bad>",
        "smb://nas/Share|Bad",
        "smb://nas/./Share",
        "smb://nas/Share/../Secret",
        "smb://nas/%2e%2e/Secret",
        "ftp://nas/Share",
    ]

    for bad in invalidInputs {
        let res = normalizeNetworkAddress(bad, defaultProtocol: .smb, allowServerOnly: true)
        if case .success(let val) = res {
            Issue.record("Expected failure for '\(bad)', got \(val.canonicalURL)")
        }
    }

    // SMB and NFS require share/export when allowServerOnly == false, but succeed when allowServerOnly == true
    if case .success = normalizeNetworkAddress("smb://192.168.1.10", allowServerOnly: false) {
        Issue.record("SMB server-only must fail when allowServerOnly == false")
    }
    if case .success = normalizeNetworkAddress("nfs://192.168.1.10", allowServerOnly: false) {
        Issue.record("NFS server-only must fail when allowServerOnly == false")
    }

    let smbServer = try normalizeNetworkAddress("smb://192.168.1.10", allowServerOnly: true).get()
    #expect(smbServer.host == "192.168.1.10")
    #expect(smbServer.path.isEmpty)

    let nfsServer = try normalizeNetworkAddress("nfs://192.168.1.10", allowServerOnly: true).get()
    #expect(nfsServer.host == "192.168.1.10")
    #expect(nfsServer.path.isEmpty)

    // WebDAV / WebDAVS allow root server URL even with allowServerOnly == false
    let davRoot = try normalizeNetworkAddress("webdavs://nas.local", allowServerOnly: false).get()
    #expect(davRoot.canonicalURL == "https://nas.local")
    #expect(davRoot.path.isEmpty)
}

// MARK: - 2. UserStore NAS CRUD & Migration Tests

@Test func userStoreMigratesLegacyNetworkTSVAndPersistsCRUD() throws {
    let configDir = try makeTempDirectory(prefix: "mx-nas-store")
    defer { try? FileManager.default.removeItem(at: configDir) }

    let tsvURL = configDir.appendingPathComponent("network.tsv")
    let tsvContent = """
    Office SMB\tsmb://192.168.1.20/Shared
    Synology NFS\tnfs://nas.local/volume1/media
    MalformedLineWithoutTab

    """
    try tsvContent.write(to: tsvURL, atomically: true, encoding: .utf8)

    let store = UserStore(configDir: configDir)
    #expect(store.networkLocations.count == 2)
    #expect(store.networkLocations[0].protocolKind == .smb)
    #expect(store.networkLocations[0].address == "smb://192.168.1.20/Shared")
    #expect(store.networkLocations[1].protocolKind == .nfs)
    #expect(store.networkLocations[1].address == "nfs://nas.local/volume1/media")

    let jsonURL = configDir.appendingPathComponent("network_locations.json")
    #expect(FileManager.default.fileExists(atPath: jsonURL.path))

    // Remove legacy TSV and verify JSON migration persists independently
    try FileManager.default.removeItem(at: tsvURL)
    let reloaded = UserStore(configDir: configDir)
    #expect(reloaded.networkLocations.count == 2)

    // Add WebDAVS location, update it, and remove by id & address
    let dav = NetworkLocation(
        label: "Cloud DAV",
        protocolKind: .webdavs,
        address: "webdavs://dav.example.com/root",
        authMode: .registered,
        username: "phile"
    )
    try reloaded.addNetworkLocation(dav)
    #expect(reloaded.networkLocations.count == 3)
    #expect(reloaded.networkLocations.last?.address == "https://dav.example.com/root")

    let updatedDav = NetworkLocation(
        id: dav.id,
        label: "Cloud DAV Renamed",
        protocolKind: .webdavs,
        address: "https://dav.example.com/docs",
        authMode: .registered,
        username: "phile2"
    )
    try reloaded.updateNetworkLocation(updatedDav)
    #expect(reloaded.networkLocations.first(where: { $0.id == dav.id })?.label == "Cloud DAV Renamed")
    #expect(reloaded.networkLocations.first(where: { $0.id == dav.id })?.address == "https://dav.example.com/docs")

    try reloaded.removeNetworkLocation(id: dav.id)
    #expect(reloaded.networkLocations.count == 2)

    try reloaded.removeNetworkLocation(address: "smb://192.168.1.20/Shared")
    #expect(reloaded.networkLocations.count == 1)

    let afterDelete = UserStore(configDir: configDir)
    #expect(afterDelete.networkLocations.count == 1)
    #expect(afterDelete.networkLocations.first?.protocolKind == .nfs)
}

@Test func userStoreDeduplicatesCanonicalAddressPreservingIDAndRejectsDuplicateUpdate() throws {
    let configDir = try makeTempDirectory(prefix: "mx-nas-dedup")
    defer { try? FileManager.default.removeItem(at: configDir) }

    let store = UserStore(configDir: configDir)
    let originalID = UUID()
    try store.addNetworkLocation(
        NetworkLocation(
            id: originalID,
            label: "Media One",
            protocolKind: .smb,
            address: "smb://nas.local/Media",
            authMode: .guest,
            username: nil
        )
    )

    // Adding a duplicate address with different case and a new UUID must preserve originalID
    try store.addNetworkLocation(
        NetworkLocation(
            id: UUID(),
            label: "Media Updated",
            protocolKind: .smb,
            address: "SMB://NAS.LOCAL/Media/",
            authMode: .registered,
            username: "alice"
        )
    )
    #expect(store.networkLocations.count == 1)
    #expect(store.networkLocations[0].id == originalID)
    #expect(store.networkLocations[0].label == "Media Updated")
    #expect(store.networkLocations[0].authMode == .registered)
    #expect(store.networkLocations[0].username == "alice")

    // Add a second distinct location, then try updating it to collide with the first
    let secondID = UUID()
    try store.addNetworkLocation(
        NetworkLocation(
            id: secondID,
            label: "Backup",
            protocolKind: .smb,
            address: "smb://nas.local/Backup",
            authMode: .guest
        )
    )
    #expect(store.networkLocations.count == 2)

    do {
        try store.updateNetworkLocation(
            NetworkLocation(
                id: secondID,
                label: "Collision",
                protocolKind: .smb,
                address: "smb://NAS.LOCAL/Media",
                authMode: .guest
            )
        )
        Issue.record("Expected updateNetworkLocation to reject duplicate canonical address owned by another id")
    } catch {
        #expect(error.localizedDescription.localizedCaseInsensitiveContains("already exists"))
    }
    #expect(store.networkLocations.first(where: { $0.id == secondID })?.address == "smb://nas.local/Backup")
}

// MARK: - 3. Credential Store Tests

@Test func inMemoryCredentialStoreRoundtripAndIsolation() {
    let store = InMemoryNetworkCredentialStore()
    let id1 = UUID()
    let id2 = UUID()

    #expect(store.loadPassword(for: id1, account: "alice") == nil)
    #expect(store.savePassword("secret-1", for: id1, account: "alice"))
    #expect(store.savePassword("secret-2", for: id2, account: "alice"))
    #expect(store.loadPassword(for: id1, account: "alice") == "secret-1")
    #expect(store.loadPassword(for: id2, account: "alice") == "secret-2")
    #expect(store.loadPassword(for: id1, account: "bob") == nil)

    // Overwrite and empty-password delete
    #expect(store.savePassword("updated-secret", for: id1, account: "alice"))
    #expect(store.loadPassword(for: id1, account: "alice") == "updated-secret")

    #expect(store.savePassword("", for: id1, account: "alice"))
    #expect(store.loadPassword(for: id1, account: "alice") == nil)

    store.deletePassword(for: id2, account: "alice")
    #expect(store.loadPassword(for: id2, account: "alice") == nil)
}

// MARK: - 4. Share Enumeration Parsers & Mock NetworkCommandRunning

@Test func parseSMBUtilViewOutputHandlesSpacesHiddenSharesAndSkipsNonDisk() {
    let sample = """
    Share                                           Type       Comments
    -----------------------------------------------------------------------------------------------
    Media                                           Disk       Movies and Photos
    Time Machine Backups                            Disk       macOS backups
    IPC$                                            IPC        Remote IPC
    LaserJet                                        Printer    Office Printer
    NamedPipe                                       Pipe
    ADMIN$                                          Disk       Remote Admin
    5 shares listed
    """

    let items = NetworkDiscoveryEngine.parseSMBUtilViewOutput(sample)
    #expect(items.count == 3)
    #expect(items.map(\.name) == ["Media", "Time Machine Backups", "ADMIN$"])
    #expect(items[0].kindLabel == "Disk")
    #expect(items[0].comment == "Movies and Photos")
    #expect(items[0].isHiddenAdminShare == false)
    #expect(items[1].isHiddenAdminShare == false)
    #expect(items[2].isHiddenAdminShare == true)
}

@Test func parseShowmountOutputExtractsNFSExports() {
    let sample = """
    Exports list on nas.local:
    /volume1/media                      192.168.1.0/24
    /volume2/public                     Everyone
    /export/archive
    """

    let items = NetworkDiscoveryEngine.parseShowmountOutput(sample)
    #expect(items.count == 3)
    #expect(items.map(\.name) == ["/volume1/media", "/volume2/public", "/export/archive"])
    #expect(items.allSatisfy { $0.kindLabel == "NFS Export" })
    #expect(items[0].comment == "192.168.1.0/24")
    #expect(items[2].comment == "")
}

@Test func discoveryListSharesUsesExpectedCommandsAndNeverExposesPasswordInArgv() async throws {
    let smbOut = """
    Share   Type   Comments
    -----------------------
    Photos  Disk   Family photos
    """

    // 4a. SMB Guest
    let guestRunner = MockNetworkCommandRunner { _, _, _ in (0, smbOut, "") }
    let guestEngine = NetworkDiscoveryEngine(commandRunner: guestRunner)
    let guestShares = try await guestEngine.listShares(
        protocolKind: .smb,
        host: "nas.local",
        port: nil,
        authMode: .guest,
        username: nil,
        password: nil
    )
    #expect(guestShares.map(\.name) == ["Photos"])
    #expect(guestRunner.calls.first?.executable == "/usr/bin/smbutil")
    #expect(guestRunner.calls.first?.arguments == ["view", "-N", "-G", "//nas.local"])

    // 4b. SMB Registered — verify username passed and password NEVER in arguments
    let secret = "SuperSecretPassword_99!"
    let regRunner = MockNetworkCommandRunner { _, _, _ in (0, smbOut, "") }
    let regEngine = NetworkDiscoveryEngine(commandRunner: regRunner)
    _ = try await regEngine.listShares(
        protocolKind: .smb,
        host: "nas.local",
        port: nil,
        authMode: .registered,
        username: "alice",
        password: secret
    )
    let regArgs = regRunner.calls.first?.arguments ?? []
    #expect(regArgs == ["view", "-N", "//alice@nas.local"])
    #expect(!regArgs.joined(separator: " ").contains(secret))

    // 4c. Auth required error mapping
    let authRunner = MockNetworkCommandRunner { _, _, _ in
        (1, "", "smbutil: server rejected the connection: Authentication error")
    }
    do {
        _ = try await NetworkDiscoveryEngine(commandRunner: authRunner).listShares(
            protocolKind: .smb,
            host: "nas.local",
            port: nil,
            authMode: .registered,
            username: "alice",
            password: secret
        )
        Issue.record("Expected authRequired error")
    } catch let err as NetworkDiscoveryError {
        #expect(err == .authRequired)
    }

    // 4d. Timed out error mapping
    let timeoutRunner = MockNetworkCommandRunner { _, _, _ in
        throw NetworkDiscoveryError.timedOut
    }
    do {
        _ = try await NetworkDiscoveryEngine(commandRunner: timeoutRunner).listShares(
            protocolKind: .smb,
            host: "nas.local",
            port: nil,
            authMode: .guest,
            username: nil,
            password: nil
        )
        Issue.record("Expected timedOut error")
    } catch let err as NetworkDiscoveryError {
        #expect(err == .timedOut)
    }

    // 4e. NFS via showmount -e
    let nfsRunner = MockNetworkCommandRunner { _, _, _ in
        (0, "Exports list on 10.0.0.5:\n/volume1/video  Everyone\n", "")
    }
    let nfsShares = try await NetworkDiscoveryEngine(commandRunner: nfsRunner).listShares(
        protocolKind: .nfs,
        host: "10.0.0.5",
        port: nil,
        authMode: .guest,
        username: nil,
        password: nil
    )
    #expect(nfsShares.map(\.name) == ["/volume1/video"])
    #expect(nfsRunner.calls.first?.executable == "/usr/bin/showmount")
    #expect(nfsRunner.calls.first?.arguments == ["-e", "10.0.0.5"])

    // 4f. WebDAV / WebDAVS unsupportedProtocol without running command
    let unusedRunner = MockNetworkCommandRunner { _, _, _ in (0, "", "") }
    for proto in [NetworkProtocol.webdav, .webdavs] {
        do {
            _ = try await NetworkDiscoveryEngine(commandRunner: unusedRunner).listShares(
                protocolKind: proto,
                host: "dav.local",
                port: nil,
                authMode: .guest,
                username: nil,
                password: nil
            )
            Issue.record("Expected unsupportedProtocol for \(proto)")
        } catch let err as NetworkDiscoveryError {
            #expect(err == .unsupportedProtocol)
        }
    }
    #expect(unusedRunner.calls.isEmpty)
}

// MARK: - 5. Volume Matching, Containment & ViewModel Integration Tests

@Test func networkLocationMatcherHandlesProtocolsUnicodeAndRejectsCrossHostFalsePositives() {
    let nfdShare = "Dự Án".decomposedStringWithCanonicalMapping
    let nfcShare = "Dự Án".precomposedStringWithCanonicalMapping

    let smbDrive = DriveInfo(
        name: "Dự Án",
        root: URL(fileURLWithPath: "/Volumes/DuAn"),
        formatName: "SMB",
        totalBytes: 1_000_000,
        freeBytes: 500_000,
        isNetwork: true,
        isRemovable: false,
        deviceNode: "//alice@nas-a.local/Media",
        remoteURL: "smb://alice@nas-a/D%E1%BB%B1%20%C3%81n"
    )
    let otherHostDrive = DriveInfo(
        name: "Media",
        root: URL(fileURLWithPath: "/Volumes/Media"),
        formatName: "SMB",
        totalBytes: 1_000_000,
        freeBytes: 500_000,
        isNetwork: true,
        isRemovable: false,
        remoteURL: "smb://nas-b.local/Media"
    )
    let nfsDrive = DriveInfo(
        name: "data",
        root: URL(fileURLWithPath: "/Volumes/data"),
        formatName: "NFS",
        totalBytes: 1_000_000,
        freeBytes: 500_000,
        isNetwork: true,
        isRemovable: false,
        deviceNode: "192.168.1.30:/volume1/data",
        remoteURL: nil
    )
    let davDrive = DriveInfo(
        name: "dav",
        root: URL(fileURLWithPath: "/Volumes/dav"),
        formatName: "WebDAV",
        totalBytes: 1_000_000,
        freeBytes: 500_000,
        isNetwork: true,
        isRemovable: false,
        remoteURL: "https://user@cloud.example.com/dav"
    )

    let allDrives = [smbDrive, otherHostDrive, nfsDrive, davDrive]

    // SMB matches .local optional suffix + NFC/NFD + percent-decoded path + ignores user@
    let smbLoc = NetworkLocation(
        label: "Projects",
        protocolKind: .smb,
        address: "smb://nas-a.local/\(nfdShare)",
        authMode: .registered,
        username: "alice"
    )
    #expect(NetworkLocationMatcher.mountedDrive(for: smbLoc, in: allDrives)?.root == smbDrive.root)

    // Cross-host same-share rejection: nas-a.local/Media must NOT match nas-b.local/Media
    let crossHostLoc = NetworkLocation(
        label: "Media A",
        protocolKind: .smb,
        address: "smb://nas-a.local/Media",
        authMode: .guest
    )
    #expect(NetworkLocationMatcher.mountedDrive(for: crossHostLoc, in: allDrives) == nil)

    // NFS deviceNode fallback match
    let nfsLoc = NetworkLocation(
        label: "NFS Data",
        protocolKind: .nfs,
        address: "nfs://192.168.1.30/volume1/data",
        authMode: .guest
    )
    #expect(NetworkLocationMatcher.mountedDrive(for: nfsLoc, in: allDrives)?.root == nfsDrive.root)

    // WebDAVS match ignoring user@
    let davLoc = NetworkLocation(
        label: "Cloud",
        protocolKind: .webdavs,
        address: "https://cloud.example.com/dav",
        authMode: .registered,
        username: "user"
    )
    #expect(NetworkLocationMatcher.mountedDrive(for: davLoc, in: allDrives)?.root == davDrive.root)

    // Boundary-safe path containment (NFC vs NFD safe)
    let volRoot = URL(fileURLWithPath: "/Volumes/\(nfcShare)")
    #expect(NetworkLocationMatcher.isPath(URL(fileURLWithPath: "/Volumes/\(nfdShare)"), insideVolume: volRoot))
    #expect(NetworkLocationMatcher.isPath(URL(fileURLWithPath: "/Volumes/\(nfdShare)/Sub/File.txt"), insideVolume: volRoot))
    #expect(!NetworkLocationMatcher.isPath(URL(fileURLWithPath: "/Volumes/\(nfdShare) 2"), insideVolume: volRoot))
    #expect(!NetworkLocationMatcher.isPath(URL(fileURLWithPath: "/Volumes/\(nfdShare)2/Sub"), insideVolume: volRoot))
}

@MainActor
@Test func viewModelConnectSavesCredentialsMountsNavigatesAndDisconnectResetsMultipleTabsAndSecondaryPane() async throws {
    let root = try makeTempDirectory(prefix: "mx-vm-nas")
    defer { try? FileManager.default.removeItem(at: root) }

    let configDir = root.appendingPathComponent("config", isDirectory: true)
    let initialDir = root.appendingPathComponent("initial", isDirectory: true)
    let unrelatedDir = root.appendingPathComponent("unrelated", isDirectory: true)
    let mountDir = root.appendingPathComponent("mounted-share", isDirectory: true)
    let mountSubDir = mountDir.appendingPathComponent("Subfolder", isDirectory: true)
    try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: initialDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: mountSubDir, withIntermediateDirectories: true)

    let credStore = InMemoryNetworkCredentialStore()
    let discoverer = MockNetworkDiscoverer()
    let mounter = MockNetworkMounter { _ in mountDir }
    let store = UserStore(configDir: configDir)

    let vm = ExplorerViewModel(
        initialDir: initialDir,
        userStore: store,
        networkDiscoverer: discoverer,
        networkMounter: mounter,
        networkCredentialStore: credStore
    )

    let secretPassword = "MyTopSecretNASPassword!42"
    vm.openAddNASModal()
    vm.nasModalProtocol = .smb
    vm.nasModalAddress = "smb://192.168.1.99/Media"
    vm.nasModalLabel = "Home Media"
    vm.nasModalAuthMode = .registered
    vm.nasModalUsername = "phile"
    vm.nasModalPassword = secretPassword
    vm.nasModalSavePassword = true

    await vm.performCommitConnectNAS(connectAfterSave: true)

    // 1. Saved location, Keychain store populated, JSON file NEVER contains password
    #expect(vm.networkLocations.count == 1)
    let savedLoc = try #require(vm.networkLocations.first)
    #expect(savedLoc.address == "smb://192.168.1.99/Media")
    #expect(credStore.loadPassword(for: savedLoc.id, account: "phile") == secretPassword)
    let jsonText = try String(contentsOf: configDir.appendingPathComponent("network_locations.json"), encoding: .utf8)
    #expect(!jsonText.contains(secretPassword))

    // 2. Mounted & auto-navigated into mountDir
    #expect(mounter.mountCalls.count == 1)
    #expect(vm.connectNASModalOpen == false)
    #expect(vm.nasModalError == nil)
    #expect(vm.mountedDrive(for: savedLoc) != nil)
    #expect(vm.currentTab?.currentDir.path == mountDir.path)

    // 3. Open a second tab inside mountSubDir, a third tab in unrelatedDir, and Dual-Pane secondaryDir in mountSubDir
    vm.openNewTab(dir: mountSubDir)
    vm.openNewTab(dir: unrelatedDir)
    vm.secondaryDir = mountSubDir
    #expect(vm.tabs.count == 3)

    // 4. Disconnect resets tabs inside mountDir AND secondaryDir back to Home, preserving unrelated tab
    await vm.performDisconnectNetworkLocation(savedLoc)
    let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    #expect(mounter.unmountCalls.map(\.path) == [mountDir.path])
    #expect(vm.mountedDrive(for: savedLoc) == nil)
    #expect(vm.tabs[0].currentDir.path == home.path)
    #expect(vm.tabs[1].currentDir.path == home.path)
    #expect(vm.tabs[2].currentDir.path == unrelatedDir.path)
    #expect(vm.secondaryDir.path == home.path)

    // 5. Reconnect via saved location and test ejectDrive resets tabs as well
    await vm.performConnectOrOpenSavedNAS(savedLoc)
    #expect(mounter.mountCalls.count == 2)
    #expect(mounter.mountCalls[1].password == secretPassword)
    let mountedDrive = try #require(vm.mountedDrive(for: savedLoc))
    vm.selectTab(index: 0)
    vm.navigate(to: mountSubDir)
    vm.secondaryDir = mountDir

    await vm.performEjectDrive(mountedDrive)
    #expect(mounter.unmountCalls.count == 2)
    #expect(vm.tabs[0].currentDir == home)
    #expect(vm.secondaryDir == home)
}

@MainActor
@Test func viewModelSurfacesMountFailureAndTimeoutErrorsWithoutCrashing() async throws {
    let root = try makeTempDirectory(prefix: "mx-vm-nas-err")
    defer { try? FileManager.default.removeItem(at: root) }

    let mounter = MockNetworkMounter { call in
        if call.address.contains("timeout") {
            throw NetworkMountError.timedOut
        }
        throw NetworkMountError.authFailed("Invalid credentials")
    }
    let vm = ExplorerViewModel(
        initialDir: root,
        userStore: UserStore(configDir: root.appendingPathComponent("cfg")),
        networkDiscoverer: MockNetworkDiscoverer(),
        networkMounter: mounter,
        networkCredentialStore: InMemoryNetworkCredentialStore()
    )

    // Modal failure sets nasModalError and keeps modal open
    vm.openAddNASModal()
    vm.nasModalAddress = "smb://timeout-nas/Media"
    vm.nasModalAuthMode = .guest
    await vm.performCommitConnectNAS(connectAfterSave: true)

    #expect(vm.connectNASModalOpen == true)
    #expect(vm.nasIsConnecting == false)
    #expect(vm.nasModalError == NetworkMountError.timedOut.errorDescription)

    // Saved location failure sets error toast
    let saved = NetworkLocation(
        label: "Auth Fail",
        protocolKind: .smb,
        address: "smb://bad-auth/Share",
        authMode: .registered,
        username: "alice"
    )
    await vm.performConnectOrOpenSavedNAS(saved)
    #expect(vm.toast?.isError == true)
    #expect(vm.toast?.text.contains("Invalid credentials") == true)
}

@MainActor
@Test func addressBarRoutesMultiProtocolNetworkURLsThroughMounter() async throws {
    let root = try makeTempDirectory(prefix: "mx-vm-addr")
    defer { try? FileManager.default.removeItem(at: root) }

    let smbMount = root.appendingPathComponent("smb-vol", isDirectory: true)
    let nfsMount = root.appendingPathComponent("nfs-vol", isDirectory: true)
    let davMount = root.appendingPathComponent("dav-vol", isDirectory: true)
    for dir in [smbMount, nfsMount, davMount] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    let mounter = MockNetworkMounter { call in
        if call.address.hasPrefix("smb://") { return smbMount }
        if call.address.hasPrefix("nfs://") { return nfsMount }
        return davMount
    }

    let vm = ExplorerViewModel(
        initialDir: root,
        userStore: UserStore(configDir: root.appendingPathComponent("cfg")),
        networkDiscoverer: MockNetworkDiscoverer(),
        networkMounter: mounter,
        networkCredentialStore: InMemoryNetworkCredentialStore()
    )

    // Test synchronous commitAddressBar() entry point for SMB
    vm.addressDraft = "smb://nas.local/Media"
    vm.commitAddressBar()
    for _ in 0..<100 {
        if vm.currentTab?.currentDir.path == smbMount.path { break }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    #expect(vm.currentTab?.currentDir.path == smbMount.path)

    // Test NFS and WebDAVS via performAddressBarNetworkMount
    await vm.performAddressBarNetworkMount("nfs://10.0.0.5/volume1/data")
    #expect(vm.currentTab?.currentDir.path == nfsMount.path)

    await vm.performAddressBarNetworkMount("webdavs://cloud.example.com/dav")
    #expect(vm.currentTab?.currentDir.path == davMount.path)

    #expect(mounter.mountCalls.map(\.address) == [
        "smb://nas.local/Media",
        "nfs://10.0.0.5/volume1/data",
        "https://cloud.example.com/dav",
    ])
}

// MARK: - 6. Remote Stability (R4) Tests

@Test func remoteVolumeGuardTimesOutWithoutBlockingConcurrentFileSystemWorker() async throws {
    let localDir = try makeTempDirectory(prefix: "mx-r4-local")
    defer { try? FileManager.default.removeItem(at: localDir) }
    try Data("hello".utf8).write(to: localDir.appendingPathComponent("sample.txt"))

    let worker = FileSystemWorker()

    // Start a blocking off-pool task with 0.5s timeout while closure stalls for 0.9s
    let blockedTask = Task {
        do {
            _ = try await RemoteVolumeGuard.runOffPool(timeoutSeconds: 0.5) {
                Thread.sleep(forTimeInterval: 0.9)
                return 42
            }
            Issue.record("Expected RemoteVolumeError.timedOut")
        } catch let err as RemoteVolumeError {
            #expect(err == .timedOut)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    // Wait briefly so the blocking closure is actively running on remoteIO queue
    try await Task.sleep(nanoseconds: 50_000_000)

    // Concurrent FileSystemWorker.listDirectory on local temp dir must complete immediately (< 0.4s)
    let start = Date()
    let entries = try await worker.listDirectory(at: localDir)
    let elapsed = Date().timeIntervalSince(start)

    #expect(entries.count == 1)
    #expect(entries.first?.name == "sample.txt")
    #expect(elapsed < 0.4)

    await blockedTask.value
}

@MainActor
@Test func createNewFileOperatesAsynchronouslyAndIncrementsNames() async throws {
    let workDir = try makeTempDirectory(prefix: "mx-r4-newfile")
    defer { try? FileManager.default.removeItem(at: workDir) }

    let vm = ExplorerViewModel(
        initialDir: workDir,
        userStore: UserStore(configDir: workDir.appendingPathComponent("cfg")),
        networkDiscoverer: MockNetworkDiscoverer(),
        networkMounter: MockNetworkMounter { _ in workDir },
        networkCredentialStore: InMemoryNetworkCredentialStore()
    )

    vm.createNewFile(stem: "Note", ext: "txt")
    let firstFile = workDir.appendingPathComponent("Note.txt")
    for _ in 0..<100 {
        if FileManager.default.fileExists(atPath: firstFile.path),
           vm.toast?.text == "Created Note.txt" {
            break
        }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    #expect(FileManager.default.fileExists(atPath: firstFile.path))
    #expect(vm.toast?.text == "Created Note.txt")

    vm.createNewFile(stem: "Note", ext: "txt")
    let secondFile = workDir.appendingPathComponent("Note 2.txt")
    for _ in 0..<100 {
        if FileManager.default.fileExists(atPath: secondFile.path),
           vm.toast?.text == "Created Note 2.txt" {
            break
        }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    #expect(FileManager.default.fileExists(atPath: secondFile.path))
    #expect(vm.toast?.text == "Created Note 2.txt")
}

@Test func previewEngineAndThumbnailCacheHandleMissingAndValidLocalFilesSafely() async throws {
    let dir = try makeTempDirectory(prefix: "mx-r4-preview")
    defer { try? FileManager.default.removeItem(at: dir) }

    let missingText = dir.appendingPathComponent("missing.txt")
    let missingImage = dir.appendingPathComponent("missing.png")
    let localSwift = dir.appendingPathComponent("hello.swift")
    let localPNG = dir.appendingPathComponent("tiny.png")

    try "let x = 1\n".write(to: localSwift, atomically: true, encoding: .utf8)

    if let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 8,
        pixelsHigh: 8,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let pngData = rep.representation(using: .png, properties: [:]) {
        try pngData.write(to: localPNG)
    }

    let preview = PreviewEngine()
    let missingPayload = await preview.loadPreview(for: missingText)
    if case .error(let url, _) = missingPayload {
        #expect(url == missingText)
    } else {
        Issue.record("Expected .error payload for missing file")
    }

    let codePayload = await preview.loadPreview(for: localSwift)
    if case .code(let url, let lang, _, _, _) = codePayload {
        #expect(url == localSwift)
        #expect(lang == "Swift")
    } else {
        Issue.record("Expected .code payload for local Swift file")
    }

    #expect(await DiskThumbnailCache.shared.loadThumbnail(for: missingImage) == nil)
    let thumb = await DiskThumbnailCache.shared.loadThumbnail(for: localPNG, maxPixelSize: 64)
    #expect(thumb != nil)
    #expect(DiskThumbnailCache.shared.cached(for: localPNG) != nil)
}

// MARK: - 7. Gate 2 Regression Tests

@MainActor
@Test func editNASLocationPreservesPasswordCleansOldUsernameAndInvalidatesStaleSessionMount() async throws {
    let root = try makeTempDirectory(prefix: "mx-reg-edit")
    defer { try? FileManager.default.removeItem(at: root) }

    let configDir = root.appendingPathComponent("cfg", isDirectory: true)
    let mountDir = root.appendingPathComponent("mnt", isDirectory: true)
    try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)

    let credStore = InMemoryNetworkCredentialStore()
    let mounter = MockNetworkMounter { _ in mountDir }
    let vm = ExplorerViewModel(
        initialDir: root,
        userStore: UserStore(configDir: configDir),
        networkDiscoverer: MockNetworkDiscoverer(),
        networkMounter: mounter,
        networkCredentialStore: credStore
    )

    // Save and mount initial location
    vm.openAddNASModal()
    vm.nasModalProtocol = .smb
    vm.nasModalAddress = "smb://192.168.1.40/Media"
    vm.nasModalLabel = "Media"
    vm.nasModalAuthMode = .registered
    vm.nasModalUsername = "alice"
    vm.nasModalPassword = "AlicePassword!1"
    vm.nasModalSavePassword = true
    await vm.performCommitConnectNAS(connectAfterSave: true)

    let initialLoc = try #require(vm.networkLocations.first)
    #expect(vm.mountedDrive(for: initialLoc) != nil)
    #expect(credStore.loadPassword(for: initialLoc.id, account: "alice") == "AlicePassword!1")

    // 1. Edit label only -> password preserved
    vm.openEditNASModal(initialLoc)
    #expect(vm.nasModalMode == .edit(initialLoc))
    #expect(vm.nasModalPassword == "AlicePassword!1")
    vm.nasModalLabel = "Media Updated"
    await vm.performCommitConnectNAS(connectAfterSave: false)

    let afterLabelEdit = try #require(vm.networkLocations.first(where: { $0.id == initialLoc.id }))
    #expect(afterLabelEdit.label == "Media Updated")
    #expect(credStore.loadPassword(for: initialLoc.id, account: "alice") == "AlicePassword!1")
    #expect(vm.mountedDrive(for: afterLabelEdit) != nil)

    // 2. Edit username -> old Keychain entry removed, new entry stored
    vm.openEditNASModal(afterLabelEdit)
    vm.nasModalUsername = "bob"
    vm.nasModalPassword = "BobPassword!2"
    await vm.performCommitConnectNAS(connectAfterSave: false)

    let afterUserEdit = try #require(vm.networkLocations.first(where: { $0.id == initialLoc.id }))
    #expect(credStore.loadPassword(for: initialLoc.id, account: "alice") == nil)
    #expect(credStore.loadPassword(for: initialLoc.id, account: "bob") == "BobPassword!2")

    // 3. Edit address/protocol -> stale sessionMountedDrives invalidated
    vm.openEditNASModal(afterUserEdit)
    vm.nasModalAddress = "smb://192.168.1.40/Archive"
    await vm.performCommitConnectNAS(connectAfterSave: false)

    let afterAddressEdit = try #require(vm.networkLocations.first(where: { $0.id == initialLoc.id }))
    #expect(afterAddressEdit.address == "smb://192.168.1.40/Archive")
    #expect(vm.mountedDrive(for: afterAddressEdit) == nil)
}

@MainActor
@Test func removeMountedNASLocationDeletesBookmarkAndCredentialsWithoutCrash() async throws {
    let root = try makeTempDirectory(prefix: "mx-reg-remove")
    defer { try? FileManager.default.removeItem(at: root) }

    let configDir = root.appendingPathComponent("cfg", isDirectory: true)
    let mountDir = root.appendingPathComponent("mnt", isDirectory: true)
    try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)

    let credStore = InMemoryNetworkCredentialStore()
    let store = UserStore(configDir: configDir)
    let vm = ExplorerViewModel(
        initialDir: root,
        userStore: store,
        networkDiscoverer: MockNetworkDiscoverer(),
        networkMounter: MockNetworkMounter { _ in mountDir },
        networkCredentialStore: credStore
    )

    vm.openAddNASModal()
    vm.nasModalAddress = "smb://nas.local/Projects"
    vm.nasModalLabel = "Projects"
    vm.nasModalAuthMode = .registered
    vm.nasModalUsername = "phile"
    vm.nasModalPassword = "SecretPassword"
    vm.nasModalSavePassword = true
    await vm.performCommitConnectNAS(connectAfterSave: true)

    let saved = try #require(vm.networkLocations.first)
    #expect(vm.mountedDrive(for: saved) != nil)
    #expect(credStore.loadPassword(for: saved.id, account: "phile") == "SecretPassword")

    vm.removeNetworkLocation(saved)

    #expect(vm.networkLocations.isEmpty)
    #expect(store.networkLocations.isEmpty)
    #expect(credStore.loadPassword(for: saved.id, account: "phile") == nil)
    #expect(vm.mountedDrive(for: saved) == nil)
    #expect(vm.toast?.text == "Removed 'Projects'")
}

@MainActor
@Test func lanDiscoveryLifecycleSerializesStartRefreshAndStop() async throws {
    let root = try makeTempDirectory(prefix: "mx-reg-discovery")
    defer { try? FileManager.default.removeItem(at: root) }

    let discoverer = MockNetworkDiscoverer(
        hostsToEmit: [
            DiscoveredNetworkHost(
                name: "StudioNAS",
                serviceType: "_smb._tcp",
                protocolKind: .smb,
                domain: "local.",
                resolvedHost: "studionas.local"
            )
        ],
        startDelayNanoseconds: 60_000_000,
        stopDelayNanoseconds: 40_000_000
    )

    let vm = ExplorerViewModel(
        initialDir: root,
        userStore: UserStore(configDir: root.appendingPathComponent("cfg", isDirectory: true)),
        networkDiscoverer: discoverer,
        networkMounter: MockNetworkMounter { _ in root },
        networkCredentialStore: InMemoryNetworkCredentialStore()
    )

    // Invoke start followed immediately by refresh: stop must happen BEFORE the new start, never after
    vm.startLANDiscovery()
    vm.refreshLANDiscovery()

    for _ in 0..<100 {
        if await discoverer.lifecycleEvents.count >= 3 { break }
        try await Task.sleep(nanoseconds: 20_000_000)
    }

    let eventsAfterRefresh = await discoverer.lifecycleEvents
    #expect(eventsAfterRefresh == ["start", "stop", "start"])
    #expect(vm.discoveredHosts.map(\.name) == ["StudioNAS"])
    #expect(vm.isScanningLAN == false)

    // Now stop discovery and confirm trailing stop is serialized
    vm.stopLANDiscovery()
    for _ in 0..<100 {
        if await discoverer.lifecycleEvents.count >= 4 { break }
        try await Task.sleep(nanoseconds: 20_000_000)
    }

    let finalEvents = await discoverer.lifecycleEvents
    #expect(finalEvents == ["start", "stop", "start", "stop"])
}

@Test func subprocessAndRemoteTimeoutGuardsReturnPromptlyWithoutBlocking() async throws {
    // 1. DefaultNetworkCommandRunner terminates /bin/sleep 2 on 0.15s timeout well under 1s
    let runner = DefaultNetworkCommandRunner()
    let cmdStart = Date()
    do {
        _ = try await runner.run(executable: "/bin/sleep", arguments: ["2"], timeoutSeconds: 0.15)
        Issue.record("Expected NetworkDiscoveryError.timedOut")
    } catch let err as NetworkDiscoveryError {
        #expect(err == .timedOut)
    }
    let cmdElapsed = Date().timeIntervalSince(cmdStart)
    #expect(cmdElapsed < 1.0)

    // 2. RemoteVolumeGuard.runOffPool returns promptly on timeout even if closure blocks uncooperatively
    let guardStart = Date()
    do {
        _ = try await RemoteVolumeGuard.runOffPool(timeoutSeconds: 0.15) {
            Thread.sleep(forTimeInterval: 1.5)
            return "late"
        }
        Issue.record("Expected RemoteVolumeError.timedOut")
    } catch let err as RemoteVolumeError {
        #expect(err == .timedOut)
    }
    let guardElapsed = Date().timeIntervalSince(guardStart)
    #expect(guardElapsed < 0.8)

    // 3. Cancellation of RemoteVolumeGuard.runOffPool resolves immediately without awaiting blocking closure
    let cancelStart = Date()
    let task = Task {
        try await RemoteVolumeGuard.runOffPool(timeoutSeconds: 5.0) {
            Thread.sleep(forTimeInterval: 1.5)
            return 1
        }
    }
    try await Task.sleep(nanoseconds: 30_000_000)
    task.cancel()
    do {
        _ = try await task.value
        Issue.record("Expected CancellationError")
    } catch is CancellationError {
        // Expected
    }
    let cancelElapsed = Date().timeIntervalSince(cancelStart)
    #expect(cancelElapsed < 0.6)
}

@Test func addressAndMatcherRejectPortMismatchLocalVsFQDNAndEmptyNFSExport() throws {
    // 1. Matcher: port mismatch must not match
    let dav8080 = DriveInfo(
        name: "dav",
        root: URL(fileURLWithPath: "/Volumes/dav"),
        formatName: "WebDAV",
        totalBytes: 1_000,
        freeBytes: 500,
        isNetwork: true,
        isRemovable: false,
        remoteURL: "http://nas.local:8080/dav"
    )
    let dav80Loc = NetworkLocation(
        label: "DAV 80",
        protocolKind: .webdav,
        address: "http://nas.local:80/dav",
        authMode: .guest
    )
    #expect(NetworkLocationMatcher.mountedDrive(for: dav80Loc, in: [dav8080]) == nil)

    // 2. Matcher: .local vs FQDN must NOT cross-match
    let localSMBDrive = DriveInfo(
        name: "Media",
        root: URL(fileURLWithPath: "/Volumes/Media"),
        formatName: "SMB",
        totalBytes: 1_000,
        freeBytes: 500,
        isNetwork: true,
        isRemovable: false,
        remoteURL: "smb://nas.local/Media"
    )
    let corpFQDNLoc = NetworkLocation(
        label: "Corp NAS",
        protocolKind: .smb,
        address: "smb://nas.corp.com/Media",
        authMode: .guest
    )
    #expect(NetworkLocationMatcher.mountedDrive(for: corpFQDNLoc, in: [localSMBDrive]) == nil)

    let corpFQDNDrive = DriveInfo(
        name: "Media",
        root: URL(fileURLWithPath: "/Volumes/MediaCorp"),
        formatName: "SMB",
        totalBytes: 1_000,
        freeBytes: 500,
        isNetwork: true,
        isRemovable: false,
        remoteURL: "smb://nas.corp.com/Media"
    )
    let localSMBLoc = NetworkLocation(
        label: "Local NAS",
        protocolKind: .smb,
        address: "smb://nas.local/Media",
        authMode: .guest
    )
    #expect(NetworkLocationMatcher.mountedDrive(for: localSMBLoc, in: [corpFQDNDrive]) == nil)

    // 3. Normalization: IPv6 [fe80::1%en0]:8445 roundtrip
    let ipv6Port = try normalizeNetworkAddress("smb://[fe80::1%en0]:8445/Share", allowServerOnly: false).get()
    #expect(ipv6Port.host == "[fe80::1%25en0]")
    #expect(ipv6Port.port == 8445)
    #expect(ipv6Port.canonicalURL == "smb://[fe80::1%25en0]:8445/Share")
    let ipv6Roundtrip = try normalizeNetworkAddress(ipv6Port.canonicalURL, allowServerOnly: false).get()
    #expect(ipv6Roundtrip == ipv6Port)

    // 4. Normalization: host:/ with allowServerOnly == false must fail validation
    if case .success(let val) = normalizeNetworkAddress("192.168.1.10:/", allowServerOnly: false) {
        Issue.record("Expected failure for empty NFS export path '192.168.1.10:/', got \(val.canonicalURL)")
    }
}
