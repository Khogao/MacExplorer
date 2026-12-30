import Foundation
import SwiftUI
import AppKit
import AVFoundation

public enum ArrowDirection: Sendable {
    case left
    case right
    case up
    case down
}

extension ExplorerViewModel {
    // MARK: - Selection & Sorting

    /// Computes the exact column count for a responsive grid view so visual columns
    /// and Up/Down arrow-key row strides always match 1:1.
    public static func gridColumnCount(
        forWidth width: CGFloat,
        minCardWidth: CGFloat = 118,
        spacing: CGFloat = 10,
        horizontalPadding: CGFloat = 24
    ) -> Int {
        let usable = max(0, width - horizontalPadding)
        return max(1, Int((usable + spacing) / (minCardWidth + spacing)))
    }

    public func setFilterText(_ text: String) {
        guard activeTabIndex < tabs.count else { return }
        guard tabs[activeTabIndex].filterText != text else { return }
        tabs[activeTabIndex].filterText = text
        tabs[activeTabIndex].rebuildView()
    }

    public func setSort(_ key: SortKey) {
        guard activeTabIndex < tabs.count else { return }
        if tabs[activeTabIndex].sortKey == key {
            tabs[activeTabIndex].sortOrder = tabs[activeTabIndex].sortOrder.toggled
        } else {
            tabs[activeTabIndex].sortKey = key
            tabs[activeTabIndex].sortOrder = (key == .size || key == .modified) ? .desc : .asc
        }
        tabs[activeTabIndex].rebuildView()
        persistCurrentFolderPreference()
    }

    /// Resigns AppKit firstResponder from any toolbar/read-only text view (such as the
    /// auto-focused Filter TextField or selectable preview text) so keyboard navigation works immediately.
    public func resignTextInputFocus() {
        guard renameState == nil, !editingAddress else { return }
        if let window = NSApp?.keyWindow ?? NSApp?.mainWindow,
           let responder = window.firstResponder,
           responder is NSTextView || responder is NSTextField {
            window.makeFirstResponder(nil)
        }
    }

    public func selectRow(_ row: Int, command: Bool = false, shift: Bool = false) {
        guard activeTabIndex < tabs.count else { return }
        folderTreeFocused = false
        resignTextInputFocus()
        if shift {
            tabs[activeTabIndex].selectRange(row: row)
        } else if command {
            tabs[activeTabIndex].toggleSelect(row: row)
        } else {
            tabs[activeTabIndex].selectSingle(row: row)
        }
        syncPreviewWithFocus()
    }

    public func selectAll() {
        guard activeTabIndex < tabs.count else { return }
        tabs[activeTabIndex].selectedPaths = Set(tabs[activeTabIndex].filteredEntries.map(\.path))
    }

    public func clearSelection() {
        guard activeTabIndex < tabs.count else { return }
        guard !tabs[activeTabIndex].selectedPaths.isEmpty || tabs[activeTabIndex].focusedIndex != nil else { return }
        tabs[activeTabIndex].selectedPaths.removeAll()
        tabs[activeTabIndex].focusedIndex = nil
        tabs[activeTabIndex].anchorIndex = nil
        clearPreview()
    }

    public func applyMarqueeSelection(_ intersected: Set<URL>, baseline: Set<URL>, additive: Bool) {
        guard activeTabIndex < tabs.count else { return }
        let next = additive ? baseline.union(intersected) : intersected
        tabs[activeTabIndex].selectedPaths = next
        if let firstIdx = tabs[activeTabIndex].filteredEntries.firstIndex(where: { next.contains($0.path) }) {
            tabs[activeTabIndex].focusedIndex = firstIdx
            tabs[activeTabIndex].anchorIndex = firstIdx
        } else if !additive {
            tabs[activeTabIndex].focusedIndex = nil
            tabs[activeTabIndex].anchorIndex = nil
        }
    }

    public func moveSelection(delta: Int, extend: Bool = false) {
        guard activeTabIndex < tabs.count else { return }
        let count = tabs[activeTabIndex].filteredEntries.count
        guard count > 0 else { return }
        let nextRow: Int
        if let cur = tabs[activeTabIndex].focusedIndex {
            nextRow = max(0, min(count - 1, cur + delta))
        } else {
            nextRow = delta >= 0 ? 0 : count - 1
        }
        selectRow(nextRow, command: false, shift: extend)
    }

    /// Unified arrow-key navigation across all view modes (Details, Grid/Thumbnail, Miller Columns, Photos Library).
    /// Returns `true` when the arrow key was handled.
    @discardableResult
    public func handleArrowKey(_ direction: ArrowDirection, shift: Bool = false) -> Bool {
        guard let tab = currentTab else { return false }

        // Photos Library grid mode
        if tab.isPhotosLibrary {
            let stride = max(1, photoGridColumnCount)
            switch direction {
            case .left:  movePhotoSelection(delta: -1)
            case .right: movePhotoSelection(delta: 1)
            case .up:    movePhotoSelection(delta: -stride)
            case .down:  movePhotoSelection(delta: stride)
            }
            return true
        }

        switch tab.viewMode {
        case .grid:
            let stride = max(1, gridColumnCount)
            switch direction {
            case .left:  moveSelection(delta: -1, extend: shift)
            case .right: moveSelection(delta: 1, extend: shift)
            case .up:    moveSelection(delta: -stride, extend: shift)
            case .down:  moveSelection(delta: stride, extend: shift)
            }
            return true

        case .columns:
            switch direction {
            case .up:
                moveSelection(delta: -1, extend: shift)
                return true
            case .down:
                moveSelection(delta: 1, extend: shift)
                return true
            case .left:
                if !shift && !quickLookOpen {
                    goUp()
                    return true
                }
                return false
            case .right:
                if !shift && !quickLookOpen, let focused = tab.focusedEntry, focused.isDir {
                    navigate(to: focused.path)
                    return true
                }
                return false
            }

        case .details:
            switch direction {
            case .up:
                moveSelection(delta: -1, extend: shift)
                return true
            case .down:
                moveSelection(delta: 1, extend: shift)
                return true
            case .left, .right:
                return false
            }
        }
    }

    public func activateFocusedEntry() {
        guard let entry = currentTab?.focusedEntry else { return }
        activateEntry(entry)
    }

    public func openURLOrVirtualEntry(_ url: URL) {
        if let (archiveURL, innerPath) = ArchiveEngine.parseVirtualURL(url), !innerPath.isEmpty {
            let name = (innerPath as NSString).lastPathComponent
            openVirtualArchiveEntry(archiveURL: archiveURL, innerPath: innerPath, displayName: name)
        } else {
            MacSystemActions.openDefault(url)
        }
    }

    private func openVirtualArchiveEntry(archiveURL: URL, innerPath: String, displayName: String) {
        let archive = archiveEngine
        showToast("Opening \(displayName) from \(archiveURL.lastPathComponent)…")
        Task.detached(priority: .userInitiated) {
            do {
                let tmpDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("MacExplorerArchiveOpen", isDirectory: true)
                try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                let extracted = try await archive.extractSingleEntry(innerPath, from: archiveURL, into: tmpDir)
                await MainActor.run {
                    MacSystemActions.openDefault(extracted)
                }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.showToast("Cannot open \(displayName): \(msg)", isError: true)
                }
            }
        }
    }

    public func activateEntry(_ entry: FileEntry) {
        folderTreeFocused = false
        resignTextInputFocus()
        if let (archiveURL, innerPath) = ArchiveEngine.parseVirtualURL(entry.path) {
            if entry.isDir {
                navigate(to: entry.path)
            } else {
                openVirtualArchiveEntry(archiveURL: archiveURL, innerPath: innerPath, displayName: entry.name)
            }
            return
        }
        if entry.isCloudOnly {
            downloadCloudItem(at: entry.path, displayName: entry.name)
        } else if entry.isDir {
            navigate(to: entry.path)
        } else if ArchiveEngine.isSupportedArchive(url: entry.path) {
            navigate(to: ArchiveEngine.virtualURL(archiveURL: entry.path, innerPath: ""))
        } else if entry.extensionLower == "photoslibrary" || entry.extensionLower == "migratedphotolibrary" {
            openPhotosLibrary()
        } else {
            MacSystemActions.openDefault(entry.path)
        }
    }

    public func downloadCloudItem(at url: URL, displayName: String) {
        let expectedParent = url.deletingLastPathComponent().standardizedFileURL
        showToast("Downloading \(displayName) from iCloud…")
        Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: url)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                await MainActor.run { [weak self] in
                    guard let self, self.currentTab?.currentDir.standardizedFileURL == expectedParent else { return }
                    self.reload()
                }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.showToast("iCloud download failed: \(msg)", isError: true)
                }
            }
        }
    }
}
