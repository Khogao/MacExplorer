import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Selection & Sorting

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

    public func selectRow(_ row: Int, command: Bool = false, shift: Bool = false) {
        guard activeTabIndex < tabs.count else { return }
        folderTreeFocused = false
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

    public func activateFocusedEntry() {
        guard let entry = currentTab?.focusedEntry else { return }
        activateEntry(entry)
    }

    public func activateEntry(_ entry: FileEntry) {
        folderTreeFocused = false
        if entry.isCloudOnly {
            downloadCloudItem(at: entry.path, displayName: entry.name)
        } else if entry.isDir {
            navigate(to: entry.path)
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
