import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Everything-Style Global Search

    func startBackgroundIndexer() {
        let indexer = searchIndexer
        let onProgress: @Sendable (Int) -> Void = { [weak self] partialCount in
            Task { @MainActor in
                self?.indexedCount = partialCount
            }
        }
        Task.detached(priority: .utility) { [weak self] in
            let count = await indexer.buildIndex(onProgress: onProgress)
            await MainActor.run { [weak self] in
                self?.indexedCount = count
                self?.indexMode = .hybridReady
            }
        }
    }

    public func openSearchOverlay() {
        searchOverlayOpen = true
        searchSelectedIndex = 0
        if !searchQuery.isEmpty {
            runGlobalSearch(searchQuery)
        }
    }

    public func closeSearchOverlay() {
        searchOverlayOpen = false
    }

    public func setSearchMode(_ mode: GlobalSearchMode) {
        searchMode = mode
        searchSelectedIndex = 0
        runGlobalSearch(searchQuery)
    }

    public func runGlobalSearch(_ query: String) {
        searchQuery = query
        searchSelectedIndex = 0
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            searchResults = []
            contentSearchResults = []
            searchElapsedMs = 0
            return
        }

        // If the user types a pure file-type query (e.g. "video files", "phim", "pdf") while on
        // In-File Content, route seamlessly to recursive This Folder search so they see matching files.
        let parsedType = SearchIndexer.parseFileTypeQuery(trimmed)
        if searchMode == .content, parsedType.kind != nil, parsedType.remainingTokens.isEmpty {
            searchMode = .currentFolder
        }

        switch searchMode {
        case .currentFolder:
            guard let dir = currentTab?.currentDir else { return }
            searchTask = Task.detached(priority: .userInitiated) {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                // Stop the Rust walk as soon as a newer keystroke cancels this task.
                let token = RustCancelToken()
                let (results, elapsed) = await withTaskCancellationHandler {
                    SearchIndexer.searchInDirectory(dir, query: trimmed, limit: 1000, cancelToken: token)
                } onCancel: {
                    token.cancel()
                }
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.searchQuery == query, self.searchMode == .currentFolder else { return }
                    self.searchResults = results
                    self.searchCheckedPaths = []
                    self.searchElapsedMs = elapsed
                    self.searchSelectedIndex = 0
                }
            }
        case .filename:
            let indexer = searchIndexer
            searchTask = Task.detached(priority: .userInitiated) {
                let (results, elapsed) = await indexer.search(query: trimmed, limit: 250)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.searchQuery == query, self.searchMode == .filename else { return }
                    self.searchResults = results
                    self.searchCheckedPaths = []
                    self.searchElapsedMs = elapsed
                    self.searchSelectedIndex = 0
                }
            }
        case .content:
            guard let dir = currentTab?.currentDir else { return }
            let engine = contentSearch
            searchTask = Task.detached(priority: .userInitiated) {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                let (hits, elapsed) = await engine.search(query: trimmed, in: dir, limit: 120)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.searchQuery == query, self.searchMode == .content else { return }
                    self.contentSearchResults = hits
                    self.searchElapsedMs = elapsed
                    self.searchSelectedIndex = 0
                }
            }
        }
    }

    public func jumpToContentHit(_ hit: ContentSearchHit) {
        searchOverlayOpen = false
        navigate(to: hit.url.deletingLastPathComponent(), selectAfterLoad: hit.url)
    }

    public func detectLocalAIModels() {
        detectingLocalAI = true
        let assistant = aiAssistant
        Task.detached(priority: .userInitiated) {
            let found = await assistant.discoverLocalModels()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.detectingLocalAI = false
                self.discoveredLocalModels = found
                if let first = found.first {
                    self.aiConfig.provider = .localOpenAI
                    self.aiConfig.localEndpoint = first.endpoint
                    self.aiConfig.localModel = first.model
                    self.showToast("Found \(found.count) local model(s) (\(first.runtimeLabel))")
                } else {
                    self.showToast("No local LLM servers detected on ports 11434/1234/8080/8000", isError: false)
                }
            }
        }
    }

    public func jumpToSearchResult(_ item: SearchResultItem) {
        searchOverlayOpen = false
        if item.isDir {
            navigate(to: item.url)
        } else {
            navigate(to: item.url.deletingLastPathComponent(), selectAfterLoad: item.url)
        }
    }

    public func setSearchOverlaySize(width: CGFloat, height: CGFloat) {
        let clampedW = min(max(width, 560), 1280)
        let clampedH = min(max(height, 300), 820)
        searchOverlayWidth = clampedW
        searchOverlayHeight = clampedH
        UserDefaults.standard.set(Double(clampedW), forKey: "ui.searchOverlayWidth")
        UserDefaults.standard.set(Double(clampedH), forKey: "ui.searchOverlayHeight")
    }

    public func resetSearchOverlaySize() {
        setSearchOverlaySize(width: 760, height: 460)
    }

    public func toggleSearchCheck(_ item: SearchResultItem) {
        guard !item.isDir else { return }
        let key = item.url.path
        if searchCheckedPaths.contains(key) {
            searchCheckedPaths.remove(key)
        } else {
            searchCheckedPaths.insert(key)
        }
    }

    public var searchFileResults: [SearchResultItem] {
        searchResults.filter { !$0.isDir }
    }

    public var allSearchFilesChecked: Bool {
        let files = searchFileResults
        return !files.isEmpty && files.allSatisfy { searchCheckedPaths.contains($0.url.path) }
    }

    public func toggleSelectAllSearchFiles() {
        let files = searchFileResults
        if allSearchFilesChecked {
            searchCheckedPaths.removeAll()
        } else {
            searchCheckedPaths = Set(files.map { $0.url.path })
        }
    }

    func selectedSearchExportItems() -> [SearchResultItem] {
        let files = searchFileResults
        if searchCheckedPaths.isEmpty {
            return files
        }
        return files.filter { searchCheckedPaths.contains($0.url.path) }
    }

    func sanitizedSearchExportSlug() -> String {
        let raw = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = raw.lowercased().map { ch -> Character in
            (ch.isLetter || ch.isNumber) ? ch : "-"
        }
        let collapsed = String(allowed)
            .split(separator: "-")
            .joined(separator: "-")
        return collapsed.isEmpty ? "search-results" : String(collapsed.prefix(40))
    }

    public func exportSearchResultsAsM3U8() {
        let items = selectedSearchExportItems()
        guard !items.isEmpty else {
            showToast("No files to export to playlist", isError: true)
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export Playlist (.m3u8)"
        panel.nameFieldStringValue = "\(sanitizedSearchExportSlug())-playlist.m3u8"
        panel.directoryURL = currentTab?.currentDir
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let content = PowerToolsEngine.generateM3U8Playlist(items: items)
        let savedInCurrentDir = dest.deletingLastPathComponent().standardizedFileURL == currentTab?.currentDir.standardizedFileURL
        let files = items.filter { !$0.isDir }
        let skippedCloud = files.filter { PowerToolsEngine.isICloudPlaceholder($0.url) }.count
        let count = files.count - skippedCloud
        let cloudNote = skippedCloud == 0 ? "" : " · skipped \(skippedCloud) not downloaded from iCloud"
        Task.detached(priority: .userInitiated) {
            do {
                try content.write(to: dest, atomically: true, encoding: .utf8)
                await MainActor.run { [weak self] in
                    self?.showToast("Saved playlist (\(count) files) → \(dest.lastPathComponent)\(cloudNote)")
                    if savedInCurrentDir { self?.reload() }
                }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.showToast("Export playlist failed: \(msg)", isError: true)
                }
            }
        }
    }

    public func exportSearchResultsAsHTML() {
        let items = selectedSearchExportItems()
        guard !items.isEmpty else {
            showToast("No files to export to HTML list", isError: true)
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export HTML File List"
        panel.nameFieldStringValue = "\(sanitizedSearchExportSlug())-list.html"
        panel.directoryURL = currentTab?.currentDir
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let folderTitle = currentTab?.title ?? "Search Results"
        let query = searchQuery
        let baseDir = currentTab?.currentDir
        let content = PowerToolsEngine.generateHTMLFileList(
            title: "\(folderTitle) — \(query)",
            query: query,
            baseDir: baseDir,
            items: items
        )
        let savedInCurrentDir = dest.deletingLastPathComponent().standardizedFileURL == currentTab?.currentDir.standardizedFileURL
        let count = items.count
        Task.detached(priority: .userInitiated) {
            do {
                try content.write(to: dest, atomically: true, encoding: .utf8)
                await MainActor.run { [weak self] in
                    self?.showToast("Saved HTML list (\(count) files) → \(dest.lastPathComponent)")
                    if savedInCurrentDir { self?.reload() }
                }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.showToast("Export HTML failed: \(msg)", isError: true)
                }
            }
        }
    }
}
