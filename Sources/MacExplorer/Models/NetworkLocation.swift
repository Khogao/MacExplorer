import Foundation

public enum NetworkProtocol: String, CaseIterable, Codable, Hashable, Sendable {
    case smb
    case nfs
    case webdav
    case webdavs

    public var scheme: String {
        switch self {
        case .smb: return "smb"
        case .nfs: return "nfs"
        case .webdav: return "http"
        case .webdavs: return "https"
        }
    }

    public var displayName: String {
        switch self {
        case .smb: return "SMB"
        case .nfs: return "NFS"
        case .webdav: return "WebDAV"
        case .webdavs: return "WebDAVS"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .smb: return 445
        case .nfs: return 2049
        case .webdav: return 80
        case .webdavs: return 443
        }
    }

    public var sfSymbol: String {
        switch self {
        case .smb: return "server.rack"
        case .nfs: return "externaldrive.connected.to.line.below"
        case .webdav: return "globe"
        case .webdavs: return "lock.shield"
        }
    }

    public var supportsShareEnumeration: Bool {
        switch self {
        case .smb, .nfs: return true
        case .webdav, .webdavs: return false
        }
    }

    public var supportsCredentials: Bool {
        switch self {
        case .smb, .webdav, .webdavs: return true
        case .nfs: return false
        }
    }
}

public enum NetworkAuthMode: String, Codable, Hashable, Sendable {
    case guest
    case registered
}

public struct NetworkLocation: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var label: String
    public var protocolKind: NetworkProtocol
    public var address: String
    public var authMode: NetworkAuthMode
    public var username: String?

    public init(label: String, address: String) {
        let trimmedAddr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .success(let normalized) = normalizeNetworkAddress(
            trimmedAddr,
            defaultProtocol: .smb,
            allowServerOnly: true
        ) {
            self.id = UUID()
            self.label = label
            self.protocolKind = normalized.protocolKind
            self.address = normalized.canonicalURL
            self.authMode = .registered
            self.username = normalized.extractedUsername
        } else {
            self.id = UUID()
            self.label = label
            self.protocolKind = .smb
            self.address = trimmedAddr
            self.authMode = .registered
            self.username = nil
        }
    }

    public init(
        id: UUID = UUID(),
        label: String,
        protocolKind: NetworkProtocol,
        address: String,
        authMode: NetworkAuthMode = .registered,
        username: String? = nil
    ) {
        self.id = id
        self.label = label
        self.protocolKind = protocolKind
        self.address = address
        self.authMode = authMode
        self.username = username
    }
}

public struct NormalizedNetworkAddress: Equatable, Sendable {
    public let protocolKind: NetworkProtocol
    public let host: String
    public let port: Int?
    public let path: String
    public let canonicalURL: String
    public let extractedUsername: String?

    public init(
        protocolKind: NetworkProtocol,
        host: String,
        port: Int?,
        path: String,
        canonicalURL: String,
        extractedUsername: String?
    ) {
        self.protocolKind = protocolKind
        self.host = host
        self.port = port
        self.path = path
        self.canonicalURL = canonicalURL
        self.extractedUsername = extractedUsername
    }
}

/// Normalizes macOS SMB (`smb://nas/share`) or Windows UNC (`\\nas\share`) to `smb://nas/share`.
public func normalizeSMBAddress(_ raw: String) -> Result<String, String> {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
        return .failure("Network address cannot be empty")
    }
    var stripped = trimmed
    for prefix in ["smb://", "SMB://", "\\\\", "//"] {
        if stripped.hasPrefix(prefix) {
            stripped = String(stripped.dropFirst(prefix.count))
            break
        }
    }
    let normalized = stripped.replacingOccurrences(of: "\\", with: "/")
    let clean = normalized.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let forbidden = CharacterSet(charactersIn: "*?\"<>|")
    if clean.isEmpty || clean.rangeOfCharacter(from: forbidden) != nil || clean.rangeOfCharacter(from: .controlCharacters) != nil {
        return .failure("Enter a valid NAS/SMB address like smb://192.168.1.10/Share")
    }
    let parts = clean.split(separator: "/").map(String.init).filter { !$0.isEmpty }
    if parts.count < 2 {
        return .failure("Include both server and share name (e.g. smb://192.168.1.10/Share)")
    }
    if parts.contains(".") || parts.contains("..") {
        return .failure("Network address cannot contain '.' or '..' segments")
    }
    return .success("smb://" + parts.joined(separator: "/"))
}

/// Normalizes SMB, NFS, WebDAV, and WebDAVS network addresses.
public func normalizeNetworkAddress(
    _ raw: String,
    defaultProtocol: NetworkProtocol = .smb,
    allowServerOnly: Bool = false
) -> Result<NormalizedNetworkAddress, String> {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
        return .failure("Network address cannot be empty")
    }
    let forbidden = CharacterSet(charactersIn: "*?\"<>|")
    if trimmed.rangeOfCharacter(from: .controlCharacters) != nil || trimmed.rangeOfCharacter(from: forbidden) != nil {
        return .failure("Network address contains invalid characters")
    }

    let lower = trimmed.lowercased()
    var detectedProtocol: NetworkProtocol = defaultProtocol
    var remainder = trimmed
    var explicitNFSColonSplit: (authority: String, rawPath: String)? = nil

    let schemePrefixes: [(String, NetworkProtocol)] = [
        ("smb://", .smb),
        ("nfs://", .nfs),
        ("webdavs://", .webdavs),
        ("https://", .webdavs),
        ("webdav://", .webdav),
        ("http://", .webdav),
    ]

    var matchedPrefix = false
    for (prefix, proto) in schemePrefixes {
        if lower.hasPrefix(prefix) {
            detectedProtocol = proto
            remainder = String(trimmed.dropFirst(prefix.count))
            matchedPrefix = true
            break
        }
    }

    if !matchedPrefix {
        if trimmed.hasPrefix("\\\\") || trimmed.hasPrefix("//") {
            detectedProtocol = .smb
            remainder = String(trimmed.dropFirst(2))
            matchedPrefix = true
        } else if trimmed.contains("://") {
            return .failure("Unsupported network protocol")
        }
    }

    if detectedProtocol == .smb {
        remainder = remainder.replacingOccurrences(of: "\\", with: "/")
    }

    // Detect NFS colon export shorthand: host:/export/path or [ipv6]:/export/path
    if !matchedPrefix, let colonSlashRange = remainder.range(of: ":/") {
        let beforeColon = String(remainder[..<colonSlashRange.lowerBound])
        let afterColon = String(remainder[remainder.index(after: colonSlashRange.lowerBound)...])
        let isValidNFSHostPrefix =
            !beforeColon.isEmpty &&
            !beforeColon.contains("/") &&
            (beforeColon.hasPrefix("[") ? beforeColon.hasSuffix("]") : !beforeColon.contains(":"))
        if isValidNFSHostPrefix {
            detectedProtocol = .nfs
            explicitNFSColonSplit = (authority: beforeColon, rawPath: afterColon)
        }
    }

    let authority: String
    let rawPath: String
    if let nfsSplit = explicitNFSColonSplit {
        authority = nfsSplit.authority
        rawPath = nfsSplit.rawPath
    } else if let slashIdx = remainder.firstIndex(of: "/") {
        authority = String(remainder[..<slashIdx])
        rawPath = String(remainder[slashIdx...])
    } else {
        authority = remainder
        rawPath = ""
    }

    // Extract optional [domain;]user[:password]@ from authority (discarding password).
    let hostPort: String
    var extractedUsername: String? = nil
    if let atIdx = authority.lastIndex(of: "@") {
        let userInfo = String(authority[..<atIdx])
        hostPort = String(authority[authority.index(after: atIdx)...])
        let userPart: String
        if let colonIdx = userInfo.firstIndex(of: ":") {
            userPart = String(userInfo[..<colonIdx])
        } else {
            userPart = userInfo
        }
        let cleanUser: String
        if let semiIdx = userPart.firstIndex(of: ";") {
            cleanUser = String(userPart[userPart.index(after: semiIdx)...])
        } else {
            cleanUser = userPart
        }
        let decodedUser = (cleanUser.removingPercentEncoding ?? cleanUser)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !decodedUser.isEmpty {
            extractedUsername = decodedUser
        }
    } else {
        hostPort = authority
    }

    let trimmedHostPort = hostPort.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedHostPort.isEmpty {
        return .failure("Server host cannot be empty")
    }

    let host: String
    let port: Int?

    if trimmedHostPort.hasPrefix("[") {
        guard let closeBracket = trimmedHostPort.firstIndex(of: "]") else {
            return .failure("Invalid IPv6 host bracket")
        }
        let inner = String(trimmedHostPort[trimmedHostPort.index(after: trimmedHostPort.startIndex)..<closeBracket])
        if inner.isEmpty || !inner.contains(":") || inner.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            return .failure("Invalid IPv6 host address")
        }
        let normalizedInner = normalizeIPv6ZoneEscaping(inner)
        host = "[\(normalizedInner)]"

        let afterBracket = String(trimmedHostPort[trimmedHostPort.index(after: closeBracket)...])
        if afterBracket.isEmpty {
            port = nil
        } else if afterBracket.hasPrefix(":") {
            let portStr = String(afterBracket.dropFirst())
            guard let parsedPort = Int(portStr), (1...65535).contains(parsedPort) else {
                return .failure("Port must be between 1 and 65535")
            }
            port = parsedPort
        } else {
            return .failure("Invalid host format after IPv6 address")
        }
    } else {
        let colonCount = trimmedHostPort.filter { $0 == ":" }.count
        if colonCount > 1 {
            return .failure("Wrap IPv6 addresses in brackets, e.g. [fe80::1]")
        } else if colonCount == 1, let colonIdx = trimmedHostPort.firstIndex(of: ":") {
            let rawHost = String(trimmedHostPort[..<colonIdx])
            let portStr = String(trimmedHostPort[trimmedHostPort.index(after: colonIdx)...])
            if rawHost.isEmpty {
                return .failure("Server host cannot be empty")
            }
            guard let parsedPort = Int(portStr), (1...65535).contains(parsedPort) else {
                return .failure("Port must be between 1 and 65535")
            }
            host = rawHost
            port = parsedPort
        } else {
            host = trimmedHostPort
            port = nil
        }
    }

    if host.rangeOfCharacter(from: .whitespacesAndNewlines) != nil ||
        host.contains("/") ||
        host.contains("@") ||
        (!host.hasPrefix("[") && (host.contains("[") || host.contains("]"))) {
        return .failure("Invalid server hostname")
    }

    // Parse & validate path segments
    let rawSegments = rawPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    var decodedSegments: [String] = []
    decodedSegments.reserveCapacity(rawSegments.count)

    for seg in rawSegments {
        let decoded = seg.removingPercentEncoding ?? seg
        if seg == "." || seg == ".." || decoded == "." || decoded == ".." {
            return .failure("Network address cannot contain '.' or '..' segments")
        }
        decodedSegments.append(decoded)
    }

    if !allowServerOnly {
        switch detectedProtocol {
        case .smb:
            if decodedSegments.isEmpty {
                return .failure("Include both server and share name (e.g. smb://192.168.1.10/Share)")
            }
        case .nfs:
            if decodedSegments.isEmpty {
                return .failure("Include server and NFS export path (e.g. nfs://192.168.1.10/volume1/share)")
            }
        case .webdav, .webdavs:
            break
        }
    }

    let cleanPath = decodedSegments.isEmpty ? "" : ("/" + decodedSegments.joined(separator: "/"))
    var segmentAllowed = CharacterSet.urlPathAllowed
    segmentAllowed.remove(charactersIn: "/")
    let encodedSegments = decodedSegments.map { seg in
        seg.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? seg
    }
    let encodedPath = encodedSegments.isEmpty ? "" : ("/" + encodedSegments.joined(separator: "/"))
    let portSuffix = port.map { ":\($0)" } ?? ""
    let canonicalURL = "\(detectedProtocol.scheme)://\(host)\(portSuffix)\(encodedPath)"

    return .success(
        NormalizedNetworkAddress(
            protocolKind: detectedProtocol,
            host: host,
            port: port,
            path: cleanPath,
            canonicalURL: canonicalURL,
            extractedUsername: extractedUsername
        )
    )
}

private func normalizeIPv6ZoneEscaping(_ inner: String) -> String {
    guard let pctIdx = inner.firstIndex(of: "%") else { return inner }
    let afterPct = inner[inner.index(after: pctIdx)...]
    if afterPct.hasPrefix("25") {
        return inner
    }
    let prefix = inner[..<pctIdx]
    return "\(prefix)%25\(afterPct)"
}
