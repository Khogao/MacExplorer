import Foundation

public struct IndexedItem: Sendable {
    public let name: String
    public let nameLower: String
    public let pathLower: String
    public let url: URL
    public let isDir: Bool
}

public struct SearchResultItem: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let name: String
    public let url: URL
    public let isDir: Bool
    public let fromSpotlight: Bool
    public let fileSize: UInt64?

    public init(
        name: String,
        url: URL,
        isDir: Bool,
        fromSpotlight: Bool,
        fileSize: UInt64? = nil
    ) {
        self.name = name
        self.url = url
        self.isDir = isDir
        self.fromSpotlight = fromSpotlight
        self.fileSize = fileSize
    }
}

public enum IndexMode: String, Sendable {
    case indexing = "Indexing..."
    case hybridReady = "Spotlight + Fast Index"
    case fastIndex = "Fast Index"

    public var label: String { rawValue }
}

public actor SearchIndexer {
    private var items: [IndexedItem] = []
    private var isBuilt = false
    private var isBuilding = false

    public init() {}

    public var indexedCount: Int { items.count }

    public func buildIndex(
        roots: [URL]? = nil,
        onProgress: (@Sendable (Int) -> Void)? = nil
    ) async -> Int {
        if isBuilding { return items.count }
        isBuilding = true
        defer { isBuilding = false }

        let scanRoots = roots ?? defaultScanRoots()
        let skipNames: Set<String> = [
            ".git", "node_modules", ".build", "target", ".venv", "venv",
            "__pycache__", ".Trash", "Library", ".npm", ".cargo", ".rustup",
            "DerivedData", "Pods", ".cache", ".next", "dist"
        ]

        var collected: [IndexedItem] = []
        collected.reserveCapacity(60_000)

        await withTaskGroup(of: [IndexedItem].self) { group in
            for root in scanRoots {
                group.addTask {
                    Self.scanDirectoryTree(root: root, skipNames: skipNames, maxItems: 120_000)
                }
            }

            var seen = Set<String>()
            for await batch in group {
                for item in batch {
                    if seen.insert(item.url.path).inserted {
                        collected.append(item)
                    }
                }
                onProgress?(collected.count)
            }
        }

        items = collected
        isBuilt = true
        return items.count
    }

    public func search(query: String, limit: Int = 120) async -> (results: [SearchResultItem], elapsedMs: Int) {
        let start = CFAbsoluteTimeGetCurrent()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ([], 0)
        }

        let parsed = Self.parseFileTypeQuery(trimmed)
        let kindFilter = parsed.kind
        let tokens = parsed.remainingTokens
        guard kindFilter != nil || !tokens.isEmpty else {
            return ([], 0)
        }

        var scored: [(score: Int, item: SearchResultItem)] = []
        scored.reserveCapacity(min(limit * 2, 256))
        var seenPaths = Set<String>()

        // 1. Sub-5ms in-memory scan
        for entry in items {
            if let kindFilter {
                guard !entry.isDir else { continue }
                let ext = entry.url.pathExtension.lowercased()
                guard classifyFile(isDir: false, extLower: ext) == kindFilter else { continue }
            }
            var matchedAll = true
            var nameHits = 0
            for tok in tokens {
                if entry.nameLower.contains(tok) {
                    nameHits += 1
                } else if entry.pathLower.contains(tok) {
                    continue
                } else {
                    matchedAll = false
                    break
                }
            }
            if matchedAll {
                var score = nameHits * 10 + (kindFilter != nil ? 20 : 0)
                if let firstTok = tokens.first, entry.nameLower.hasPrefix(firstTok) { score += 15 }
                if entry.nameLower == trimmed.lowercased() { score += 50 }
                if entry.isDir { score += 2 }
                if seenPaths.insert(entry.url.path).inserted {
                    scored.append((score, SearchResultItem(
                        name: entry.name,
                        url: entry.url,
                        isDir: entry.isDir,
                        fromSpotlight: false
                    )))
                }
                if scored.count >= limit * 4 {
                    break
                }
            }
        }

        // 2. If in-memory results are sparse (< limit/2) and query >= 2 chars, supplement with macOS Spotlight (mdfind)
        if scored.count < limit / 2 && trimmed.count >= 2 && !Task.isCancelled {
            let spotlightResults = await Self.querySpotlight(tokens: tokens, limit: limit)
            for item in spotlightResults {
                if seenPaths.insert(item.url.path).inserted {
                    let score = item.name.lowercased().hasPrefix(tokens[0]) ? 12 : 5
                    scored.append((score, item))
                }
            }
        }

        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.item.name.count < $1.item.name.count
        }

        let finalResults = scored.prefix(limit).map(\.item)
        let elapsed = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
        return (Array(finalResults), elapsed)
    }

    private func defaultScanRoots() -> [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var roots: [URL] = []

        // Scan top-level visible folders inside Home so we parallelize across Desktop, Documents, Downloads, Antigravity, etc.
        if let children = try? fm.contentsOfDirectory(
            at: home,
            includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children {
                let name = child.lastPathComponent
                if name == "Library" || name == "Applications" { continue }
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    roots.append(child)
                }
            }
        }

        let apps = URL(fileURLWithPath: "/Applications")
        if fm.fileExists(atPath: apps.path) {
            roots.append(apps)
        }
        return roots
    }

    private nonisolated static func scanDirectoryTree(
        root: URL,
        skipNames: Set<String>,
        maxItems: Int
    ) -> [IndexedItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .nameKey]
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        var out: [IndexedItem] = []
        out.reserveCapacity(4096)

        while let raw = enumerator.nextObject() as? URL {
            if out.count >= maxItems { break }
            let values = try? raw.resourceValues(forKeys: Set(keys))
            let name = values?.name ?? raw.lastPathComponent
            let isPackage = values?.isPackage ?? false
            let isDir = (values?.isDirectory ?? false) && !isPackage

            if isDir && skipNames.contains(name) {
                enumerator.skipDescendants()
                continue
            }

            let std = raw.standardizedFileURL
            out.append(IndexedItem(
                name: name,
                nameLower: name.lowercased(),
                pathLower: std.path.lowercased(),
                url: std,
                isDir: isDir
            ))
        }
        return out
    }

    private nonisolated static func querySpotlight(tokens: [String], limit: Int) async -> [SearchResultItem] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
                // Safe Spotlight query: match filename contains all tokens
                let escaped = tokens.map { tok in
                    tok.replacingOccurrences(of: "\\", with: "\\\\")
                       .replacingOccurrences(of: "\"", with: "\\\"")
                }
                let expr = escaped.map { "kMDItemFSName == \"*\($0)*\"cd" }.joined(separator: " && ")
                proc.arguments = [expr]

                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: [])
                    return
                }

                // Cap execution time so slow Spotlight queries never stall search
                final class LockedDataBox: @unchecked Sendable {
                    private let lock = NSLock()
                    private var value = Data()
                    func set(_ data: Data) {
                        lock.lock(); defer { lock.unlock() }
                        value = data
                    }
                    func get() -> Data {
                        lock.lock(); defer { lock.unlock() }
                        return value
                    }
                }
                let deadline = DispatchTime.now() + .milliseconds(350)
                let group = DispatchGroup()
                group.enter()
                let outputBox = LockedDataBox()
                DispatchQueue.global(qos: .userInitiated).async {
                    outputBox.set(pipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }

                if group.wait(timeout: deadline) == .timedOut {
                    if proc.isRunning { proc.terminate() }
                    DispatchQueue.global(qos: .utility).async {
                        proc.waitUntilExit()
                    }
                    continuation.resume(returning: [])
                    return
                } else {
                    proc.waitUntilExit()
                }

                guard let text = String(data: outputBox.get(), encoding: .utf8), !text.isEmpty else {
                    continuation.resume(returning: [])
                    return
                }

                let fm = FileManager.default
                var results: [SearchResultItem] = []
                results.reserveCapacity(min(limit, 80))

                for line in text.split(separator: "\n") {
                    if results.count >= limit { break }
                    let path = String(line)
                    if path.contains("/Library/") || path.contains("/.git/") || path.contains("/node_modules/") {
                        continue
                    }
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: path, isDirectory: &isDir) else { continue }
                    let url = URL(fileURLWithPath: path).standardizedFileURL
                    let isPkg = (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
                    results.append(SearchResultItem(
                        name: url.lastPathComponent,
                        url: url,
                        isDir: isDir.boolValue && !isPkg,
                        fromSpotlight: true
                    ))
                }
                continuation.resume(returning: results)
            }
        }
    }

    /// Parses natural English / Vietnamese file-type queries such as `"video files"`, `"phim"`,
    /// `"video files 2024"`, `"audio"`, `"images"`, `"ảnh"`, `"pdf"`, `"kind:video"`.
    public nonisolated static func parseFileTypeQuery(_ raw: String) -> (kind: FileKind?, remainingTokens: [String]) {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawTokens = lower.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !rawTokens.isEmpty else { return (nil, []) }

        let noiseWords: Set<String> = ["file", "files", "tệp", "tep", "loại", "loai", "all", "tất", "cả"]
        let kindMap: [String: FileKind] = [
            "video": .video, "videos": .video, "phim": .video, "movie": .video, "movies": .video,
            "clip": .video, "clips": .video, "kind:video": .video, "kind:movie": .video,
            "audio": .audio, "music": .audio, "nhạc": .audio, "nhac": .audio,
            "song": .audio, "songs": .audio, "kind:audio": .audio, "kind:music": .audio,
            "image": .image, "images": .image, "photo": .image, "photos": .image,
            "picture": .image, "pictures": .image, "ảnh": .image, "anh": .image,
            "hình": .image, "hinh": .image, "kind:image": .image, "kind:photo": .image,
            "pdf": .document, "pdfs": .document, "kind:pdf": .document,
            "doc": .document, "docs": .document, "document": .document, "documents": .document,
            "word": .document, "office": .document, "kind:doc": .document, "kind:document": .document,
            "excel": .document, "spreadsheet": .document, "spreadsheets": .document,
            "sheet": .document, "sheets": .document, "kind:excel": .document,
            "markdown": .markdown, "md": .markdown, "kind:markdown": .markdown,
            "archive": .archive, "archives": .archive, "zip": .archive, "nén": .archive, "kind:archive": .archive,
            "code": .code, "source": .code, "script": .code, "scripts": .code, "kind:code": .code,
        ]

        // Filter by type only when intent is explicit: a `kind:` token, a "file/tệp/loại" marker, or a
        // one-word query. Otherwise "Tuan Anh" or "word count" stay plain filename searches.
        let intentMarkers: Set<String> = ["file", "files", "tệp", "tep", "loại", "loai"]
        let explicitType = rawTokens.count == 1
            || rawTokens.contains { $0.hasPrefix("kind:") || intentMarkers.contains($0) }
        guard explicitType else { return (nil, rawTokens) }

        var detectedKind: FileKind? = nil
        var remaining: [String] = []
        for tok in rawTokens {
            if detectedKind == nil, let mapped = kindMap[tok] {
                detectedKind = mapped
            } else if detectedKind != nil, noiseWords.contains(tok) {
                continue
            } else {
                remaining.append(tok)
            }
        }

        // Handle "file video" / "tệp phim" where noise word came before the kind keyword
        if detectedKind != nil {
            remaining.removeAll { noiseWords.contains($0) }
        }
        return (detectedKind, remaining)
    }

    private nonisolated static func extensionsCSV(for kind: FileKind) -> String {
        switch kind {
        case .video:
            return "mp4,mkv,avi,mov,webm,wmv,flv,m4v,mpg,mpeg,vob,mts,m2ts,vid,3gp,ogv,rmvb,asf,divx,m3u8,mpd"
        case .audio:
            return "mp3,wav,flac,ogg,m4a,aac,opus,aiff,aif,alac,caf,wma,ape,wv,dsf,mpc,ac3,dts,mid,midi"
        case .image:
            return "png,jpg,jpeg,gif,webp,bmp,ico,tif,tiff,svg,heic,heif,avif,raw,cr2,nef,arw,raf,dng,psd"
        case .document:
            return "pdf,doc,docx,xls,xlsx,ppt,pptx,pages,numbers,key,odt,rtf"
        case .markdown:
            return "md,markdown,mdx"
        case .archive:
            return "zip,7z,rar,tar,gz,tgz,xz,zst,bz2,dmg,pkg,iso"
        case .code:
            return "rs,py,js,jsx,ts,tsx,c,h,cpp,hpp,cc,m,mm,cs,go,java,kt,swift,rb,php,lua,zig,sh,bash,zsh,fish,ps1,bat,cmd,json,toml,yaml,yml,xml,plist,html,htm,css,scss,sql,ini,cfg,conf,env,txt,log,csv,tsv,gitignore,dockerfile,makefile,xcconfig,pbxproj,pine"
        case .executable:
            return "app,command,tool,dylib,framework,bundle"
        case .directory, .other:
            return ""
        }
    }

    /// Recursively searches a directory and all its subdirectories (including external NTFS/SMB volumes)
    /// by filename keywords and/or natural file-type queries (e.g. `"video files"`).
    public nonisolated static func searchInDirectory(
        _ rootDir: URL,
        query: String,
        limit: Int = 200,
        cancelToken: RustCancelToken? = nil
    ) -> (results: [SearchResultItem], elapsedMs: Int) {
        let start = CFAbsoluteTimeGetCurrent()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], 0) }

        let parsed = parseFileTypeQuery(trimmed)
        let kindFilter = parsed.kind
        let tokens = parsed.remainingTokens
        guard kindFilter != nil || !tokens.isEmpty else { return ([], 0) }

        // Fast path: multi-threaded Rust `jwalk` parallel directory search
        let extsCSV = kindFilter.map(extensionsCSV(for:)) ?? ""
        if let rustHits = RustCoreBridge.fastDirSearchSync(
            at: rootDir,
            tokens: tokens.joined(separator: " "),
            extensionsCSV: extsCSV,
            maxResults: UInt32(min(max(limit, 1), 2000)),
            cancelToken: cancelToken
        ) {
            let items = rustHits.map { hit in
                SearchResultItem(
                    name: hit.name,
                    url: URL(fileURLWithPath: hit.path).standardizedFileURL,
                    isDir: hit.is_dir,
                    fromSpotlight: false,
                    fileSize: hit.is_dir ? nil : hit.file_size
                )
            }
            let elapsed = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            return (items, elapsed)
        }

        let skipDirs: Set<String> = [
            ".git", "node_modules", ".build", "target", ".venv", "venv",
            "__pycache__", ".Trash", "System Volume Information", "$RECYCLE.BIN"
        ]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey]
        let rootStd = rootDir.standardizedFileURL
        let rootPath = rootStd.path
        let fm = FileManager.default

        guard let enumerator = fm.enumerator(
            at: rootStd,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return ([], 0)
        }

        var matches: [(depth: Int, nameLower: String, item: SearchResultItem)] = []
        matches.reserveCapacity(min(limit, 128))
        var visited = 0
        let maxVisited = 60_000

        for case let fileURL as URL in enumerator {
            visited += 1
            if visited > maxVisited { break }

            let name = fileURL.lastPathComponent
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            let isPackage = values?.isPackage ?? false
            let isDir = (values?.isDirectory ?? false) && !isPackage

            if isDir && skipDirs.contains(name) {
                enumerator.skipDescendants()
                continue
            }

            if let kindFilter {
                guard !isDir else { continue }
                let ext = fileURL.pathExtension.lowercased()
                guard classifyFile(isDir: false, extLower: ext) == kindFilter else { continue }
            }

            let nameLower = name.lowercased()
            let relPath = fileURL.path.hasPrefix(rootPath)
                ? String(fileURL.path.dropFirst(rootPath.count)).lowercased()
                : fileURL.path.lowercased()

            var allMatched = true
            for tok in tokens {
                if !nameLower.contains(tok) && !relPath.contains(tok) {
                    allMatched = false
                    break
                }
            }
            guard allMatched else { continue }

            let depth = relPath.split(separator: "/").count
            let size = isDir ? nil : UInt64(max(0, values?.fileSize ?? 0))
            matches.append((
                depth: depth,
                nameLower: nameLower,
                item: SearchResultItem(
                    name: name,
                    url: fileURL.standardizedFileURL,
                    isDir: isDir,
                    fromSpotlight: false,
                    fileSize: size
                )
            ))
            if matches.count >= limit * 2 { break }
        }

        matches.sort { lhs, rhs in
            if lhs.depth != rhs.depth { return lhs.depth < rhs.depth }
            return lhs.nameLower.localizedStandardCompare(rhs.nameLower) == .orderedAscending
        }

        let finalItems = Array(matches.prefix(limit).map(\.item))
        let elapsed = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
        return (finalItems, elapsed)
    }
}
