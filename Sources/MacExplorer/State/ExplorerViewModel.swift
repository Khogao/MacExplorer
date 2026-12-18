import Foundation
import SwiftUI
import AppKit
import AVFoundation

public struct ToastMessage: Identifiable {
    public let id = UUID()
    public let text: String
    public let isError: Bool
}

public struct RenameState {
    public let target: URL
    public var draft: String
}

public enum GlobalSearchMode: String, CaseIterable, Sendable {
    case currentFolder = "This Folder"
    case filename = "This Mac"
    case content = "In-File Content"
}

@MainActor
public final class ExplorerViewModel: ObservableObject {
    @Published public var tabs: [TabState] = []
    @Published public var activeTabIndex: Int = 0
    @Published public var drives: [DriveInfo] = []
    @Published public var quickAccess: [QuickAccessItem] = []
    @Published public var cloudDrives: [CloudDriveItem] = []
    @Published public var pinnedFolders: [URL] = []
    @Published public var networkLocations: [NetworkLocation] = []
    public var activeTagView: FinderTag? {
        get { currentTab?.activeTag }
        set {
            guard activeTabIndex < tabs.count else { return }
            tabs[activeTabIndex].activeTag = newValue
        }
    }
    @Published public var tagVersion: Int = 0

    @Published public var themeMode: ThemeMode = .system
    @Published public var uiFontOffset: CGFloat = AppFonts.fontSizeOffset
    @Published public var showSidebar: Bool = true
    @Published public var showPreviewPane: Bool = true
    @Published public var quickLookOpen: Bool = false

    @Published public var editingAddress: Bool = false
    @Published public var addressDraft: String = ""

    @Published public var clipboard: ClipboardState? = nil
    @Published public var renameState: RenameState? = nil
    @Published public var newFolderModalOpen: Bool = false
    @Published public var newFolderDraft: String = "New Folder"
    @Published public var connectNASModalOpen: Bool = false
    @Published public var nasLabelDraft: String = ""
    @Published public var nasAddressDraft: String = "smb://"
    @Published public var confirmPermDeletePaths: [URL]? = nil
    @Published public var propertiesModal: FileProperties? = nil
    @Published public var propertiesSHA256: String? = nil
    @Published public var propertiesSHA256Loading: Bool = false

    // Storage Breakdown Modal (⇧⌘S)
    @Published public var storageModalOpen: Bool = false
    @Published public var storageShowDuplicatesTab: Bool = false
    @Published public var storageScanDir: URL? = nil
    @Published public var storageItems: [StorageEntryItem] = []
    @Published public var storageScanning: Bool = false
    @Published public var duplicateGroups: [RustDuplicateGroup] = []
    @Published public var duplicatesScanning: Bool = false
    private var storageScanTask: Task<Void, Never>? = nil
    private var duplicatesScanTask: Task<Void, Never>? = nil

    // Batch Rename Modal (⇧⌘R)
    @Published public var batchRenameModalOpen: Bool = false
    @Published public var batchRenameTargets: [URL] = []
    @Published public var batchRenameMode: BatchRenameMode = .findReplace
    @Published public var batchFindText: String = ""
    @Published public var batchReplaceText: String = ""
    @Published public var batchPrefixText: String = ""
    @Published public var batchSuffixText: String = ""
    @Published public var batchBaseName: String = ""
    @Published public var batchStartNumber: Int = 1
    @Published public var batchPadDigits: Int = 3
    @Published public var batchCaseStyle: BatchRenameCaseStyle = .lower

    // Dual-Pane Split View (⌘M)
    @Published public var showSplitPane: Bool = false
    @Published public var secondaryDir: URL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    @Published public var secondaryEntries: [FileEntry] = []
    @Published public var secondaryLoading: Bool = false
    @Published public var secondarySelectedPath: URL? = nil
    private var secondaryHistory: [URL] = []
    public var secondaryCanGoBack: Bool { !secondaryHistory.isEmpty }

    // Transfer Queue (streaming MB/s, Pause/Cancel, Conflict Resolution)
    @Published public var transferJobs: [TransferJobState] = []
    @Published public var activeTransferConflict: TransferConflictPrompt? = nil
    private var pendingTransferConflicts: [TransferConflictPrompt] = []
    private var transferControllers: [UUID: TransferJobController] = [:]

    @Published public var previewPayload: PreviewPayload = .none
    @Published public var previewTargetURL: URL? = nil
    @Published public var previewShowSource: Bool = false
    @Published public var previewAutoFit: Bool = true
    @Published public var previewImageZoom: CGFloat = 1.0
    @Published public var previewFitToken: Int = 0
    @Published public var previewRotationQuarterTurns: Int = 0
    @Published public var previewPaneWidth: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "ui.previewPaneWidth")
        return saved >= 240 ? CGFloat(saved) : 380
    }()
    @Published public var sidebarWidth: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "ui.sidebarWidth")
        return saved >= 180 ? CGFloat(saved) : 220
    }()
    @Published public var detailsColumns: DetailsColumnConfig = {
        if let data = UserDefaults.standard.data(forKey: "ui.detailsColumns.v1"),
           let decoded = try? JSONDecoder().decode(DetailsColumnConfig.self, from: data) {
            return decoded
        }
        return .defaultConfig
    }()

    // Everything-style global search overlay (Filename + In-File Content)
    @Published public var searchOverlayOpen: Bool = false
    @Published public var searchMode: GlobalSearchMode = .currentFolder
    @Published public var searchQuery: String = ""
    @Published public var searchResults: [SearchResultItem] = []
    @Published public var searchCheckedPaths: Set<String> = []
    @Published public var contentSearchResults: [ContentSearchHit] = []
    @Published public var searchElapsedMs: Int = 0
    @Published public var searchSelectedIndex: Int = 0
    @Published public var searchOverlayWidth: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "ui.searchOverlayWidth")
        return saved >= 560 ? min(1280, CGFloat(saved)) : 760
    }()
    @Published public var searchOverlayHeight: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "ui.searchOverlayHeight")
        return saved >= 300 ? min(820, CGFloat(saved)) : 460
    }()
    @Published public var indexMode: IndexMode = .indexing
    @Published public var indexedCount: Int = 0

    // Apple Photos Library Browser (native PhotoKit — uncapped virtualized snapshot)
    @Published public var photoAuthState: PhotoLibraryAuthState = PhotoLibraryEngine.shared.currentAuthState()
    @Published public var photoFilter: PhotoSmartFilter = .all
    @Published public var photoTotalCount: Int = 0
    @Published public var photoSnapshotVersion: Int = 0
    @Published public var photoAlbums: [PhotoAlbumSummary] = []
    @Published public var photoLoading: Bool = false
    @Published public var selectedPhotoAsset: PhotoAssetItem? = nil
    @Published public var selectedPhotoFullImage: NSImage? = nil
    @Published public var selectedPhotoPlayerItem: AVPlayerItem? = nil
    @Published public var selectedPhotoLoading: Bool = false
    @Published public var selectedPhotoCloudProgress: Double? = nil
    private var photoPreviewTask: Task<Void, Never>? = nil

    // Miller Columns cache
    @Published public var columnCache: [URL: [FileEntry]] = [:]
    private var columnRequested: Set<URL> = []

    // Sidebar Navigation Folder Tree (Windows Explorer-style) & collapsible sections
    @Published public var showFolderTree: Bool = {
        if UserDefaults.standard.object(forKey: "ui.showFolderTree") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "ui.showFolderTree")
    }()
    @Published public var folderTreeHeight: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "ui.folderTreeHeight")
        return saved >= 140 ? CGFloat(saved) : 300
    }()
    @Published public var folderTreeFocused: Bool = false
    @Published public var showTagsSection: Bool = {
        if UserDefaults.standard.object(forKey: "ui.showTagsSection") == nil {
            return false
        }
        return UserDefaults.standard.bool(forKey: "ui.showTagsSection")
    }()
    @Published public var treeExpandedPaths: Set<String> = []
    @Published public var treeChildrenCache: [String: [URL]] = [:]
    private var treeLoadingPaths: Set<String> = []

    @Published public var toast: ToastMessage? = nil

    // NTFS & External Linux Partition Manager
    @Published public var ntfsDriverStatus: NTFSDriverStatus? = nil
    @Published public var ntfsSetupModalDrive: DriveInfo? = nil
    @Published public var ntfsBusy: Bool = false
    @Published public var linuxPartitions: [ExternalLinuxPartition] = []

    // AI Assistant (Apple Intelligence / Gemini / Local LLM)
    @Published public var aiConfig: AIConfig = AIConfigStore.load()
    @Published public var aiGeminiKeyDraft: String = AIKeychain.loadGeminiAPIKey()
    @Published public var aiModalOpen: Bool = false
    @Published public var aiSettingsOpen: Bool = false
    @Published public var aiPrompt: String = ""
    @Published public var aiBusy: Bool = false
    @Published public var aiPlan: AIFilePlan? = nil
    @Published public var aiError: String? = nil
    @Published public var aiUndoStack: [AIUndoBatch] = []
    @Published public var aiPreviewSummary: String? = nil
    @Published public var aiPreviewLoading: Bool = false
    @Published public var discoveredLocalModels: [DiscoveredLocalModel] = []
    @Published public var detectingLocalAI: Bool = false

    private let fsWorker = FileSystemWorker()
    private let ntfsManager = NTFSManager()
    private let archiveEngine = ArchiveEngine()
    private let searchIndexer = SearchIndexer()
    private let contentSearch = ContentSearchEngine()
    private let previewEngine = PreviewEngine()
    private let aiAssistant = AIAssistant()
    public let userStore = UserStore()

    private var nextTabID: UInt64 = 2
    private var previewGen: UInt64 = 0
    private var previewTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var aiTask: Task<Void, Never>?
    private var aiSummaryTask: Task<Void, Never>?
    private var volumeObservers: [NSObjectProtocol] = []

    public var palette: Palette {
        Palette.forMode(themeMode)
    }

    public var currentTab: TabState? {
        guard activeTabIndex >= 0, activeTabIndex < tabs.count else { return nil }
        return tabs[activeTabIndex]
    }

    public init(initialDir: URL? = nil) {
        let startDir = initialDir ?? FileManager.default.homeDirectoryForCurrentUser
        let first = TabState(id: 1, initialDir: startDir.standardizedFileURL)
        self.tabs = [first]
        self.activeTabIndex = 0
        self.quickAccess = defaultQuickAccess()
        self.pinnedFolders = userStore.pinnedFolders
        self.networkLocations = userStore.networkLocations
        if let savedTheme = UserDefaults.standard.string(forKey: "ui.themeMode"),
           let mode = ThemeMode(rawValue: savedTheme) {
            self.themeMode = mode
        }
        applySystemAppearance()
        applySavedFolderPreference(for: first.currentDir, tabIndex: 0)

        loadDirectory(forTabID: first.id, genID: first.loadGen, url: first.currentDir)
        syncFolderTreeToCurrentDir()
        refreshVolumes()
        startVolumeMountObserver()
        startBackgroundIndexer()
    }

    private func startVolumeMountObserver() {
        let nc = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification,
        ]
        for name in names {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshVolumes()
                }
            }
            volumeObservers.append(token)
        }
    }

    // MARK: - Toast

    public func showToast(_ text: String, isError: Bool = false) {
        guard !text.isEmpty else { return }
        toast = ToastMessage(text: text, isError: isError)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: - Theme & Toggles

    public func toggleTheme() {
        setTheme(themeMode.next)
    }

    public func increaseUIFontSize() {
        setUIFontOffset(uiFontOffset + 1.0)
    }

    public func decreaseUIFontSize() {
        setUIFontOffset(uiFontOffset - 1.0)
    }

    public func resetUIFontSize() {
        setUIFontOffset(0.0)
    }

    public func setUIFontOffset(_ offset: CGFloat) {
        let clamped = min(max((offset * 2).rounded() / 2, -2.0), 4.0)
        AppFonts.fontSizeOffset = clamped
        uiFontOffset = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "ui.fontSizeOffset")
    }

    public var uiFontOffsetLabel: String {
        if uiFontOffset == 0 { return "Default" }
        let val = uiFontOffset.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(uiFontOffset))"
            : String(format: "%.1f", uiFontOffset)
        return uiFontOffset > 0 ? "+\(val) pt" : "\(val) pt"
    }

    public func setTheme(_ mode: ThemeMode) {
        themeMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "ui.themeMode")
        applySystemAppearance()
        showToast("Appearance: \(mode.label)")
    }

    private func applySystemAppearance() {
        NSApp?.appearance = themeMode.nsAppearance
    }

    public func toggleSidebar() {
        showSidebar.toggle()
    }

    public func togglePreviewPane() {
        showPreviewPane.toggle()
        if showPreviewPane {
            syncPreviewWithFocus()
        }
    }

    public func toggleHiddenFiles() {
        guard activeTabIndex < tabs.count else { return }
        tabs[activeTabIndex].showHidden.toggle()
        tabs[activeTabIndex].rebuildView()
        columnCache.removeAll()
        columnRequested.removeAll()
        invalidateFolderTreeCache()
        if tabs[activeTabIndex].viewMode == .columns {
            ensureColumnsLoaded()
        }
        let state = tabs[activeTabIndex].showHidden ? "Showing" : "Hiding"
        showToast("\(state) hidden files")
    }

    public func setViewMode(_ mode: ViewMode) {
        guard activeTabIndex < tabs.count else { return }
        tabs[activeTabIndex].viewMode = mode
        persistCurrentFolderPreference()
        if mode == .columns {
            ensureColumnsLoaded()
        }
    }

    private func persistCurrentFolderPreference() {
        guard activeTabIndex < tabs.count else { return }
        let tab = tabs[activeTabIndex]
        guard !tab.isPhotosLibrary && tab.activeTag == nil else { return }
        let pref = FolderViewPreference(viewMode: tab.viewMode, sortKey: tab.sortKey, sortOrder: tab.sortOrder)
        userStore.setFolderPreference(pref, for: tab.currentDir)
    }

    private func applySavedFolderPreference(for url: URL, tabIndex: Int) {
        guard tabIndex >= 0, tabIndex < tabs.count else { return }
        guard let pref = userStore.folderPreference(for: url) else { return }
        if let vmMode = pref.viewMode {
            tabs[tabIndex].viewMode = vmMode
        }
        if let sk = pref.sortKey {
            tabs[tabIndex].sortKey = sk
            tabs[tabIndex].sortOrder = pref.sortOrder
        }
        if tabs[tabIndex].viewMode == .columns {
            ensureColumnsLoaded()
        }
    }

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

    private func loadDirectory(forTabID tabID: UInt64, genID: UInt64, url: URL, selectAfterLoad: URL? = nil) {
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
            let volumes = await worker.listVolumes()
            let driverStatus = await ntfs.detectDriverStatus()
            let linuxParts = await ntfs.listUnmountedLinuxPartitions()
            let clouds = PowerToolsEngine.detectCloudFolders()
            await MainActor.run { [weak self] in
                self?.drives = volumes
                self?.ntfsDriverStatus = driverStatus
                self?.linuxPartitions = linuxParts
                self?.cloudDrives = clouds
            }
        }
    }

    public func mountLinuxPartition(_ partition: ExternalLinuxPartition) {
        let ntfs = ntfsManager
        ntfsBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                let target = try await ntfs.mountLinuxPartition(partition)
                await MainActor.run { [weak self] in
                    self?.ntfsBusy = false
                    self?.showToast("Mounted \(partition.name) via anylinuxfs")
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

    private func loadTreeChildrenIfNeeded(for dir: URL) {
        let std = dir.standardizedFileURL
        let path = std.path
        guard treeChildrenCache[path] == nil, !treeLoadingPaths.contains(path) else { return }
        treeLoadingPaths.insert(path)
        let showHidden = currentTab?.showHidden ?? false
        Task.detached(priority: .userInitiated) { [weak self] in
            let fm = FileManager.default
            let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey]
            let rawURLs = (try? fm.contentsOfDirectory(
                at: std,
                includingPropertiesForKeys: keys,
                options: []
            )) ?? []
            var folders: [URL] = []
            for item in rawURLs {
                let name = item.lastPathComponent
                if !showHidden && (name.hasPrefix(".") || name.hasPrefix("$")) {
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
            let bounded = Array(folders.prefix(200))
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
            let entries = (try? await worker.listDirectory(at: std)) ?? []
            let filtered = entries
                .filter { showHidden || !$0.isHidden }
                .sorted { a, b in
                    if a.isDir != b.isDir { return a.isDir && !b.isDir }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
            await MainActor.run { [weak self] in
                self?.columnCache[std] = filtered
            }
        }
    }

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

    // MARK: - Native macOS Finder Context Actions

    public func openFile(_ url: URL, withApplication appURL: URL) {
        let cfg = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg) { [weak self] _, err in
            if let err {
                DispatchQueue.main.async {
                    self?.showToast("Cannot open with \(appURL.deletingPathExtension().lastPathComponent): \(err.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func duplicateItems(_ paths: [URL]) {
        guard !paths.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var created = 0
            var lastErr: String? = nil
            for src in paths {
                let parent = src.deletingLastPathComponent()
                let stem = src.deletingPathExtension().lastPathComponent
                let ext = src.pathExtension
                var candidate = parent.appendingPathComponent(ext.isEmpty ? "\(stem) copy" : "\(stem) copy.\(ext)")
                var n = 2
                while fm.fileExists(atPath: candidate.path) {
                    let name = ext.isEmpty ? "\(stem) copy \(n)" : "\(stem) copy \(n).\(ext)"
                    candidate = parent.appendingPathComponent(name)
                    n += 1
                }
                do {
                    try fm.copyItem(at: src, to: candidate)
                    created += 1
                } catch {
                    lastErr = error.localizedDescription
                }
            }
            let count = created
            let err = lastErr
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let err, count == 0 {
                    self.showToast("Duplicate failed: \(err)", isError: true)
                } else {
                    self.showToast("Duplicated \(count) item(s)")
                    self.reload()
                }
            }
        }
    }

    public func compressItems(_ paths: [URL]) {
        guard let first = paths.first else { return }
        let parent = first.deletingLastPathComponent()
        let baseStem = paths.count == 1 ? first.deletingPathExtension().lastPathComponent : "Archive"
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var zipURL = parent.appendingPathComponent("\(baseStem).zip")
            var n = 2
            while fm.fileExists(atPath: zipURL.path) {
                zipURL = parent.appendingPathComponent("\(baseStem) \(n).zip")
                n += 1
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            if paths.count == 1 {
                proc.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, zipURL.path]
            } else {
                // Multi-file ZIP using /usr/bin/zip -r -q in parent directory
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                proc.currentDirectoryURL = parent
                proc.arguments = ["-r", "-q", zipURL.path] + paths.map(\.lastPathComponent)
            }
            let errPipe = Pipe()
            proc.standardError = errPipe
            do {
                try proc.run()
                proc.waitUntilExit()
                let ok = proc.terminationStatus == 0
                let errMsg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let zipName = zipURL.lastPathComponent
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if ok {
                        self.showToast("Compressed to \(zipName)")
                        self.reload()
                    } else {
                        self.showToast("Compress failed: \(errMsg.trimmingCharacters(in: .whitespacesAndNewlines))", isError: true)
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Compress failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func createNewFile(stem: String = "Untitled", ext: String = "txt") {
        guard let dir = currentTab?.currentDir else { return }
        let fm = FileManager.default
        var target = dir.appendingPathComponent("\(stem).\(ext)")
        var n = 2
        while fm.fileExists(atPath: target.path) {
            target = dir.appendingPathComponent("\(stem) \(n).\(ext)")
            n += 1
        }
        do {
            try Data().write(to: target, options: .atomic)
            showToast("Created \(target.lastPathComponent)")
            navigate(to: dir, selectAfterLoad: target)
        } catch {
            showToast("Cannot create file: \(error.localizedDescription)", isError: true)
        }
    }

    public func shareItems(_ paths: [URL]) {
        guard !paths.isEmpty, let win = NSApp.keyWindow, let contentView = win.contentView else { return }
        let picker = NSSharingServicePicker(items: paths)
        let mouseInWindow = win.mouseLocationOutsideOfEventStream
        let pt = contentView.convert(mouseInWindow, from: nil)
        let rect = NSRect(x: pt.x, y: pt.y, width: 1, height: 1)
        picker.show(relativeTo: rect, of: contentView, preferredEdge: .minY)
    }

    // MARK: - Apple Photos Library (PhotoKit)

    public func openPhotosLibrary() {
        guard activeTabIndex < tabs.count else { return }
        tabs[activeTabIndex].isPhotosLibrary = true
        tabs[activeTabIndex].activeTag = nil
        editingAddress = false
        renameState = nil
        clearPreview()
        clearSelectedPhoto()
        photoAuthState = PhotoLibraryEngine.shared.currentAuthState()
        if photoAuthState.isAccessible {
            reloadPhotosLibrary()
        } else if photoAuthState == .notDetermined {
            requestPhotosLibraryAccess()
        }
    }

    public func closePhotosLibrary() {
        guard activeTabIndex < tabs.count else { return }
        tabs[activeTabIndex].isPhotosLibrary = false
        clearSelectedPhoto()
        syncPreviewWithFocus()
    }

    public func requestPhotosLibraryAccess() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let state = await PhotoLibraryEngine.shared.requestAccess()
            self.photoAuthState = state
            if state.isAccessible {
                self.reloadPhotosLibrary()
            }
        }
    }

    public func setPhotoFilter(_ filter: PhotoSmartFilter) {
        photoFilter = filter
        clearSelectedPhoto()
        reloadPhotosLibrary()
    }

    public func reloadPhotosLibrary() {
        let state = PhotoLibraryEngine.shared.currentAuthState()
        photoAuthState = state
        guard state.isAccessible else { return }
        photoLoading = true
        let filter = photoFilter
        Task.detached(priority: .userInitiated) {
            let count = PhotoLibraryEngine.shared.loadSnapshot(filter: filter)
            let albums = PhotoLibraryEngine.shared.fetchAllAlbums()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.photoTotalCount = count
                self.photoSnapshotVersion &+= 1
                self.photoAlbums = albums
                self.photoLoading = false
            }
        }
    }

    public func selectPhotoAsset(_ asset: PhotoAssetItem) {
        selectedPhotoAsset = asset
        selectedPhotoFullImage = PhotoLibraryEngine.shared.cachedThumbnail(for: asset.id)
        selectedPhotoPlayerItem = nil
        selectedPhotoLoading = true
        selectedPhotoCloudProgress = nil
        previewAutoFit = true
        previewImageZoom = 1.0
        previewRotationQuarterTurns = 0
        showPreviewPane = true

        photoPreviewTask?.cancel()
        let assetID = asset.id
        photoPreviewTask = Task.detached(priority: .userInitiated) { [weak self] in
            let reportProgress: @Sendable (Double) -> Void = { progress in
                DispatchQueue.main.async {
                    guard let self, self.selectedPhotoAsset?.id == assetID else { return }
                    self.selectedPhotoCloudProgress = progress
                }
            }
            if asset.isVideo {
                let item = await PhotoLibraryEngine.shared.loadVideoPlayerItem(for: assetID, onProgress: reportProgress)
                let poster = await PhotoLibraryEngine.shared.loadFullImage(for: assetID, maxDimension: 1200)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.selectedPhotoAsset?.id == assetID else { return }
                    self.selectedPhotoPlayerItem = item
                    if let poster { self.selectedPhotoFullImage = poster }
                    self.selectedPhotoLoading = false
                    self.selectedPhotoCloudProgress = nil
                }
            } else {
                let full = await PhotoLibraryEngine.shared.loadFullImage(for: assetID, maxDimension: 2200, onProgress: reportProgress)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.selectedPhotoAsset?.id == assetID else { return }
                    if let full { self.selectedPhotoFullImage = full }
                    self.selectedPhotoLoading = false
                    self.selectedPhotoCloudProgress = nil
                }
            }
        }
    }

    public func clearSelectedPhoto() {
        photoPreviewTask?.cancel()
        photoPreviewTask = nil
        selectedPhotoAsset = nil
        selectedPhotoFullImage = nil
        selectedPhotoPlayerItem = nil
        selectedPhotoLoading = false
        selectedPhotoCloudProgress = nil
    }

    public func exportPhotoAssetWithPanel(_ asset: PhotoAssetItem) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Export Here"
        panel.message = "Choose destination folder for \(asset.filename)"
        if panel.runModal() == .OK, let folder = panel.url {
            exportPhotoAsset(asset, toFolder: folder)
        }
    }

    public func exportPhotoAsset(_ asset: PhotoAssetItem, toFolder folderURL: URL) {
        Task.detached(priority: .userInitiated) {
            do {
                let dest = try await PhotoLibraryEngine.shared.exportOriginal(assetID: asset.id, toFolder: folderURL)
                await MainActor.run { [weak self] in
                    self?.showToast("Exported \(dest.lastPathComponent) to \(folderURL.lastPathComponent)")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Export failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func copyPhotoAssetToClipboard(_ asset: PhotoAssetItem) {
        let assetID = asset.id
        let name = asset.filename
        Task.detached(priority: .userInitiated) {
            if let img = await PhotoLibraryEngine.shared.loadFullImage(for: assetID, maxDimension: 3000) {
                await MainActor.run { [weak self] in
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.writeObjects([img])
                    self?.showToast("Copied \(name) to clipboard")
                }
            } else {
                await MainActor.run { [weak self] in
                    self?.showToast("Could not load \(name) to copy", isError: true)
                }
            }
        }
    }

    public func deletePhotoAsset(_ asset: PhotoAssetItem) {
        let assetID = asset.id
        let name = asset.filename
        Task.detached(priority: .userInitiated) {
            do {
                try await PhotoLibraryEngine.shared.deleteAsset(assetID: assetID)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.selectedPhotoAsset?.id == assetID {
                        self.clearSelectedPhoto()
                    }
                    self.showToast("Moved \(name) to Recently Deleted")
                    self.reloadPhotosLibrary()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Delete cancelled or failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func toggleFavoritePhotoAsset(_ asset: PhotoAssetItem) {
        let assetID = asset.id
        let nextFav = !asset.isFavorite
        Task.detached(priority: .userInitiated) {
            do {
                try await PhotoLibraryEngine.shared.setFavorite(assetID: assetID, isFavorite: nextFav)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.showToast(nextFav ? "Added to Favorites" : "Removed from Favorites")
                    self.reloadPhotosLibrary()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Could not update Favorite: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func rotatePreviewLeft() {
        previewRotationQuarterTurns = (previewRotationQuarterTurns + 3) % 4
    }

    public func rotatePreviewRight() {
        previewRotationQuarterTurns = (previewRotationQuarterTurns + 1) % 4
    }

    public func copyImageFileToClipboard(_ url: URL) {
        let name = url.lastPathComponent
        Task.detached(priority: .userInitiated) { [weak self] in
            if let img = NSImage(contentsOf: url) {
                await MainActor.run { [weak self] in
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.writeObjects([img])
                    self?.showToast("Copied image \(name) to clipboard")
                }
            } else {
                await MainActor.run { [weak self] in
                    self?.showToast("Could not decode image \(name)", isError: true)
                }
            }
        }
    }

    // MARK: - File Operations

    public func openNewFolderModal() {
        newFolderDraft = "New Folder"
        newFolderModalOpen = true
    }

    public func commitNewFolder() {
        guard let dir = currentTab?.currentDir else { return }
        let name = newFolderDraft
        newFolderModalOpen = false
        let worker = fsWorker
        Task.detached {
            do {
                let created = try await worker.createFolder(named: name, in: dir)
                await MainActor.run { [weak self] in
                    self?.showToast("Created folder '\(created.lastPathComponent)'")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Cannot create folder: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func startRename(for url: URL? = nil) {
        guard let target = url ?? currentTab?.focusedEntry?.path else { return }
        renameState = RenameState(target: target, draft: target.lastPathComponent)
    }

    public func commitRename() {
        guard let state = renameState else { return }
        renameState = nil
        let originalURL = state.target.standardizedFileURL
        let worker = fsWorker
        Task.detached {
            do {
                let renamed = try await worker.rename(from: originalURL, to: state.draft)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if renamed != originalURL {
                        self.pushUndoBatch(AIUndoBatch(
                            summary: "Rename '\(originalURL.lastPathComponent)'",
                            steps: [.moveBack(from: renamed, to: originalURL)]
                        ))
                    }
                    self.showToast("Renamed to '\(renamed.lastPathComponent)' (⌘Z to undo)")
                    self.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Rename failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func cancelRename() {
        renameState = nil
    }

    public func copySelection(paths: [URL]? = nil) {
        let targets = paths ?? selectedPathsList()
        guard !targets.isEmpty else { return }
        clipboard = ClipboardState(mode: .copy, paths: targets)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(targets as [NSURL])
        showToast("Copied \(targets.count) item(s)")
    }

    public func cutSelection(paths: [URL]? = nil) {
        let targets = paths ?? selectedPathsList()
        guard !targets.isEmpty else { return }
        clipboard = ClipboardState(mode: .cut, paths: targets)
        showToast("Cut \(targets.count) item(s)")
    }

    public func pasteHere() {
        guard let dest = currentTab?.currentDir else { return }
        if clipboard != nil {
            pasteInto(dest)
            return
        }
        // If no internal file clipboard, paste system clipboard image or text directly as a new file!
        pasteSystemClipboardAsFile(into: dest)
    }

    public func pasteSystemClipboardAsFile(into dest: URL) {
        let pb = NSPasteboard.general
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let stamp = fmt.string(from: Date())
        let fm = FileManager.default

        // 1. Check for image on clipboard
        if let img = NSImage(pasteboard: pb),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            var target = dest.appendingPathComponent("Pasted Image \(stamp).png")
            var n = 2
            while fm.fileExists(atPath: target.path) {
                target = dest.appendingPathComponent("Pasted Image \(stamp) (\(n)).png")
                n += 1
            }
            do {
                try pngData.write(to: target, options: .atomic)
                showToast("Saved clipboard image as \(target.lastPathComponent)")
                navigate(to: dest, selectAfterLoad: target)
            } catch {
                showToast("Cannot save clipboard image: \(error.localizedDescription)", isError: true)
            }
            return
        }

        // 2. Check for plain text on clipboard
        if let text = pb.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var target = dest.appendingPathComponent("Pasted Text \(stamp).txt")
            var n = 2
            while fm.fileExists(atPath: target.path) {
                target = dest.appendingPathComponent("Pasted Text \(stamp) (\(n)).txt")
                n += 1
            }
            do {
                try Data(text.utf8).write(to: target, options: .atomic)
                showToast("Saved clipboard text as \(target.lastPathComponent)")
                navigate(to: dest, selectAfterLoad: target)
            } catch {
                showToast("Cannot save clipboard text: \(error.localizedDescription)", isError: true)
            }
            return
        }

        showToast("Clipboard is empty")
    }

    public func pasteInto(_ dest: URL) {
        guard let clip = clipboard else { return }
        enqueueTransfer(
            mode: clip.mode,
            sources: clip.paths,
            destDir: dest,
            clearClipboardOnSuccess: clip.mode == .cut,
            reloadSecondary: showSplitPane && dest.standardizedFileURL == secondaryDir.standardizedFileURL
        )
    }

    public func enqueueTransfer(
        mode: ClipboardMode,
        sources: [URL],
        destDir: URL,
        clearClipboardOnSuccess: Bool = false,
        reloadSecondary: Bool = false
    ) {
        guard !sources.isEmpty else { return }
        let jobID = UUID()
        let controller = TransferJobController()
        transferControllers[jobID] = controller
        let stdDest = destDir.standardizedFileURL
        weak let weakSelf = self

        Task.detached(priority: .userInitiated) {
            let summary = await TransferQueueEngine.execute(
                jobID: jobID,
                mode: mode,
                sources: sources,
                destDir: stdDest,
                controller: controller,
                onProgress: { updatedState in
                    DispatchQueue.main.async {
                        guard let self = weakSelf, self.transferControllers[jobID] != nil else { return }
                        if let idx = self.transferJobs.firstIndex(where: { $0.id == jobID }) {
                            self.transferJobs[idx] = updatedState
                        } else if !updatedState.isFinished {
                            self.transferJobs.append(updatedState)
                        }
                    }
                },
                onConflict: { prompt in
                    DispatchQueue.main.async {
                        guard let self = weakSelf, self.transferControllers[jobID] != nil else { return }
                        if self.activeTransferConflict == nil {
                            self.activeTransferConflict = prompt
                        } else {
                            self.pendingTransferConflicts.append(prompt)
                        }
                    }
                }
            )

            await MainActor.run {
                guard let self = weakSelf else { return }
                self.transferControllers.removeValue(forKey: jobID)
                self.transferJobs.removeAll { $0.id == jobID }
                self.pendingTransferConflicts.removeAll { $0.jobID == jobID }
                if self.activeTransferConflict?.jobID == jobID {
                    self.activeTransferConflict = nil
                    self.dequeueNextTransferConflict()
                }

                if clearClipboardOnSuccess && summary.completedCount > 0 && !summary.wasCancelled {
                    self.clipboard = nil
                }
                if !summary.movedPairs.isEmpty {
                    let steps = summary.movedPairs.reversed().map { AIUndoStep.moveBack(from: $0.to, to: $0.from) }
                    self.pushUndoBatch(AIUndoBatch(summary: "Move \(summary.movedPairs.count) item(s)", steps: steps))
                }

                if summary.wasCancelled {
                    self.showToast("Transfer cancelled (\(summary.completedCount) completed)")
                } else if let err = summary.errorMessage, summary.completedCount == 0 {
                    self.showToast("Transfer failed: \(err)", isError: true)
                } else {
                    let verb = mode == .copy ? "Copied" : "Moved"
                    let skipNote = summary.skippedCount > 0 ? " (\(summary.skippedCount) skipped)" : ""
                    let undoNote = summary.movedPairs.isEmpty ? "" : " (⌘Z to undo)"
                    self.showToast("\(verb) \(summary.completedCount) item(s) to \(stdDest.lastPathComponent)\(skipNote)\(undoNote)")
                }

                self.reload()
                if reloadSecondary && self.showSplitPane {
                    self.loadSecondaryDirectory(self.secondaryDir)
                }
            }
        }
    }

    public func togglePauseTransfer(jobID: UUID) {
        guard let controller = transferControllers[jobID] else { return }
        let paused = controller.togglePause()
        if let idx = transferJobs.firstIndex(where: { $0.id == jobID }) {
            transferJobs[idx].isPaused = paused
        }
    }

    public func cancelTransfer(jobID: UUID) {
        transferControllers[jobID]?.cancel()
        pendingTransferConflicts.removeAll { $0.jobID == jobID }
        if activeTransferConflict?.jobID == jobID {
            activeTransferConflict = nil
            dequeueNextTransferConflict()
        }
    }

    public func resolveTransferConflict(choice: TransferConflictChoice, applyToAll: Bool) {
        guard let prompt = activeTransferConflict else { return }
        activeTransferConflict = nil
        transferControllers[prompt.jobID]?.resolveConflict(
            TransferConflictDecision(choice: choice, applyToAll: applyToAll)
        )
        dequeueNextTransferConflict()
    }

    private func dequeueNextTransferConflict() {
        guard activeTransferConflict == nil else { return }
        while !pendingTransferConflicts.isEmpty {
            let next = pendingTransferConflicts.removeFirst()
            if transferControllers[next.jobID] != nil {
                activeTransferConflict = next
                return
            }
        }
    }

    public func dropMove(urls: [URL], into destDir: URL) {
        let stdDest = destDir.standardizedFileURL
        let validSources = urls.map(\.standardizedFileURL).filter { src in
            src != stdDest && src.deletingLastPathComponent() != stdDest && !stdDest.path.hasPrefix(src.path + "/")
        }
        guard !validSources.isEmpty else { return }
        enqueueTransfer(
            mode: .cut,
            sources: validSources,
            destDir: stdDest,
            clearClipboardOnSuccess: false,
            reloadSecondary: showSplitPane && stdDest == secondaryDir.standardizedFileURL
        )
    }

    public func pushUndoBatch(_ batch: AIUndoBatch) {
        guard !batch.steps.isEmpty else { return }
        aiUndoStack.append(batch)
        if aiUndoStack.count > 30 {
            aiUndoStack.removeFirst()
        }
    }

    public func trashSelection(paths: [URL]? = nil) {
        let targets = paths ?? selectedPathsList()
        guard !targets.isEmpty else { return }
        let worker = fsWorker
        Task.detached {
            do {
                let count = try await worker.trashItems(targets)
                await MainActor.run { [weak self] in
                    self?.showToast("Moved \(count) item(s) to Trash")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Trash failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func requestPermanentDelete(paths: [URL]? = nil) {
        let targets = paths ?? selectedPathsList()
        guard !targets.isEmpty else { return }
        confirmPermDeletePaths = targets
    }

    public func confirmPermanentDelete() {
        guard let targets = confirmPermDeletePaths else { return }
        confirmPermDeletePaths = nil
        let worker = fsWorker
        Task.detached {
            do {
                let count = try await worker.permanentlyDelete(targets)
                await MainActor.run { [weak self] in
                    self?.showToast("Permanently deleted \(count) item(s)")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Delete failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func showProperties(for url: URL) {
        propertiesSHA256 = nil
        propertiesSHA256Loading = false
        let worker = fsWorker
        Task.detached {
            do {
                let props = try await worker.getProperties(for: url)
                await MainActor.run { [weak self] in
                    self?.propertiesModal = props
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Cannot read properties: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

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
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            showToast("Moved duplicate \(url.lastPathComponent) to Trash")
            scanDuplicatesInStorageDir()
            reload()
        } catch {
            showToast("Cannot trash \(url.lastPathComponent): \(error.localizedDescription)", isError: true)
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
        showSplitPane.toggle()
        if showSplitPane {
            let startDir = currentTab?.currentDir ?? FileManager.default.homeDirectoryForCurrentUser
            loadSecondaryDirectory(startDir)
        }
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

    private func loadSecondaryDirectory(_ dir: URL) {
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

    // MARK: - Preview & Quick Look

    public func clearPreview() {
        previewTask?.cancel()
        aiSummaryTask?.cancel()
        previewTargetURL = nil
        previewPayload = .none
        aiPreviewSummary = nil
        aiPreviewLoading = false
    }

    public func syncPreviewWithFocus() {
        guard let entry = currentTab?.focusedEntry else {
            clearPreview()
            return
        }
        NativeQuickLookController.shared.updateIfVisible(for: [entry.path])
        if showPreviewPane || quickLookOpen {
            requestPreview(for: entry.path)
        }
    }

    public func setPreviewPaneWidth(_ width: CGFloat, maxWidth: CGFloat) {
        let clamped = max(240, min(maxWidth, width))
        previewPaneWidth = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "ui.previewPaneWidth")
    }

    public func resetPreviewPaneWidth() {
        previewPaneWidth = 380
        UserDefaults.standard.set(380.0, forKey: "ui.previewPaneWidth")
    }

    public func setSidebarWidth(_ width: CGFloat, maxWidth: CGFloat = 340) {
        let clamped = min(max(width, 180), max(220, maxWidth))
        sidebarWidth = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "ui.sidebarWidth")
    }

    public func resetSidebarWidth() {
        sidebarWidth = 220
        UserDefaults.standard.set(220.0, forKey: "ui.sidebarWidth")
    }

    // MARK: - Details View Column Customization

    private func persistDetailsColumns() {
        if let data = try? JSONEncoder().encode(detailsColumns) {
            UserDefaults.standard.set(data, forKey: "ui.detailsColumns.v1")
        }
    }

    public func toggleDetailsColumn(_ col: DetailsColumnID) {
        guard col != .name else { return }
        if let idx = detailsColumns.order.firstIndex(of: col) {
            detailsColumns.order.remove(at: idx)
        } else {
            detailsColumns.order.append(col)
        }
        persistDetailsColumns()
    }

    public func setDetailsColumnWidth(_ col: DetailsColumnID, width: CGFloat) {
        let clamped = min(max(Double(width), col.minWidth), col.maxWidth)
        detailsColumns.widths[col.rawValue] = clamped
        persistDetailsColumns()
    }

    public func resetDetailsColumnWidth(_ col: DetailsColumnID) {
        detailsColumns.widths.removeValue(forKey: col.rawValue)
        persistDetailsColumns()
    }

    public func moveDetailsColumn(from source: DetailsColumnID, to target: DetailsColumnID) {
        guard source != target,
              let fromIdx = detailsColumns.order.firstIndex(of: source),
              let toIdx = detailsColumns.order.firstIndex(of: target) else { return }
        let moved = detailsColumns.order.remove(at: fromIdx)
        detailsColumns.order.insert(moved, at: toIdx)
        persistDetailsColumns()
    }

    public func moveDetailsColumnByOffset(_ col: DetailsColumnID, delta: Int) {
        guard let idx = detailsColumns.order.firstIndex(of: col) else { return }
        let target = idx + delta
        guard target >= 0, target < detailsColumns.order.count else { return }
        detailsColumns.order.swapAt(idx, target)
        persistDetailsColumns()
    }

    public func resetDetailsColumns() {
        detailsColumns = .defaultConfig
        persistDetailsColumns()
        showToast("Reset columns to default")
    }

    public func zoomInPreview() {
        previewAutoFit = false
        previewImageZoom = min(4.0, ((previewImageZoom + 0.25) * 100).rounded() / 100)
    }

    public func zoomOutPreview() {
        previewAutoFit = false
        previewImageZoom = max(0.5, ((previewImageZoom - 0.25) * 100).rounded() / 100)
    }

    public func zoomFitPreview() {
        previewAutoFit = true
        previewImageZoom = 1.0
        previewFitToken &+= 1
    }

    public func toggleQuickLook() {
        if quickLookOpen {
            quickLookOpen = false
            return
        }
        guard let entry = currentTab?.focusedEntry else { return }
        quickLookOpen = true
        requestPreview(for: entry.path)
    }

    public func openNativeQuickLook() {
        let targets = selectedPathsList()
        guard !targets.isEmpty else { return }
        quickLookOpen = false
        NativeQuickLookController.shared.toggle(for: targets)
    }

    public func requestPreview(for url: URL) {
        let std = url.standardizedFileURL
        if previewTargetURL == std, case .loading = previewPayload { return }
        previewTargetURL = std
        previewShowSource = false
        previewAutoFit = true
        previewImageZoom = 1.0
        previewRotationQuarterTurns = 0
        previewGen &+= 1
        let gen = previewGen
        previewPayload = .loading(std)
        aiPreviewSummary = nil
        aiPreviewLoading = false
        aiSummaryTask?.cancel()
        previewTask?.cancel()
        let engine = previewEngine
        previewTask = Task.detached(priority: .userInitiated) {
            let payload = await engine.loadPreview(for: std)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.previewGen == gen else { return }
                self.previewPayload = payload
            }
        }
    }

    // MARK: - Everything-Style Global Search

    private func startBackgroundIndexer() {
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

    private func selectedSearchExportItems() -> [SearchResultItem] {
        let files = searchFileResults
        if searchCheckedPaths.isEmpty {
            return files
        }
        return files.filter { searchCheckedPaths.contains($0.url.path) }
    }

    private func sanitizedSearchExportSlug() -> String {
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
        let count = items.count
        Task.detached(priority: .userInitiated) {
            do {
                try content.write(to: dest, atomically: true, encoding: .utf8)
                await MainActor.run { [weak self] in
                    self?.showToast("Saved playlist (\(count) files) → \(dest.lastPathComponent)")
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

    // MARK: - AI Assistant (Plan -> Preview Diff -> Apply -> Undo)

    public func openAIModal() {
        aiError = nil
        aiModalOpen = true
    }

    public func closeAIModal() {
        aiTask?.cancel()
        aiBusy = false
        aiModalOpen = false
    }

    public func saveAISettings() {
        AIConfigStore.save(aiConfig)
        AIKeychain.saveGeminiAPIKey(aiGeminiKeyDraft)
        aiSettingsOpen = false
        showToast("Saved AI settings (\(aiConfig.provider.shortLabel))")
    }

    public func requestAIPlan(preset: String? = nil) {
        if let preset {
            aiPrompt = preset
        }
        let instruction = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, let tab = currentTab else { return }

        aiTask?.cancel()
        aiBusy = true
        aiError = nil
        aiPlan = nil

        let assistant = aiAssistant
        let dir = tab.currentDir
        let entries = tab.filteredEntries
        let selectedFile = tab.focusedEntry?.path
        let config = aiConfig
        let apiKey = AIKeychain.loadGeminiAPIKey()

        aiTask = Task.detached(priority: .userInitiated) {
            do {
                let plan = try await assistant.generateFilePlan(
                    instruction: instruction,
                    baseDir: dir,
                    entries: entries,
                    selectedFile: selectedFile,
                    config: config,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.aiBusy = false
                    if let viewAction = plan.viewAction {
                        self.executeAIViewAction(viewAction)
                        self.aiModalOpen = false
                        self.aiPlan = nil
                    } else {
                        self.aiPlan = plan
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    self?.aiBusy = false
                    self?.aiError = error.localizedDescription
                }
            }
        }
    }

    public func executeAIViewAction(_ action: AIViewAction) {
        guard activeTabIndex < tabs.count else { return }
        switch action {
        case .filter(let term):
            setFilterText(term)
            showToast("Filtered by \"\(term)\"")
        case .sort(let key, let order):
            tabs[activeTabIndex].sortKey = key
            tabs[activeTabIndex].sortOrder = order
            tabs[activeTabIndex].rebuildView()
            showToast("Sorted by \(key.rawValue.capitalized) (\(order == .asc ? "Asc" : "Desc"))")
        case .selectMatching(let term):
            let lower = term.lowercased()
            let matched = tabs[activeTabIndex].filteredEntries.filter {
                $0.nameLower.contains(lower) || $0.extensionLower == lower
            }
            tabs[activeTabIndex].selectedPaths = Set(matched.map(\.path))
            showToast("Selected \(matched.count) item(s) matching \"\(term)\"")
        case .previewFile(let name):
            if let row = tabs[activeTabIndex].filteredEntries.firstIndex(where: { $0.name == name }) {
                selectRow(row)
                showPreviewPane = true
                syncPreviewWithFocus()
                showToast("Previewing \"\(name)\"")
            }
        case .searchFolder(let query):
            searchOverlayOpen = true
            searchMode = .currentFolder
            runGlobalSearch(query)
        }
    }

    public func toggleAIPlannedOp(id: UUID) {
        guard var plan = aiPlan,
              let idx = plan.operations.firstIndex(where: { $0.id == id }),
              plan.operations[idx].isValid else { return }
        plan.operations[idx].enabled.toggle()
        aiPlan = plan
    }

    public func applyAIPlan() {
        guard let plan = aiPlan, plan.enabledValidCount > 0 else { return }
        aiBusy = true
        aiError = nil
        let assistant = aiAssistant

        Task.detached(priority: .userInitiated) {
            let result = await assistant.executePlan(plan)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.aiBusy = false

                // Sync any applied tags into UserStore so already-tagged files update immediately in UI
                if !result.taggedOps.isEmpty {
                    for (url, tag) in result.taggedOps {
                        try? self.userStore.setTags(paths: [url], tag: tag)
                    }
                    self.tagVersion &+= 1
                }

                // Always preserve undo steps for any operations that succeeded (even on partial mid-batch error)
                if !result.undoBatch.steps.isEmpty {
                    self.aiUndoStack.append(result.undoBatch)
                    if self.aiUndoStack.count > 20 {
                        self.aiUndoStack.removeFirst()
                    }
                }

                if let err = result.errorMessage {
                    self.aiError = "Execution stopped after \(result.appliedCount) change(s): \(err)"
                    if result.appliedCount > 0 {
                        self.reload()
                    }
                } else {
                    self.aiModalOpen = false
                    self.aiPlan = nil
                    let undoHint = result.undoBatch.steps.isEmpty ? "" : " — press ⌘Z to undo"
                    self.showToast("AI applied \(result.appliedCount) change(s)\(undoHint)")
                    self.reload()
                }
            }
        }
    }

    public func undoLastAIBatch() {
        guard let batch = aiUndoStack.popLast() else {
            showToast("Nothing to undo", isError: false)
            return
        }
        let assistant = aiAssistant
        Task.detached(priority: .userInitiated) {
            do {
                let count = try await assistant.undoBatch(batch)
                await MainActor.run { [weak self] in
                    self?.showToast("Undid \(count) AI change(s)")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Undo failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func summarizeCurrentPreview() {
        guard let url = previewTargetURL else { return }
        aiSummaryTask?.cancel()
        aiPreviewLoading = true
        aiPreviewSummary = nil

        let assistant = aiAssistant
        let config = aiConfig
        let apiKey = AIKeychain.loadGeminiAPIKey()

        aiSummaryTask = Task.detached(priority: .userInitiated) {
            do {
                let summary = try await assistant.summarizeFile(
                    url: url,
                    question: nil,
                    config: config,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.previewTargetURL == url else { return }
                    self.aiPreviewLoading = false
                    self.aiPreviewSummary = summary
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.previewTargetURL == url else { return }
                    self.aiPreviewLoading = false
                    self.aiPreviewSummary = "Error: \(error.localizedDescription)"
                }
            }
        }
    }
}
