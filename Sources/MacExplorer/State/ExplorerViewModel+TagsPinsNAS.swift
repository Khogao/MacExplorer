import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Tags, Pins & NAS

    public func tag(for url: URL) -> FinderTag? {
        userStore.tag(for: url)
    }

    public func setTag(_ tag: FinderTag?, for paths: [URL]) {
        guard !paths.isEmpty else { return }
        do {
            try userStore.setTags(paths: paths, tag: tag)
            tagVersion &+= 1
            if let tag {
                showToast("Tagged \(paths.count) item(s) as \(tag.label)")
            } else {
                showToast("Cleared tag on \(paths.count) item(s)")
            }
            if let activeTag = activeTagView {
                openTagView(activeTag)
            }
        } catch {
            showToast("Cannot save tag: \(error.localizedDescription)", isError: true)
        }
    }

    public func openTagView(_ tag: FinderTag) {
        guard activeTabIndex < tabs.count else { return }
        activeTagView = tag
        let paths = userStore.paths(with: tag)
        let tabID = tabs[activeTabIndex].id
        let gen = tabs[activeTabIndex].resetForLoad()
        let worker = fsWorker
        Task.detached {
            let entries = await worker.listEntries(for: paths)
            await MainActor.run { [weak self] in
                guard let self,
                      let idx = self.tabs.firstIndex(where: { $0.id == tabID }),
                      self.tabs[idx].loadGen == gen else { return }
                self.tabs[idx].entries = entries
                self.tabs[idx].loading = false
                self.tabs[idx].rebuildView()
            }
        }
    }

    public func togglePin(_ url: URL) {
        do {
            let pinned = try userStore.togglePin(url)
            pinnedFolders = userStore.pinnedFolders
            showToast(pinned ? "Pinned '\(url.lastPathComponent)' to Favorites" : "Unpinned '\(url.lastPathComponent)'")
        } catch {
            showToast("Cannot update pin: \(error.localizedDescription)", isError: true)
        }
    }

    public func isPinned(_ url: URL) -> Bool {
        userStore.isPinned(url)
    }

    public func openConnectNASModal() {
        nasLabelDraft = ""
        nasAddressDraft = "smb://"
        connectNASModalOpen = true
    }

    public func commitConnectNAS() {
        switch normalizeSMBAddress(nasAddressDraft) {
        case .success(let smb):
            let label = nasLabelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalLabel = label.isEmpty ? smb.replacingOccurrences(of: "smb://", with: "") : label
            try? userStore.addNetworkLocation(label: finalLabel, address: smb)
            networkLocations = userStore.networkLocations
            connectNASModalOpen = false
            MacSystemActions.openSMBAddress(smb)
            showToast("Connecting to \(smb)…")
        case .failure(let err):
            showToast(err, isError: true)
        }
    }

    public func removeNetworkLocation(_ address: String) {
        try? userStore.removeNetworkLocation(address: address)
        networkLocations = userStore.networkLocations
    }
}
