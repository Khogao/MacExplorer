import Foundation

public enum FileKind: String, CaseIterable, Hashable, Sendable {
    case directory
    case image
    case code
    case markdown
    case archive
    case document
    case audio
    case video
    case executable
    case other

    public var label: String {
        switch self {
        case .directory: return "Folder"
        case .image: return "Image"
        case .code: return "Code / Text"
        case .markdown: return "Markdown"
        case .archive: return "Archive"
        case .document: return "Document"
        case .audio: return "Audio"
        case .video: return "Video"
        case .executable: return "Application"
        case .other: return "File"
        }
    }

    public var badge: String {
        switch self {
        case .directory: return "DIR"
        case .image: return "IMG"
        case .code: return "TXT"
        case .markdown: return "MD"
        case .archive: return "ZIP"
        case .document: return "DOC"
        case .audio: return "AUD"
        case .video: return "VID"
        case .executable: return "APP"
        case .other: return "FILE"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .directory: return "folder.fill"
        case .image: return "photo"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .markdown: return "doc.richtext"
        case .archive: return "doc.zipper"
        case .document: return "doc.text"
        case .audio: return "waveform"
        case .video: return "film"
        case .executable: return "app.dashed"
        case .other: return "doc"
        }
    }
}

public struct FileEntry: Identifiable, Hashable, Sendable {
    public var id: String { path.path }
    public let name: String
    public let nameLower: String
    public let path: URL
    public let isDir: Bool
    public let size: UInt64
    public let modified: Date?
    public let created: Date?
    public let extensionLower: String
    public let kind: FileKind
    public let isHidden: Bool
    public let nativeTag: FinderTag?
    public let isCloudOnly: Bool

    public init(
        name: String,
        path: URL,
        isDir: Bool,
        size: UInt64,
        modified: Date?,
        created: Date? = nil,
        extensionLower: String,
        kind: FileKind,
        isHidden: Bool,
        nativeTag: FinderTag? = nil,
        isCloudOnly: Bool = false
    ) {
        self.name = name
        self.nameLower = name.lowercased()
        self.path = path
        self.isDir = isDir
        self.size = size
        self.modified = modified
        self.created = created
        self.extensionLower = extensionLower
        self.kind = kind
        self.isHidden = isHidden
        self.nativeTag = nativeTag
        self.isCloudOnly = isCloudOnly
    }
}

public enum DetailsColumnID: String, CaseIterable, Codable, Identifiable, Sendable {
    case name
    case modified
    case created
    case kind
    case fileExtension
    case size
    case tags
    case folder

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .name: return "Name"
        case .modified: return "Modified"
        case .created: return "Created"
        case .kind: return "Kind"
        case .fileExtension: return "Ext"
        case .size: return "Size"
        case .tags: return "Tags"
        case .folder: return "Folder"
        }
    }

    public var sortKey: SortKey? {
        switch self {
        case .name: return .name
        case .modified: return .modified
        case .kind: return .kind
        case .size: return .size
        case .created, .fileExtension, .tags, .folder: return nil
        }
    }

    public var defaultWidth: Double {
        switch self {
        case .name: return 260
        case .modified: return 136
        case .created: return 136
        case .kind: return 96
        case .fileExtension: return 68
        case .size: return 88
        case .tags: return 86
        case .folder: return 170
        }
    }

    public var minWidth: Double {
        switch self {
        case .name: return 150
        case .modified, .created: return 92
        case .kind: return 64
        case .fileExtension: return 48
        case .size: return 64
        case .tags: return 58
        case .folder: return 100
        }
    }

    public var maxWidth: Double {
        switch self {
        case .name: return 1200
        case .modified, .created: return 320
        case .kind: return 280
        case .fileExtension: return 180
        case .size: return 220
        case .tags: return 240
        case .folder: return 520
        }
    }

    public var isTrailingAligned: Bool {
        self == .size
    }
}

public struct DetailsColumnConfig: Codable, Equatable, Sendable {
    public var order: [DetailsColumnID]
    public var widths: [String: Double]

    public static let defaultConfig = DetailsColumnConfig(
        order: [.name, .modified, .kind, .size],
        widths: [:]
    )

    public init(order: [DetailsColumnID], widths: [String: Double] = [:]) {
        var sanitized = order.isEmpty ? Self.defaultConfig.order : order
        if !sanitized.contains(.name) {
            sanitized.insert(.name, at: 0)
        }
        self.order = sanitized
        self.widths = widths
    }

    public func width(for col: DetailsColumnID) -> CGFloat {
        let raw = widths[col.rawValue] ?? col.defaultWidth
        return CGFloat(min(max(raw, col.minWidth), col.maxWidth))
    }
}

public enum SortKey: String, CaseIterable, Sendable {
    case name
    case modified
    case kind
    case size
}

public enum SortOrder: Sendable {
    case asc
    case desc

    public var toggled: SortOrder {
        self == .asc ? .desc : .asc
    }
}

public enum ViewMode: String, CaseIterable, Sendable {
    case details = "List"
    case grid = "Grid"
    case columns = "Columns"

    public var sfSymbol: String {
        switch self {
        case .details: return "list.bullet"
        case .grid: return "square.grid.2x2"
        case .columns: return "rectangle.split.3x1"
        }
    }
}

public struct DriveInfo: Identifiable, Hashable, Sendable {
    public var id: String { root.path }
    public let name: String
    public let root: URL
    public let formatName: String
    public let totalBytes: UInt64
    public let freeBytes: UInt64
    public let isNetwork: Bool
    public let isRemovable: Bool
    public let isNTFS: Bool
    public let isReadOnly: Bool
    public let deviceNode: String?
    /// Partition behind an anylinuxfs/loopback NFS mount (`/dev/disk5s3`); such volumes are local Linux disks, not network shares.
    public let linuxSourceDevice: String?
    public let remoteURL: String?

    public init(
        name: String,
        root: URL,
        formatName: String,
        totalBytes: UInt64,
        freeBytes: UInt64,
        isNetwork: Bool,
        isRemovable: Bool,
        isNTFS: Bool = false,
        isReadOnly: Bool = false,
        deviceNode: String? = nil,
        linuxSourceDevice: String? = nil,
        remoteURL: String? = nil
    ) {
        self.name = name
        self.root = root
        self.formatName = formatName
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.isNetwork = isNetwork
        self.isRemovable = isRemovable
        self.isNTFS = isNTFS
        self.isReadOnly = isReadOnly
        self.deviceNode = deviceNode
        self.linuxSourceDevice = linuxSourceDevice
        self.remoteURL = remoteURL
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        let used = totalBytes >= freeBytes ? (totalBytes - freeBytes) : 0
        return Double(used) / Double(totalBytes)
    }

    public var badgeLabel: String {
        if isNTFS {
            return isReadOnly ? "NTFS · RO" : "NTFS · R/W"
        }
        return formatName
    }
}

public struct QuickAccessItem: Identifiable, Hashable, Sendable {
    public var id: String { path.path }
    public let label: String
    public let sfSymbol: String
    public let path: URL
}

public enum ClipboardMode: Sendable {
    case copy
    case cut
}

public struct ClipboardState: Sendable {
    public let mode: ClipboardMode
    public let paths: [URL]
}

public struct FileProperties: Sendable {
    public let name: String
    public let path: URL
    public let kindLabel: String
    public let isDir: Bool
    public let sizeBytes: UInt64
    public let itemCount: Int?
    public let created: Date?
    public let modified: Date?
    public let permissionsOctal: String
    public let isHidden: Bool
}

public struct TabState: Identifiable {
    public let id: UInt64
    public var currentDir: URL
    public var history: [URL]
    public var historyIndex: Int
    public var entries: [FileEntry] = []
    public var filteredEntries: [FileEntry] = []
    public var selectedPaths: Set<URL> = []
    public var anchorIndex: Int?
    public var focusedIndex: Int?
    public var sortKey: SortKey = .name
    public var sortOrder: SortOrder = .asc
    public var viewMode: ViewMode = .details
    public var filterText: String = ""
    public var showHidden: Bool = false
    public var loading: Bool = true
    public var loadGen: UInt64 = 1
    public var error: String?
    public var activeTag: FinderTag? = nil
    public var isPhotosLibrary: Bool = false

    public init(id: UInt64, initialDir: URL) {
        self.id = id
        self.currentDir = initialDir
        self.history = [initialDir]
        self.historyIndex = 0
    }

    public var title: String {
        if isPhotosLibrary {
            return "Photos Library"
        }
        if let activeTag {
            return "Tag: \(activeTag.label)"
        }
        if let (archiveURL, innerPath) = ArchiveEngine.parseVirtualURL(currentDir) {
            if innerPath.isEmpty {
                return archiveURL.lastPathComponent
            }
            return (innerPath as NSString).lastPathComponent
        }
        if currentDir.path == "/" {
            return "Macintosh HD"
        }
        if currentDir.standardizedFileURL == PowerToolsEngine.iCloudDriveURL() {
            return "iCloud Drive"
        }
        let name = currentDir.lastPathComponent
        return name.isEmpty ? currentDir.path : name
    }

    public var canGoBack: Bool { historyIndex > 0 }
    public var canGoForward: Bool { historyIndex + 1 < history.count }
    public var canGoUp: Bool {
        if ArchiveEngine.isVirtualURL(currentDir) { return true }
        return currentDir.path != "/" && currentDir.standardizedFileURL != PowerToolsEngine.iCloudDriveURL()
    }

    @discardableResult
    public mutating func navigateTo(_ target: URL) -> UInt64 {
        let std = ArchiveEngine.isVirtualURL(target) ? target : target.standardizedFileURL
        let cur = ArchiveEngine.isVirtualURL(currentDir) ? currentDir : currentDir.standardizedFileURL
        if cur != std {
            if historyIndex + 1 < history.count {
                history.removeSubrange((historyIndex + 1)..<history.count)
            }
            history.append(std)
            if history.count > 200 {
                history.removeFirst(history.count - 200)
            }
            historyIndex = history.count - 1
            currentDir = std
        }
        return resetForLoad()
    }

    public mutating func goBack() -> (URL, UInt64)? {
        guard canGoBack else { return nil }
        historyIndex -= 1
        currentDir = history[historyIndex]
        return (currentDir, resetForLoad())
    }

    public mutating func goForward() -> (URL, UInt64)? {
        guard canGoForward else { return nil }
        historyIndex += 1
        currentDir = history[historyIndex]
        return (currentDir, resetForLoad())
    }

    public mutating func goUp() -> (URL, UInt64)? {
        guard canGoUp else { return nil }
        if let (archiveURL, innerPath) = ArchiveEngine.parseVirtualURL(currentDir) {
            let parentURL: URL
            if innerPath.isEmpty {
                parentURL = archiveURL.deletingLastPathComponent()
            } else {
                let comps = innerPath.split(separator: "/").map(String.init)
                let parentInner = comps.dropLast().joined(separator: "/")
                parentURL = ArchiveEngine.virtualURL(archiveURL: archiveURL, innerPath: parentInner)
            }
            let gen = navigateTo(parentURL)
            return (parentURL, gen)
        }
        let parent = currentDir.deletingLastPathComponent()
        let gen = navigateTo(parent)
        return (parent, gen)
    }

    @discardableResult
    public mutating func resetForLoad() -> UInt64 {
        loadGen &+= 1
        loading = true
        error = nil
        selectedPaths.removeAll()
        anchorIndex = nil
        focusedIndex = nil
        filterText = ""
        return loadGen
    }

    public mutating func rebuildView() {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)

        var list = entries.filter { entry in
            if !showHidden && entry.isHidden {
                return false
            }
            if tokens.isEmpty {
                return true
            }
            return tokens.allSatisfy { entry.nameLower.contains($0) }
        }

        let key = sortKey
        let order = sortOrder
        list.sort { a, b in
            if a.isDir != b.isDir {
                return a.isDir && !b.isDir
            }
            let cmp: ComparisonResult
            switch key {
            case .name:
                cmp = a.name.localizedStandardCompare(b.name)
            case .modified:
                let da = a.modified ?? .distantPast
                let db = b.modified ?? .distantPast
                if da == db {
                    cmp = a.name.localizedStandardCompare(b.name)
                } else {
                    cmp = da < db ? .orderedAscending : .orderedDescending
                }
            case .kind:
                if a.extensionLower == b.extensionLower {
                    cmp = a.name.localizedStandardCompare(b.name)
                } else {
                    cmp = a.extensionLower < b.extensionLower ? .orderedAscending : .orderedDescending
                }
            case .size:
                if a.size == b.size {
                    cmp = a.name.localizedStandardCompare(b.name)
                } else {
                    cmp = a.size < b.size ? .orderedAscending : .orderedDescending
                }
            }
            return order == .asc ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }

        filteredEntries = list
        if let focused = focusedIndex, focused >= filteredEntries.count {
            focusedIndex = filteredEntries.isEmpty ? nil : filteredEntries.count - 1
        }
    }

    public var focusedEntry: FileEntry? {
        guard let row = focusedIndex, row >= 0, row < filteredEntries.count else { return nil }
        return filteredEntries[row]
    }

    public mutating func selectSingle(row: Int) {
        guard row >= 0, row < filteredEntries.count else { return }
        selectedPaths = [filteredEntries[row].path]
        focusedIndex = row
        anchorIndex = row
    }

    public mutating func toggleSelect(row: Int) {
        guard row >= 0, row < filteredEntries.count else { return }
        let path = filteredEntries[row].path
        if selectedPaths.contains(path) {
            selectedPaths.remove(path)
        } else {
            selectedPaths.insert(path)
        }
        focusedIndex = row
        anchorIndex = row
    }

    public mutating func selectRange(row: Int) {
        guard row >= 0, row < filteredEntries.count else { return }
        let start = anchorIndex ?? row
        let lo = min(start, row)
        let hi = max(start, row)
        selectedPaths.removeAll()
        for r in lo...hi where r < filteredEntries.count {
            selectedPaths.insert(filteredEntries[r].path)
        }
        focusedIndex = row
    }

    public var selectedTotalSize: UInt64 {
        entries.reduce(into: UInt64(0)) { acc, entry in
            if !entry.isDir && selectedPaths.contains(entry.path) {
                acc &+= entry.size
            }
        }
    }
}

public func classifyFile(isDir: Bool, extLower: String) -> FileKind {
    if isDir { return .directory }
    switch extLower {
    case "png", "jpg", "jpeg", "gif", "webp", "bmp", "ico", "tif", "tiff", "svg", "heic", "heif", "avif", "raw", "cr2", "nef", "arw", "raf", "dng", "psd":
        return .image
    case "md", "markdown", "mdx":
        return .markdown
    case "zip", "7z", "rar", "tar", "gz", "tgz", "xz", "zst", "bz2", "dmg", "pkg", "iso":
        return .archive
    case "rs", "py", "js", "jsx", "ts", "tsx", "c", "h", "cpp", "hpp", "cc", "m", "mm", "cs",
         "go", "java", "kt", "swift", "rb", "php", "lua", "zig", "sh", "bash", "zsh", "fish",
         "ps1", "bat", "cmd", "json", "toml", "yaml", "yml", "xml", "plist", "html", "htm",
         "css", "scss", "sql", "ini", "cfg", "conf", "env", "txt", "log", "csv", "tsv",
         "gitignore", "dockerfile", "makefile", "xcconfig", "pbxproj", "pine":
        return .code
    case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "odt", "rtf":
        return .document
    case "mp3", "wav", "flac", "ogg", "m4a", "aac", "opus", "aiff", "aif", "alac", "caf", "wma", "ape", "wv", "dsf", "mpc", "ac3", "dts", "mid", "midi":
        return .audio
    case "mp4", "mkv", "avi", "mov", "webm", "wmv", "flv", "m4v", "mpg", "mpeg", "vob", "mts", "m2ts", "vid", "3gp", "ogv", "rmvb", "asf", "divx", "m3u8", "mpd":
        return .video
    case "app", "command", "tool", "dylib", "framework", "bundle":
        return .executable
    default:
        return .other
    }
}

public func formatSize(_ bytes: UInt64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    if bytes < 1024 {
        return "\(bytes) B"
    }
    var val = Double(bytes)
    var idx = 0
    while val >= 1024.0 && idx + 1 < units.count {
        val /= 1024.0
        idx += 1
    }
    if val >= 100.0 {
        return String(format: "%.0f %@", val, units[idx])
    } else if val >= 10.0 {
        return String(format: "%.1f %@", val, units[idx])
    } else {
        return String(format: "%.2f %@", val, units[idx])
    }
}

private let dateFormatterLock = NSLock()
private let sharedDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f
}()

public func formatDate(_ date: Date?) -> String {
    guard let date else { return "—" }
    dateFormatterLock.lock()
    defer { dateFormatterLock.unlock() }
    return sharedDateFormatter.string(from: date)
}

public func breadcrumbSegments(
    for url: URL,
    home: URL = FileManager.default.homeDirectoryForCurrentUser
) -> [(String, URL)] {
    if let (archiveURL, innerPath) = ArchiveEngine.parseVirtualURL(url) {
        var segments = breadcrumbSegments(for: archiveURL.deletingLastPathComponent(), home: home)
        segments.append((archiveURL.lastPathComponent, ArchiveEngine.virtualURL(archiveURL: archiveURL, innerPath: "")))
        var running: [String] = []
        for comp in innerPath.split(separator: "/") where !comp.isEmpty {
            let name = String(comp)
            running.append(name)
            segments.append((name, ArchiveEngine.virtualURL(archiveURL: archiveURL, innerPath: running.joined(separator: "/"))))
        }
        return segments
    }
    let std = url.standardizedFileURL
    let cloudRoot = PowerToolsEngine.iCloudDriveURL(home: home)
    if std.path == cloudRoot.path || std.path.hasPrefix(cloudRoot.path + "/") {
        var segments: [(String, URL)] = [("iCloud Drive", cloudRoot)]
        let suffix = String(std.path.dropFirst(cloudRoot.path.count))
        var current = cloudRoot
        for comp in suffix.split(separator: "/") where !comp.isEmpty {
            let name = String(comp)
            current = current.appendingPathComponent(name).standardizedFileURL
            segments.append((name, current))
        }
        return segments
    }

    let comps = std.pathComponents
    var segments: [(String, URL)] = []
    var current = URL(fileURLWithPath: "/")
    for comp in comps {
        if comp == "/" {
            segments.append(("Macintosh HD", current))
        } else if !comp.isEmpty {
            current = current.appendingPathComponent(comp)
            segments.append((comp, current))
        }
    }
    if segments.isEmpty {
        segments.append(("Macintosh HD", URL(fileURLWithPath: "/")))
    }
    return segments
}

public func defaultQuickAccess() -> [QuickAccessItem] {
    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser
    let candidates: [(String, String, URL)] = [
        ("Desktop", "menubar.dock.rectangle", home.appendingPathComponent("Desktop")),
        ("Downloads", "arrow.down.circle", home.appendingPathComponent("Downloads")),
        ("Documents", "doc.on.doc", home.appendingPathComponent("Documents")),
        ("Pictures", "photo.on.rectangle", home.appendingPathComponent("Pictures")),
        ("Applications", "square.grid.2x2", URL(fileURLWithPath: "/Applications")),
        ("Home", "house", home),
    ]
    return candidates.compactMap { label, symbol, url in
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return QuickAccessItem(label: label, sfSymbol: symbol, path: url)
        }
        return nil
    }
}
