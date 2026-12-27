import Foundation
import SwiftUI
import AppKit

public enum FinderTag: String, CaseIterable, Hashable, Codable, Sendable {
    case red = "Red"
    case orange = "Orange"
    case yellow = "Yellow"
    case green = "Green"
    case blue = "Blue"
    case purple = "Purple"
    case gray = "Gray"

    public var label: String { rawValue }

    public var color: Color {
        switch self {
        case .red: return Color(red: 232/255, green: 96/255, blue: 92/255)
        case .orange: return Color(red: 232/255, green: 138/255, blue: 76/255)
        case .yellow: return Color(red: 226/255, green: 192/255, blue: 88/255)
        case .green: return Color(red: 104/255, green: 194/255, blue: 128/255)
        case .blue: return Color(red: 102/255, green: 162/255, blue: 232/255)
        case .purple: return Color(red: 178/255, green: 130/255, blue: 218/255)
        case .gray: return Color(red: 154/255, green: 152/255, blue: 148/255)
        }
    }

    public var nsColor: NSColor {
        switch self {
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .gray: return .systemGray
        }
    }

    /// Renders a crisp non-template colored circle dot for native macOS NSMenu / SwiftUI context menus.
    public func menuDotImage(selected: Bool) -> NSImage {
        let size = NSSize(width: 12, height: 12)
        let img = NSImage(size: size, flipped: false) { rect in
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            let circle = NSBezierPath(ovalIn: insetRect)
            self.nsColor.setFill()
            circle.fill()
            NSColor.labelColor.withAlphaComponent(0.18).setStroke()
            circle.lineWidth = 0.6
            circle.stroke()

            if selected {
                let check = NSBezierPath()
                check.move(to: NSPoint(x: 3.3, y: 6.1))
                check.line(to: NSPoint(x: 5.2, y: 4.1))
                check.line(to: NSPoint(x: 8.8, y: 8.1))
                NSColor.white.setStroke()
                check.lineWidth = 1.5
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                check.stroke()
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    public static func fromNativeTagNames(_ names: [String]) -> FinderTag? {
        for name in names {
            if let exact = FinderTag(rawValue: name) {
                return exact
            }
            let lower = name.lowercased()
            for tag in FinderTag.allCases where lower == tag.rawValue.lowercased() {
                return tag
            }
        }
        return nil
    }
}

extension String: @retroactive Error {}
extension String: @retroactive LocalizedError {
    public var errorDescription: String? { self }
}

public struct FolderViewPreference: Codable, Hashable, Sendable {
    public let viewModeRaw: String
    public let sortKeyRaw: String
    public let sortOrderRaw: String
    public let updatedAt: TimeInterval?

    public init(viewMode: ViewMode, sortKey: SortKey, sortOrder: SortOrder, updatedAt: TimeInterval = Date().timeIntervalSince1970) {
        self.viewModeRaw = viewMode.rawValue
        self.sortKeyRaw = sortKey.rawValue
        self.sortOrderRaw = sortOrder == .asc ? "asc" : "desc"
        self.updatedAt = updatedAt
    }

    public var viewMode: ViewMode? { ViewMode(rawValue: viewModeRaw) }
    public var sortKey: SortKey? { SortKey(rawValue: sortKeyRaw) }
    public var sortOrder: SortOrder { sortOrderRaw == "desc" ? .desc : .asc }
}

public final class UserStore {
    private var tags: [URL: FinderTag] = [:]
    private var pins: [URL] = []
    private var network: [NetworkLocation] = []
    private var folderPrefs: [String: FolderViewPreference] = [:]
    private let configDir: URL?

    public var configDirectoryURL: URL? { configDir }

    public init(configDir: URL? = nil) {
        if let configDir {
            self.configDir = configDir
        } else if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            self.configDir = appSupport.appendingPathComponent("MacExplorer", isDirectory: true)
        } else {
            self.configDir = nil
        }
        loadFromDisk()
    }

    public func tag(for path: URL) -> FinderTag? {
        tags[path.standardizedFileURL]
    }

    public func setTags(paths: [URL], tag: FinderTag?) throws {
        for rawURL in paths {
            let url = rawURL.standardizedFileURL
            if let tag {
                tags[url] = tag
                // Sync with native macOS Finder tags when writable
                let nsURL = url as NSURL
                try? nsURL.setResourceValue([tag.rawValue], forKey: .tagNamesKey)
            } else {
                tags.removeValue(forKey: url)
                let nsURL = url as NSURL
                try? nsURL.setResourceValue([], forKey: .tagNamesKey)
            }
        }
        try saveTags()
    }

    public func syncNativeTag(for url: URL, nativeTag: FinderTag?) {
        let std = url.standardizedFileURL
        if let nativeTag, tags[std] == nil {
            tags[std] = nativeTag
        }
    }

    public func paths(with tag: FinderTag) -> [URL] {
        tags.compactMap { $0.value == tag ? $0.key : nil }
            .sorted { $0.path < $1.path }
    }

    public func count(for tag: FinderTag) -> Int {
        tags.values.filter { $0 == tag }.count
    }

    public var pinnedFolders: [URL] { pins }

    public func isPinned(_ path: URL) -> Bool {
        let std = path.standardizedFileURL
        return pins.contains(std)
    }

    @discardableResult
    public func togglePin(_ path: URL) throws -> Bool {
        let std = path.standardizedFileURL
        let pinned: Bool
        if let idx = pins.firstIndex(of: std) {
            pins.remove(at: idx)
            pinned = false
        } else {
            pins.append(std)
            pinned = true
        }
        try savePins()
        return pinned
    }

    public var networkLocations: [NetworkLocation] { network }

    public func addNetworkLocation(label: String, address: String) throws {
        let location = NetworkLocation(label: label, address: address)
        try addNetworkLocation(location)
    }

    public func addNetworkLocation(_ location: NetworkLocation) throws {
        let resolved = resolvedLocation(location)
        let key = canonicalAddressKey(for: resolved.address, defaultProtocol: resolved.protocolKind)
        if let idx = network.firstIndex(where: {
            canonicalAddressKey(for: $0.address, defaultProtocol: $0.protocolKind) == key
        }) {
            let existingID = network[idx].id
            network[idx] = NetworkLocation(
                id: existingID,
                label: resolved.label,
                protocolKind: resolved.protocolKind,
                address: resolved.address,
                authMode: resolved.authMode,
                username: resolved.username
            )
        } else {
            network.append(resolved)
        }
        try saveNetwork()
    }

    public func updateNetworkLocation(_ location: NetworkLocation) throws {
        guard let idx = network.firstIndex(where: { $0.id == location.id }) else {
            throw "Network location not found"
        }
        let resolved = resolvedLocation(location)
        let key = canonicalAddressKey(for: resolved.address, defaultProtocol: resolved.protocolKind)
        let duplicateExists = network.indices.contains { otherIdx in
            otherIdx != idx && canonicalAddressKey(for: network[otherIdx].address, defaultProtocol: network[otherIdx].protocolKind) == key
        }
        if duplicateExists {
            throw "A saved network location with this address already exists"
        }
        network[idx] = resolved
        try saveNetwork()
    }

    public func removeNetworkLocation(id: UUID) throws {
        network.removeAll { $0.id == id }
        try saveNetwork()
    }

    public func removeNetworkLocation(address: String) throws {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetKey = canonicalAddressKey(for: trimmed, defaultProtocol: .smb)
        network.removeAll {
            $0.address.caseInsensitiveCompare(trimmed) == .orderedSame ||
            canonicalAddressKey(for: $0.address, defaultProtocol: $0.protocolKind) == targetKey
        }
        try saveNetwork()
    }

    private func resolvedLocation(_ location: NetworkLocation) -> NetworkLocation {
        let trimmedAddress = location.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .success(let normalized) = normalizeNetworkAddress(
            trimmedAddress,
            defaultProtocol: location.protocolKind,
            allowServerOnly: true
        ) {
            let cleanUser = location.username?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedUser = (cleanUser?.isEmpty == false) ? cleanUser : normalized.extractedUsername
            return NetworkLocation(
                id: location.id,
                label: location.label,
                protocolKind: normalized.protocolKind,
                address: normalized.canonicalURL,
                authMode: location.authMode,
                username: resolvedUser
            )
        }
        return NetworkLocation(
            id: location.id,
            label: location.label,
            protocolKind: location.protocolKind,
            address: trimmedAddress,
            authMode: location.authMode,
            username: location.username
        )
    }

    private func canonicalAddressKey(for address: String, defaultProtocol: NetworkProtocol) -> String {
        if case .success(let normalized) = normalizeNetworkAddress(
            address,
            defaultProtocol: defaultProtocol,
            allowServerOnly: true
        ) {
            return normalized.canonicalURL.lowercased()
        }
        return address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public func folderPreference(for url: URL) -> FolderViewPreference? {
        folderPrefs[url.standardizedFileURL.path]
    }

    public func setFolderPreference(_ pref: FolderViewPreference, for url: URL) {
        let key = url.standardizedFileURL.path
        folderPrefs[key] = pref
        if folderPrefs.count > 500,
           let oldestKey = folderPrefs
            .filter({ $0.key != key })
            .min(by: { ($0.value.updatedAt ?? 0) < ($1.value.updatedAt ?? 0) })?.key {
            folderPrefs.removeValue(forKey: oldestKey)
        }
        try? saveFolderPrefs()
    }

    private func loadFromDisk() {
        guard let dir = configDir else { return }
        if let content = try? String(contentsOf: dir.appendingPathComponent("tags.tsv"), encoding: .utf8) {
            for line in content.split(separator: "\n") {
                let parts = line.split(separator: "\t", maxSplits: 1)
                if parts.count == 2, let tag = FinderTag(rawValue: String(parts[0])), !parts[1].isEmpty {
                    tags[URL(fileURLWithPath: String(parts[1])).standardizedFileURL] = tag
                }
            }
        }
        if let content = try? String(contentsOf: dir.appendingPathComponent("pins.txt"), encoding: .utf8) {
            for line in content.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    pins.append(URL(fileURLWithPath: trimmed).standardizedFileURL)
                }
            }
        }
        let networkJSONURL = dir.appendingPathComponent("network_locations.json")
        if FileManager.default.fileExists(atPath: networkJSONURL.path) {
            if let data = try? Data(contentsOf: networkJSONURL),
               let decoded = try? JSONDecoder().decode([NetworkLocation].self, from: data) {
                network = decoded
            }
        } else if let content = try? String(contentsOf: dir.appendingPathComponent("network.tsv"), encoding: .utf8) {
            for line in content.split(separator: "\n") {
                let parts = line.split(separator: "\t", maxSplits: 1)
                if parts.count == 2, !parts[1].isEmpty {
                    network.append(NetworkLocation(label: String(parts[0]), address: String(parts[1])))
                }
            }
            try? saveNetwork()
        }
        if let data = try? Data(contentsOf: dir.appendingPathComponent("folder_prefs.json")),
           let decoded = try? JSONDecoder().decode([String: FolderViewPreference].self, from: data) {
            folderPrefs = decoded
        }
    }

    private func writeAtomic(filename: String, content: String) throws {
        guard let dir = configDir else { return }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(filename)
        try content.write(to: target, atomically: true, encoding: .utf8)
    }

    private func saveTags() throws {
        let lines = tags.map { "\($0.value.rawValue)\t\($0.key.path)" }.joined(separator: "\n")
        try writeAtomic(filename: "tags.tsv", content: lines + (lines.isEmpty ? "" : "\n"))
    }

    private func savePins() throws {
        let lines = pins.map(\.path).joined(separator: "\n")
        try writeAtomic(filename: "pins.txt", content: lines + (lines.isEmpty ? "" : "\n"))
    }

    private func saveNetwork() throws {
        guard let dir = configDir else { return }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(network)
        try data.write(to: dir.appendingPathComponent("network_locations.json"), options: .atomic)
    }

    private func saveFolderPrefs() throws {
        guard let dir = configDir else { return }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(folderPrefs)
        try data.write(to: dir.appendingPathComponent("folder_prefs.json"), options: .atomic)
    }
}
