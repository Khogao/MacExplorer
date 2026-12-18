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

        let tokens = trimmed.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else {
            return ([], 0)
        }

        var scored: [(score: Int, item: SearchResultItem)] = []
        scored.reserveCapacity(min(limit * 2, 256))
        var seenPaths = Set<String>()

        // 1. Sub-5ms in-memory scan
        for entry in items {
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
                var score = nameHits * 10
                if entry.nameLower.hasPrefix(tokens[0]) { score += 15 }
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
                let deadline = DispatchTime.now() + .milliseconds(350)
                let group = DispatchGroup()
                group.enter()
                var outputData = Data()
                DispatchQueue.global(qos: .userInitiated).async {
                    outputData = pipe.fileHandleForReading.readDataToEndOfFile()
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

                guard let text = String(data: outputData, encoding: .utf8), !text.isEmpty else {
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
}
