import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Tabs

    public func openNewTab(dir: URL? = nil) {
        let target = (dir ?? currentTab?.currentDir ?? FileManager.default.homeDirectoryForCurrentUser).standardizedFileURL
        let id = nextTabID
        nextTabID &+= 1
        let tab = TabState(id: id, initialDir: target)
        tabs.append(tab)
        activeTabIndex = tabs.count - 1
        activeTagView = nil
        applySavedFolderPreference(for: target, tabIndex: activeTabIndex)
        loadDirectory(forTabID: id, genID: tab.loadGen, url: target)
        clearPreview()
    }

    public func selectTab(index: Int) {
        guard index >= 0, index < tabs.count else { return }
        activeTabIndex = index
        editingAddress = false
        renameState = nil
        syncFolderTreeToCurrentDir()
        if tabs[index].viewMode == .columns {
            ensureColumnsLoaded()
        }
        syncPreviewWithFocus()
    }

    public func closeTab(index: Int) {
        guard tabs.count > 1, index >= 0, index < tabs.count else { return }
        tabs.remove(at: index)
        if index < activeTabIndex {
            activeTabIndex -= 1
        } else if activeTabIndex >= tabs.count {
            activeTabIndex = tabs.count - 1
        }
        syncFolderTreeToCurrentDir()
        if let tab = currentTab, tab.viewMode == .columns {
            ensureColumnsLoaded()
        }
        syncPreviewWithFocus()
    }

    public func closeActiveTab() {
        closeTab(index: activeTabIndex)
    }

    // MARK: - Navigation

    public func navigate(to rawURL: URL, selectAfterLoad: URL? = nil) {
        guard activeTabIndex < tabs.count else { return }
        let url = rawURL.standardizedFileURL
        activeTagView = nil
        tabs[activeTabIndex].isPhotosLibrary = false
        clearSelectedPhoto()
        editingAddress = false
        renameState = nil
        let tabID = tabs[activeTabIndex].id
        let gen = tabs[activeTabIndex].navigateTo(url)
        applySavedFolderPreference(for: url, tabIndex: activeTabIndex)
        loadDirectory(forTabID: tabID, genID: gen, url: url, selectAfterLoad: selectAfterLoad)
        clearPreview()
    }

    public func goBack() {
        guard activeTabIndex < tabs.count else { return }
        if tabs[activeTabIndex].isPhotosLibrary {
            closePhotosLibrary()
            return
        }
        activeTagView = nil
        if let (url, gen) = tabs[activeTabIndex].goBack() {
            applySavedFolderPreference(for: url, tabIndex: activeTabIndex)
            loadDirectory(forTabID: tabs[activeTabIndex].id, genID: gen, url: url)
            clearPreview()
        }
    }

    public func goForward() {
        guard activeTabIndex < tabs.count else { return }
        activeTagView = nil
        if let (url, gen) = tabs[activeTabIndex].goForward() {
            applySavedFolderPreference(for: url, tabIndex: activeTabIndex)
            loadDirectory(forTabID: tabs[activeTabIndex].id, genID: gen, url: url)
            clearPreview()
        }
    }

    public func goUp() {
        guard activeTabIndex < tabs.count else { return }
        activeTagView = nil
        if let (url, gen) = tabs[activeTabIndex].goUp() {
            applySavedFolderPreference(for: url, tabIndex: activeTabIndex)
            loadDirectory(forTabID: tabs[activeTabIndex].id, genID: gen, url: url)
            clearPreview()
        }
    }

    public func reload() {
        columnCache.removeAll()
        columnRequested.removeAll()
        invalidateFolderTreeCache()
        if let tag = activeTagView {
            openTagView(tag)
            return
        }
        guard activeTabIndex < tabs.count else { return }
        let url = tabs[activeTabIndex].currentDir
        let gen = tabs[activeTabIndex].resetForLoad()
        loadDirectory(forTabID: tabs[activeTabIndex].id, genID: gen, url: url)
        refreshVolumes()
    }

    public func invalidateFolderTreeCache() {
        treeChildrenCache.removeAll()
        treeLoadingPaths.removeAll()
        if showFolderTree {
            for expandedPath in treeExpandedPaths {
                loadTreeChildrenIfNeeded(for: URL(fileURLWithPath: expandedPath))
            }
            syncFolderTreeToCurrentDir()
        }
    }

    public func startEditingAddress() {
        guard let tab = currentTab else { return }
        addressDraft = tab.currentDir.path
        editingAddress = true
    }

    public func commitAddressBar() {
        let raw = addressDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingAddress = false
        guard !raw.isEmpty else { return }

        if raw.lowercased().hasPrefix("smb://") || raw.hasPrefix("\\\\") {
            switch normalizeSMBAddress(raw) {
            case .success(let smb):
                MacSystemActions.openSMBAddress(smb)
                showToast("Connecting to \(smb)…")
            case .failure(let err):
                showToast(err, isError: true)
            }
            return
        }

        let expanded = (raw as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        Task.detached(priority: .userInitiated) { [weak self] in
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            let directoryFlag = isDir.boolValue
            await MainActor.run { [weak self] in
                guard let self else { return }
                if exists {
                    if directoryFlag {
                        self.navigate(to: url)
                    } else {
                        self.navigate(to: url.deletingLastPathComponent(), selectAfterLoad: url)
                    }
                } else {
                    self.showToast("Path does not exist: \(raw)", isError: true)
                }
            }
        }
    }

    func loadDirectory(forTabID tabID: UInt64, genID: UInt64, url: URL, selectAfterLoad: URL? = nil) {
        if tabID == currentTab?.id {
            syncFolderTreeToCurrentDir(targetDir: url)
        }
        let worker = fsWorker
        Task.detached(priority: .userInitiated) {
            do {
                let entries = try await worker.listDirectory(at: url)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    guard let idx = self.tabs.firstIndex(where: { $0.id == tabID }),
                          self.tabs[idx].loadGen == genID else { return }

                    for entry in entries {
                        if let nativeTag = entry.nativeTag {
                            self.userStore.syncNativeTag(for: entry.path, nativeTag: nativeTag)
                        }
                    }

                    self.tabs[idx].entries = entries
                    self.tabs[idx].loading = false
                    self.tabs[idx].error = nil
                    self.tabs[idx].rebuildView()
                    self.columnCache[url] = self.tabs[idx].filteredEntries

                    if let target = selectAfterLoad?.standardizedFileURL,
                       let row = self.tabs[idx].filteredEntries.firstIndex(where: { $0.path == target }) {
                        self.tabs[idx].selectSingle(row: row)
                        self.syncPreviewWithFocus()
                    }
                    if self.tabs[idx].viewMode == .columns {
                        self.ensureColumnsLoaded()
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    guard let idx = self.tabs.firstIndex(where: { $0.id == tabID }),
                          self.tabs[idx].loadGen == genID else { return }
                    self.tabs[idx].loading = false
                    self.tabs[idx].error = error.localizedDescription
                    self.tabs[idx].entries = []
                    self.tabs[idx].filteredEntries = []
                }
            }
        }
    }

    public func refreshVolumes() {
        let worker = fsWorker
        let ntfs = ntfsManager
        Task.detached(priority: .utility) {
            let linuxTypes = await ntfs.anylinuxfsMountTypes()
            let volumes = await worker.listVolumes(linuxFsTypes: linuxTypes)
            let driverStatus = await ntfs.detectDriverStatus()
            let mountedDevices = Set(volumes.compactMap(\.deviceNode) + volumes.compactMap(\.linuxSourceDevice))
            let linuxParts = await ntfs.listUnmountedLinuxPartitions(mountedDevices: mountedDevices)
            let clouds = PowerToolsEngine.detectCloudFolders()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.drives = volumes
                self.ntfsDriverStatus = driverStatus
                self.linuxPartitions = linuxParts
                if let prompt = self.linuxMountPrompt,
                   !linuxParts.contains(where: { $0.deviceNode == prompt.deviceNode }) {
                    self.linuxMountPrompt = nil
                }
                self.cloudDrives = clouds
            }
        }
    }

    /// Sidebar click on a Linux partition: verify the physical device is still attached before
    /// opening the in-app mount confirmation (never prompt admin for a disconnected drive).
    public func requestMountLinuxPartition(_ partition: ExternalLinuxPartition) {
        Task { @MainActor [weak self] in
            await self?.requestMountLinuxPartitionAndVerify(partition)
        }
    }

    public func requestMountLinuxPartitionAndVerify(
        _ partition: ExternalLinuxPartition,
        isConnected: (@Sendable (ExternalLinuxPartition) async -> Bool)? = nil
    ) async {
        if let drive = drives.first(where: { $0.linuxSourceDevice == partition.deviceNode || $0.deviceNode == partition.deviceNode }) {
            navigate(to: drive.root)
            return
        }
        let connected: Bool
        if let isConnected {
            connected = await isConnected(partition)
        } else {
            let ntfs = ntfsManager
            connected = await Task.detached(priority: .userInitiated) {
                await ntfs.isLinuxPartitionConnected(partition)
            }.value
        }
        guard connected else {
            linuxPartitions.removeAll { $0.deviceNode == partition.deviceNode }
            if linuxMountPrompt?.deviceNode == partition.deviceNode {
                linuxMountPrompt = nil
            }
            refreshVolumes()
            showToast("Drive is no longer connected", isError: false)
            return
        }
        linuxMountPrompt = partition
    }

    public func mountLinuxPartition(_ partition: ExternalLinuxPartition, readOnly: Bool) {
        let ntfs = ntfsManager
        linuxMountPrompt = nil
        ntfsBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                let target = try await ntfs.mountLinuxPartition(partition, readOnly: readOnly)
                await MainActor.run { [weak self] in
                    self?.ntfsBusy = false
                    self?.showToast("Mounted \(partition.name) \(readOnly ? "read-only" : "read-write") via anylinuxfs")
                    self?.refreshVolumes()
                    self?.navigate(to: target)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.ntfsBusy = false
                    self?.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    public func extractArchiveHere(_ archiveURL: URL) {
        guard let destDir = currentTab?.currentDir else { return }
        let engine = archiveEngine
        Task.detached(priority: .userInitiated) {
            do {
                let folder = try await engine.extractAll(archiveURL: archiveURL, into: destDir)
                await MainActor.run { [weak self] in
                    self?.showToast("Extracted to '\(folder.lastPathComponent)/'")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    public func extractSingleArchiveEntry(_ entryPath: String, from archiveURL: URL) {
        guard let destDir = currentTab?.currentDir else { return }
        let engine = archiveEngine
        Task.detached(priority: .userInitiated) {
            do {
                let outURL = try await engine.extractSingleEntry(entryPath, from: archiveURL, into: destDir)
                await MainActor.run { [weak self] in
                    self?.showToast("Extracted '\(outURL.lastPathComponent)'")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    public var activeReadOnlyNTFSDrive: DriveInfo? {
        guard let dir = currentTab?.currentDir.standardizedFileURL else { return nil }
        return drives.first { drive in
            guard drive.isNTFS && drive.isReadOnly else { return false }
            let rootPath = drive.root.path
            return dir.path == rootPath || dir.path.hasPrefix(rootPath + "/")
        }
    }

    public func requestEnableNTFSReadWrite(for drive: DriveInfo) {
        let ntfs = ntfsManager
        ntfsBusy = true
        Task.detached(priority: .userInitiated) {
            let status = await ntfs.detectDriverStatus()
            if !status.canRemountRW {
                await MainActor.run { [weak self] in
                    self?.ntfsDriverStatus = status
                    self?.ntfsBusy = false
                    self?.ntfsSetupModalDrive = drive
                }
                return
            }
            do {
                let newMount = try await ntfs.remountReadWrite(drive: drive)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.ntfsBusy = false
                    self.ntfsSetupModalDrive = nil
                    self.showToast("Mounted '\(drive.name)' as NTFS Read-Write!")
                    self.refreshVolumes()
                    self.navigate(to: newMount)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.ntfsBusy = false
                    self?.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    public func ejectDrive(_ drive: DriveInfo) {
        let ntfs = ntfsManager
        let isViewingDrive = currentTab?.currentDir.path.hasPrefix(drive.root.path) ?? false
        if isViewingDrive {
            navigate(to: FileManager.default.homeDirectoryForCurrentUser)
        }
        Task.detached(priority: .userInitiated) {
            do {
                try await ntfs.ejectVolume(drive: drive)
                await MainActor.run { [weak self] in
                    self?.showToast("Safely ejected '\(drive.name)'")
                    self?.refreshVolumes()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }
}
