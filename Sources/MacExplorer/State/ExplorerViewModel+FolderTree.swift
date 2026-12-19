import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Sidebar Navigation Folder Tree (Windows Explorer-style)

    public struct FolderTreeNode: Identifiable, Sendable {
        public let id: String
        public let url: URL
        public let name: String
        public let depth: Int
        public let isRoot: Bool
        public let isExpanded: Bool
        public let isCurrent: Bool
        public let isAncestor: Bool
        public let icon: String
    }

    public func toggleFolderTreeSection() {
        showFolderTree.toggle()
        UserDefaults.standard.set(showFolderTree, forKey: "ui.showFolderTree")
        if showFolderTree {
            syncFolderTreeToCurrentDir()
        }
    }

    public func setFolderTreeHeight(_ height: CGFloat) {
        let clamped = min(max(height, 140), 680)
        folderTreeHeight = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "ui.folderTreeHeight")
    }

    public func resetFolderTreeHeight() {
        setFolderTreeHeight(300)
    }

    public func toggleTagsSection() {
        showTagsSection.toggle()
        UserDefaults.standard.set(showTagsSection, forKey: "ui.showTagsSection")
    }

    public func collapseTreeToCurrentDir() {
        treeExpandedPaths.removeAll()
        syncFolderTreeToCurrentDir()
    }

    public func navigateFromFolderTree(to url: URL) {
        folderTreeFocused = true
        navigate(to: url)
    }

    public func moveFolderTreeSelection(delta: Int) {
        guard showFolderTree else { return }
        let nodes = visibleFolderTreeNodes()
        guard !nodes.isEmpty else { return }
        let curPath = currentTab?.currentDir.standardizedFileURL.path
        let curIdx = nodes.firstIndex(where: { $0.id == curPath }) ?? 0
        let nextIdx = min(max(curIdx + delta, 0), nodes.count - 1)
        guard nextIdx != curIdx || curPath != nodes[nextIdx].id else { return }
        folderTreeFocused = true
        navigate(to: nodes[nextIdx].url)
    }

    public func expandOrStepIntoFolderTree() {
        guard showFolderTree, let cur = currentTab?.currentDir.standardizedFileURL else { return }
        folderTreeFocused = true
        let path = cur.path
        if !treeExpandedPaths.contains(path) {
            treeExpandedPaths.insert(path)
            loadTreeChildrenIfNeeded(for: cur)
        } else if let children = treeChildrenCache[path], let firstChild = children.first {
            navigate(to: firstChild)
        } else {
            loadTreeChildrenIfNeeded(for: cur)
        }
    }

    public func collapseOrUpFolderTree() {
        guard showFolderTree, let cur = currentTab?.currentDir.standardizedFileURL else { return }
        folderTreeFocused = true
        let path = cur.path
        let root = treeRootURL(for: cur)
        if treeExpandedPaths.contains(path) && path != root.path {
            treeExpandedPaths.remove(path)
        } else if cur.path != "/" {
            let parent = cur.deletingLastPathComponent().standardizedFileURL
            if parent.path != cur.path {
                navigate(to: parent)
            }
        }
    }

    public func treeRootURL(for dir: URL) -> URL {
        let std = dir.standardizedFileURL
        let path = std.path
        let cloudRoot = PowerToolsEngine.iCloudDriveURL()
        if path == cloudRoot.path || path.hasPrefix(cloudRoot.path + "/") {
            return cloudRoot
        }
        if path.hasPrefix("/Volumes/") {
            let comps = path.split(separator: "/")
            if comps.count >= 2 {
                return URL(fileURLWithPath: "/Volumes/\(comps[1])").standardizedFileURL
            }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        if path == home.path || path.hasPrefix(home.path + "/") {
            return home
        }
        return URL(fileURLWithPath: "/").standardizedFileURL
    }

    public func syncFolderTreeToCurrentDir(targetDir: URL? = nil) {
        guard showFolderTree else { return }
        guard let dir = (targetDir ?? currentTab?.currentDir)?.standardizedFileURL else { return }
        let root = treeRootURL(for: dir)
        var chain: [URL] = []
        var cursor = dir
        var guardCount = 0
        while guardCount < 32 {
            chain.append(cursor)
            if cursor.path == root.path || cursor.path == "/" { break }
            let parent = cursor.deletingLastPathComponent().standardizedFileURL
            if parent.path == cursor.path { break }
            cursor = parent
            guardCount += 1
        }
        chain.reverse()
        // Expand every ancestor from root down to parent of currentDir (and root itself)
        for node in chain {
            if node.path != dir.path || node.path == root.path {
                treeExpandedPaths.insert(node.path)
                loadTreeChildrenIfNeeded(for: node)
            }
        }
    }

    public func toggleTreeExpanded(_ dir: URL) {
        folderTreeFocused = true
        let std = dir.standardizedFileURL
        let path = std.path
        if treeExpandedPaths.contains(path) {
            treeExpandedPaths.remove(path)
        } else {
            treeExpandedPaths.insert(path)
            loadTreeChildrenIfNeeded(for: std)
        }
    }

    func loadTreeChildrenIfNeeded(for dir: URL) {
        let std = dir.standardizedFileURL
        let path = std.path
        guard treeChildrenCache[path] == nil, !treeLoadingPaths.contains(path) else { return }
        treeLoadingPaths.insert(path)
        let showHidden = currentTab?.showHidden ?? false
        Task.detached(priority: .userInitiated) { [weak self] in
            let enumerateSubfolders: @Sendable () throws -> [URL] = {
                let fm = FileManager.default
                let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey]
                let rawURLs = try fm.contentsOfDirectory(
                    at: std,
                    includingPropertiesForKeys: keys,
                    options: []
                )
                let inICloudMobileDocs = path.hasSuffix("/Library/Mobile Documents")
                    || path.hasSuffix("/Library/Mobile Documents/com~apple~CloudDocs")
                var folders: [URL] = []
                for item in rawURLs {
                    let name = item.lastPathComponent
                    if !showHidden && (name.hasPrefix(".") || name.hasPrefix("$")) {
                        continue
                    }
                    if !showHidden && inICloudMobileDocs && PowerToolsEngine.isICloudContainerDirectoryName(name) {
                        continue
                    }
                    guard let vals = try? item.resourceValues(forKeys: Set(keys)),
                          vals.isDirectory == true,
                          vals.isPackage != true else {
                        continue
                    }
                    folders.append(item.standardizedFileURL)
                }
                folders.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                return Array(folders.prefix(200))
            }

            let bounded: [URL]
            if RemoteVolumeGuard.isNetworkFilesystem(at: std) {
                bounded = (try? await RemoteVolumeGuard.runOffPool(
                    timeoutSeconds: 4.0,
                    at: std,
                    operation: enumerateSubfolders
                )) ?? []
            } else {
                bounded = (try? enumerateSubfolders()) ?? []
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.treeLoadingPaths.remove(path)
                self.treeChildrenCache[path] = bounded
            }
        }
    }

    public func visibleFolderTreeNodes() -> [FolderTreeNode] {
        guard showFolderTree, let currentDir = currentTab?.currentDir.standardizedFileURL else { return [] }
        let root = treeRootURL(for: currentDir)
        let currentPath = currentDir.path
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let cloudRootPath = PowerToolsEngine.iCloudDriveURL().path

        var ancestors: Set<String> = []
        var c = currentDir
        var steps = 0
        while steps < 32 {
            ancestors.insert(c.path)
            if c.path == root.path || c.path == "/" { break }
            let p = c.deletingLastPathComponent().standardizedFileURL
            if p.path == c.path { break }
            c = p
            steps += 1
        }

        var result: [FolderTreeNode] = []
        var visited: Set<String> = []

        func appendNode(_ url: URL, depth: Int) {
            guard result.count < 400, depth <= 12 else { return }
            let std = url.standardizedFileURL
            let path = std.path
            guard !visited.contains(path) else { return }
            visited.insert(path)

            let isRoot = (depth == 0)
            let isExpanded = treeExpandedPaths.contains(path)
            let isCurrent = (path == currentPath)
            let isAncestor = ancestors.contains(path)

            let name: String
            let icon: String
            if path == "/" {
                name = "Macintosh HD"
                icon = "internaldrive"
            } else if path == cloudRootPath {
                name = "iCloud Drive"
                icon = "icloud"
            } else if path == homePath {
                name = std.lastPathComponent
                icon = "house.fill"
            } else if isRoot && path.hasPrefix("/Volumes/") {
                name = std.lastPathComponent
                icon = "externaldrive"
            } else {
                name = std.lastPathComponent
                icon = isCurrent ? "folder.fill" : "folder"
            }

            result.append(FolderTreeNode(
                id: path,
                url: std,
                name: name,
                depth: depth,
                isRoot: isRoot,
                isExpanded: isExpanded,
                isCurrent: isCurrent,
                isAncestor: isAncestor,
                icon: icon
            ))

            if isExpanded {
                let children = treeChildrenCache[path] ?? []
                for child in children {
                    appendNode(child, depth: depth + 1)
                }
            }
        }

        appendNode(root, depth: 0)
        return result
    }

    // MARK: - Miller Columns

    public func ensureColumnsLoaded() {
        guard let tab = currentTab else { return }
        let segments = breadcrumbSegments(for: tab.currentDir)
        let dirsToLoad = segments.suffix(5).map(\.1)
        for dir in dirsToLoad {
            requestColumnDir(dir)
        }
    }

    public func requestColumnDir(_ dir: URL) {
        let std = dir.standardizedFileURL
        if columnCache[std] != nil || columnRequested.contains(std) { return }
        columnRequested.insert(std)
        let worker = fsWorker
        let showHidden = currentTab?.showHidden ?? false
        Task.detached(priority: .userInitiated) {
            let entries: [FileEntry]
            if RemoteVolumeGuard.isNetworkFilesystem(at: std) {
                entries = (try? await withThrowingTaskGroup(of: [FileEntry].self) { group in
                    group.addTask {
                        try await worker.listDirectory(at: std)
                    }
                    group.addTask {
                        try await Task.sleep(nanoseconds: 4_000_000_000)
                        throw RemoteVolumeError.timedOut
                    }
                    guard let first = try await group.next() else {
                        throw RemoteVolumeError.timedOut
                    }
                    group.cancelAll()
                    return first
                }) ?? []
            } else {
                entries = (try? await worker.listDirectory(at: std)) ?? []
            }
            let filtered = entries
                .filter { showHidden || !$0.isHidden }
                .sorted { a, b in
                    if a.isDir != b.isDir { return a.isDir && !b.isDir }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.columnRequested.remove(std)
                self.columnCache[std] = filtered
            }
        }
    }
}
