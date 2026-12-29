import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Power Tools (OCR, Image Convert, SHA-256, Storage Breakdown, Batch Rename, Dual-Pane)

    public func computePropertiesSHA256(for url: URL) {
        propertiesSHA256Loading = true
        Task.detached(priority: .userInitiated) {
            do {
                let hash = try await PowerToolsEngine.computeSHA256(for: url)
                await MainActor.run { [weak self] in
                    guard let self, self.propertiesModal?.path == url else { return }
                    self.propertiesSHA256 = hash
                    self.propertiesSHA256Loading = false
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.propertiesSHA256Loading = false
                    self?.showToast("SHA-256 failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func copyOCRTextFromImage(url: URL) {
        let name = url.lastPathComponent
        showToast("Running offline OCR on \(name)…")
        Task.detached(priority: .userInitiated) {
            do {
                guard let img = NSImage(contentsOf: url) else {
                    throw "Cannot decode image"
                }
                let text = try await PowerToolsEngine.recognizeText(in: img)
                await MainActor.run { [weak self] in
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        self?.showToast("No text found in \(name)")
                    } else {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(trimmed, forType: .string)
                        let lines = trimmed.components(separatedBy: .newlines).count
                        self?.showToast("Copied OCR text (\(lines) line\(lines == 1 ? "" : "s")) to clipboard")
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("OCR failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func copyOCRTextFromPhotoAsset(_ asset: PhotoAssetItem) {
        let assetID = asset.id
        let name = asset.filename
        showToast("Running offline OCR on \(name)…")
        Task.detached(priority: .userInitiated) {
            do {
                guard let img = await PhotoLibraryEngine.shared.loadFullImage(for: assetID, maxDimension: 2600) else {
                    throw "Could not load photo"
                }
                let text = try await PowerToolsEngine.recognizeText(in: img)
                await MainActor.run { [weak self] in
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        self?.showToast("No text found in \(name)")
                    } else {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(trimmed, forType: .string)
                        let lines = trimmed.components(separatedBy: .newlines).count
                        self?.showToast("Copied OCR text (\(lines) line\(lines == 1 ? "" : "s")) to clipboard")
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("OCR failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func convertImageFile(_ url: URL, format: ImageExportFormat, stripMetadata: Bool) {
        Task.detached(priority: .userInitiated) {
            do {
                let out = try await PowerToolsEngine.convertImage(
                    sourceURL: url,
                    format: format,
                    stripMetadata: stripMetadata
                )
                await MainActor.run { [weak self] in
                    let suffix = stripMetadata ? " (metadata stripped)" : ""
                    self?.showToast("Saved \(out.lastPathComponent)\(suffix)")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Convert failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func openStorageBreakdown(for dir: URL? = nil) {
        let target = (dir ?? currentTab?.currentDir ?? FileManager.default.homeDirectoryForCurrentUser).standardizedFileURL
        storageScanTask?.cancel()
        duplicatesScanTask?.cancel()
        storageScanDir = target
        storageShowDuplicatesTab = false
        storageItems = []
        duplicateGroups = []
        storageScanning = true
        duplicatesScanning = false
        storageModalOpen = true
        storageScanTask = Task.detached(priority: .userInitiated) {
            let items = await PowerToolsEngine.scanStorage(at: target)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.storageScanDir == target else { return }
                self.storageItems = items
                self.storageScanning = false
            }
        }
    }

    public func scanDuplicatesInStorageDir() {
        guard let target = storageScanDir ?? currentTab?.currentDir.standardizedFileURL else { return }
        duplicatesScanTask?.cancel()
        duplicatesScanning = true
        duplicateGroups = []
        duplicatesScanTask = Task.detached(priority: .userInitiated) {
            let groups = await RustCoreBridge.findDuplicates(at: target, minBytes: 1024, maxGroups: 200)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.storageScanDir == target else { return }
                self.duplicateGroups = groups
                self.duplicatesScanning = false
            }
        }
    }

    public func trashDuplicateFile(_ url: URL) {
        let worker = fsWorker
        let name = url.lastPathComponent
        Task.detached(priority: .userInitiated) {
            do {
                _ = try await worker.trashItems([url])
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.showToast("Moved duplicate \(name) to Trash")
                    self.scanDuplicatesInStorageDir()
                    self.reload()
                }
            } catch {
                let errText = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.showToast("Cannot trash \(name): \(errText)", isError: true)
                }
            }
        }
    }

    public func closeStorageModal() {
        storageScanTask?.cancel()
        storageScanTask = nil
        duplicatesScanTask?.cancel()
        duplicatesScanTask = nil
        storageScanning = false
        duplicatesScanning = false
        storageModalOpen = false
    }

    public func openBatchRename(for paths: [URL]? = nil) {
        let list = paths ?? selectedPathsList()
        guard list.count >= 2 else {
            showToast("Select at least 2 items for Batch Rename")
            return
        }
        batchRenameTargets = list
        batchRenameMode = .findReplace
        batchFindText = ""
        batchReplaceText = ""
        batchPrefixText = ""
        batchSuffixText = ""
        batchBaseName = ""
        batchStartNumber = 1
        batchPadDigits = 3
        batchCaseStyle = .lower
        batchRenameModalOpen = true
    }

    public func batchRenamePreviewRows() -> [BatchRenamePreviewRow] {
        PowerToolsEngine.computeBatchRenamePreview(
            targets: batchRenameTargets,
            mode: batchRenameMode,
            findText: batchFindText,
            replaceText: batchReplaceText,
            prefixText: batchPrefixText,
            suffixText: batchSuffixText,
            baseName: batchBaseName,
            startNumber: batchStartNumber,
            padDigits: batchPadDigits,
            caseStyle: batchCaseStyle
        )
    }

    public func applyBatchRename(rows: [BatchRenamePreviewRow]) {
        let changes = rows.filter { $0.isChanged && !$0.hasConflict }
        guard !changes.isEmpty else { return }
        batchRenameModalOpen = false
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var undoSteps: [AIUndoStep] = []
            var renamed = 0
            for row in changes {
                let dst = row.source.deletingLastPathComponent().appendingPathComponent(row.proposedName)
                guard !fm.fileExists(atPath: dst.path) else { continue }
                if (try? fm.moveItem(at: row.source, to: dst)) != nil {
                    undoSteps.append(.moveBack(from: dst, to: row.source))
                    renamed += 1
                }
            }
            let count = renamed
            let steps = undoSteps.reversed()
            await MainActor.run { [weak self] in
                guard let self else { return }
                if !steps.isEmpty {
                    self.pushUndoBatch(AIUndoBatch(summary: "Batch Rename \(count) item(s)", steps: Array(steps)))
                }
                self.showToast("Renamed \(count) item(s) — press ⌘Z to undo")
                self.reload()
            }
        }
    }

    public func toggleSplitPane() {
        if showSplitPane {
            let keepSecondary = (activePane == .secondary)
            let secDir = secondaryDir
            let secSel = secondarySelectedPath

            showSplitPane = false
            if activePane == .secondary {
                activePane = .primary
            }
            showDualPaneDiff = false
            dualPaneDiffOnlyChanges = false
            dualPaneDiffCache = nil

            // Keep whichever pane was active when closing Dual-Pane
            if keepSecondary, currentTab?.currentDir.standardizedFileURL != secDir.standardizedFileURL {
                navigate(to: secDir, selectAfterLoad: secSel)
            }
        } else {
            showSplitPane = true
            activePane = .primary
            let startDir = currentTab?.currentDir ?? FileManager.default.homeDirectoryForCurrentUser
            loadSecondaryDirectory(startDir)
        }
    }

    public var dualPaneDiffSummary: PowerToolsEngine.FolderDiffSummary? {
        guard showSplitPane && showDualPaneDiff else { return nil }
        let left = currentTab?.entries ?? []
        let right = secondaryEntries
        // Unchanged listings share their array storage, so this equality check is O(1) in the common case.
        if let cache = dualPaneDiffCache, cache.left == left, cache.right == right {
            return cache.summary
        }
        let summary = PowerToolsEngine.compareFolders(left: left, right: right)
        dualPaneDiffCache = (left: left, right: right, summary: summary)
        return summary
    }

    public func toggleDualPaneDiff() {
        showDualPaneDiff.toggle()
        if !showDualPaneDiff {
            dualPaneDiffOnlyChanges = false
            dualPaneDiffCache = nil
        } else if currentTab?.currentDir.standardizedFileURL == secondaryDir.standardizedFileURL {
            showToast("Same folder in both panes — navigate one pane to compare")
        }
    }

    public func syncMissingToRightPane() {
        guard let summary = dualPaneDiffSummary, let leftEntries = currentTab?.entries else { return }
        let sources = leftEntries
            .filter {
                summary.leftStatuses[$0.path] == .leftOnly
            }
            .map(\.path)
        guard !sources.isEmpty else {
            showToast("Right pane has every item from the left")
            return
        }
        enqueueTransfer(
            mode: .copy,
            sources: sources,
            destDir: secondaryDir,
            clearClipboardOnSuccess: false,
            reloadSecondary: true
        )
    }

    public func syncMissingToLeftPane() {
        guard let summary = dualPaneDiffSummary, let leftDir = currentTab?.currentDir else { return }
        let sources = secondaryEntries
            .filter {
                summary.rightStatuses[$0.path] == .rightOnly
            }
            .map(\.path)
        guard !sources.isEmpty else {
            showToast("Left pane has every item from the right")
            return
        }
        enqueueTransfer(
            mode: .copy,
            sources: sources,
            destDir: leftDir,
            clearClipboardOnSuccess: false,
            reloadSecondary: false
        )
    }

    public func navigateSecondary(to url: URL) {
        let std = url.standardizedFileURL
        if std != secondaryDir {
            secondaryHistory.append(secondaryDir)
            if secondaryHistory.count > 50 { secondaryHistory.removeFirst() }
        }
        loadSecondaryDirectory(std)
    }

    public func secondaryGoBack() {
        guard let prev = secondaryHistory.popLast() else { return }
        loadSecondaryDirectory(prev)
    }

    public func secondaryGoUp() {
        guard secondaryDir.path != "/" else { return }
        navigateSecondary(to: secondaryDir.deletingLastPathComponent())
    }

    public func syncSecondaryToPrimary() {
        guard let dir = currentTab?.currentDir else { return }
        navigateSecondary(to: dir)
    }

    public func copySelectedToSecondaryPane() {
        let sources = selectedPathsList()
        guard !sources.isEmpty else {
            showToast("Select file(s) in the left pane first")
            return
        }
        enqueueTransfer(
            mode: .copy,
            sources: sources,
            destDir: secondaryDir,
            clearClipboardOnSuccess: false,
            reloadSecondary: true
        )
    }

    func loadSecondaryDirectory(_ dir: URL) {
        secondaryDir = dir.standardizedFileURL
        secondaryLoading = true
        secondarySelectedPath = nil
        let worker = fsWorker
        let showHidden = currentTab?.showHidden ?? false
        Task.detached(priority: .userInitiated) {
            do {
                var items = try await worker.listDirectory(at: dir)
                if !showHidden {
                    items = items.filter { !$0.isHidden }
                }
                items.sort { a, b in
                    if a.isDir != b.isDir { return a.isDir && !b.isDir }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
                let finalItems = items
                await MainActor.run { [weak self] in
                    guard let self, self.secondaryDir == dir.standardizedFileURL else { return }
                    self.secondaryEntries = finalItems
                    self.secondaryLoading = false
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.secondaryLoading = false
                }
            }
        }
    }

    public func copyPath(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.path, forType: .string)
        showToast("Copied path to clipboard")
    }

    public func copyList(_ urls: [URL], style: PowerToolsEngine.CopyListStyle) {
        guard !urls.isEmpty else { return }
        // Same order as the file list on screen; the selection itself is an unordered set.
        let shown = currentTab?.filteredEntries.map(\.path) ?? []
        let rank = Dictionary(shown.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = urls.enumerated()
            .sorted { (rank[$0.element] ?? Int.max, $0.offset) < (rank[$1.element] ?? Int.max, $1.offset) }
            .map(\.element)
        let text = PowerToolsEngine.formatCopyList(urls: ordered, style: style)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        let unit: String
        switch style {
        case .filenames: unit = urls.count == 1 ? "filename" : "filenames"
        case .fullPaths: unit = urls.count == 1 ? "path" : "paths"
        case .markdownLinks: unit = urls.count == 1 ? "Markdown link" : "Markdown links"
        }
        showToast("Copied \(urls.count) \(unit)")
    }

    public func openTerminalHere(dir: URL? = nil) {
        let target = dir ?? currentTab?.currentDir ?? FileManager.default.homeDirectoryForCurrentUser
        MacSystemActions.openTerminal(at: target)
    }

    public func selectedPathsList() -> [URL] {
        guard let tab = currentTab else { return [] }
        if !tab.selectedPaths.isEmpty {
            return Array(tab.selectedPaths)
        }
        if let focused = tab.focusedEntry {
            return [focused.path]
        }
        return []
    }
}
