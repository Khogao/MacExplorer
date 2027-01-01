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

public enum NASModalMode: Equatable, Sendable {
    case add
    case edit(NetworkLocation)
}

public enum ActivePane: String, CaseIterable, Sendable {
    case sidebar
    case primary
    case secondary
    case preview
}

public enum SettingsCategory: String, CaseIterable, Identifiable, Sendable {
    case general = "General"
    case appearance = "Appearance & View"
    case preview = "Preview"
    case aiAgent = "AI File Agent"
    case shortcuts = "Shortcuts"

    public var id: String { rawValue }
    public var label: String { rawValue }

    public var sfSymbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintbrush"
        case .preview: return "eye"
        case .aiAgent: return "sparkles"
        case .shortcuts: return "keyboard"
        }
    }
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
    @Published public var iconStyle: IconStyle = {
        if let raw = UserDefaults.standard.string(forKey: "ui.iconStyle"),
           let style = IconStyle(rawValue: raw) {
            return style
        }
        return .nativeFinder
    }()
    @Published public var defaultShowHidden: Bool = UserDefaults.standard.bool(forKey: "ui.defaultShowHidden")
    @Published public var defaultShowPreviewPane: Bool = {
        if UserDefaults.standard.object(forKey: "ui.defaultShowPreviewPane") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "ui.defaultShowPreviewPane")
    }()
    @Published public var settingsModalOpen: Bool = false
    @Published public var settingsCategory: SettingsCategory = .general
    @Published public var uiFontOffset: CGFloat = AppFonts.fontSizeOffset
    @Published public var thumbnailSize: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "ui.thumbnailSize")
        return saved >= 84 ? min(240, max(84, CGFloat(saved))) : 120
    }()
    @Published public var showSidebar: Bool = true
    @Published public var showPreviewPane: Bool = true
    @Published public var showTabBar: Bool = {
        if UserDefaults.standard.object(forKey: "ui.showTabBar") == nil { return true }
        return UserDefaults.standard.bool(forKey: "ui.showTabBar")
    }()
    @Published public var showPathBar: Bool = {
        if UserDefaults.standard.object(forKey: "ui.showPathBar") == nil { return true }
        return UserDefaults.standard.bool(forKey: "ui.showPathBar")
    }()
    @Published public var showStatusBar: Bool = {
        if UserDefaults.standard.object(forKey: "ui.showStatusBar") == nil { return true }
        return UserDefaults.standard.bool(forKey: "ui.showStatusBar")
    }()
    public var hasHiddenBars: Bool {
        !showTabBar || !showPathBar || !showStatusBar
    }
    @Published public var quickLookOpen: Bool = false

    @Published public var editingAddress: Bool = false
    @Published public var addressDraft: String = ""

    @Published public var clipboard: ClipboardState? = nil
    @Published public var renameState: RenameState? = nil
    @Published public var newFolderModalOpen: Bool = false
    @Published public var newFolderDraft: String = "New Folder"
    @Published public var connectNASModalOpen: Bool = false
    @Published public var discoveredHosts: [DiscoveredNetworkHost] = []
    @Published public var isScanningLAN: Bool = false
    @Published public var nasModalMode: NASModalMode = .add
    @Published public var nasModalProtocol: NetworkProtocol = .smb
    @Published public var nasModalAddress: String = "smb://"
    @Published public var nasModalLabel: String = ""
    @Published public var nasModalAuthMode: NetworkAuthMode = .registered
    @Published public var nasModalUsername: String = ""
    @Published public var nasModalPassword: String = ""
    @Published public var nasModalSavePassword: Bool = true
    @Published public var nasDiscoveredShares: [RemoteShareItem] = []
    @Published public var nasIsLoadingShares: Bool = false
    @Published public var nasSharesAuthRequired: Bool = false
    @Published public var nasShowHiddenShares: Bool = false
    @Published public var nasIsConnecting: Bool = false
    @Published public var nasModalError: String? = nil
    @Published public var connectingLocationIDs: Set<UUID> = []

    public var connectingLocationID: UUID? {
        connectingLocationIDs.first
    }

    public var nasLabelDraft: String {
        get { nasModalLabel }
        set { nasModalLabel = newValue }
    }

    public var nasAddressDraft: String {
        get { nasModalAddress }
        set { nasModalAddress = newValue }
    }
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
    var storageScanTask: Task<Void, Never>? = nil
    var duplicatesScanTask: Task<Void, Never>? = nil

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
    @Published public var activePane: ActivePane = .primary
    @Published public var splitPaneRatio: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "ui.splitPaneRatio")
        return (saved >= 0.22 && saved <= 0.78) ? CGFloat(saved) : 0.50
    }()
    @Published public var showDualPaneDiff: Bool = false
    @Published public var dualPaneDiffOnlyChanges: Bool = false
    /// Last Folder Diff result and the listings it came from; every row reads the diff, so it is computed once per listing change.
    var dualPaneDiffCache: (left: [FileEntry], right: [FileEntry], summary: PowerToolsEngine.FolderDiffSummary)?
    @Published public var secondaryDir: URL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    @Published public var secondaryEntries: [FileEntry] = []
    @Published public var secondaryLoading: Bool = false
    @Published public var secondarySelectedPath: URL? = nil
    var secondaryHistory: [URL] = []
    public var secondaryCanGoBack: Bool { !secondaryHistory.isEmpty }

    // Transfer Queue (streaming MB/s, Pause/Cancel, Conflict Resolution)
    @Published public var transferJobs: [TransferJobState] = []
    @Published public var activeTransferConflict: TransferConflictPrompt? = nil
    var pendingTransferConflicts: [TransferConflictPrompt] = []
    var transferControllers: [UUID: TransferJobController] = [:]

    @Published public var previewPayload: PreviewPayload = .none
    @Published public var previewTargetURL: URL? = nil
    @Published public var previewShowSource: Bool = false
    /// Files with no matching viewer show a plain info card; the 4 KB hex dump only when this is on.
    @Published public var previewShowHex: Bool = UserDefaults.standard.bool(forKey: "preview.showHex") {
        didSet { UserDefaults.standard.set(previewShowHex, forKey: "preview.showHex") }
    }
    @Published public var previewAutoFit: Bool = true
    @Published public var previewImageZoom: CGFloat = 1.0
    /// Text size for text-like previews (txt/code, Markdown, CSV, JSON, HTML, Office, PDF, e-book).
    /// Unlike image zoom it is kept across files and app launches.
    @Published public var previewTextScale: CGFloat = ExplorerViewModel.storedPreviewTextScale() {
        didSet { UserDefaults.standard.set(Double(previewTextScale), forKey: "preview.textScale") }
    }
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
    @Published public var selectedPhotoIndex: Int? = nil
    @Published public var selectedPhotoFullImage: NSImage? = nil
    @Published public var selectedPhotoPlayerItem: AVPlayerItem? = nil
    @Published public var selectedPhotoLoading: Bool = false
    @Published public var selectedPhotoCloudProgress: Double? = nil
    var photoPreviewTask: Task<Void, Never>? = nil
    var photoGridColumnCount: Int = 4

    // Live grid column count (updated by FileTableView.gridView for 2D arrow navigation)
    public var gridColumnCount: Int = 4

    // Miller Columns cache
    @Published public var columnCache: [URL: [FileEntry]] = [:]
    var columnRequested: Set<URL> = []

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
    var treeLoadingPaths: Set<String> = []

    @Published public var toast: ToastMessage? = nil

    // NTFS & External Linux Partition Manager
    @Published public var ntfsDriverStatus: NTFSDriverStatus? = nil
    @Published public var ntfsSetupModalDrive: DriveInfo? = nil
    @Published public var ntfsBusy: Bool = false
    @Published public var linuxPartitions: [ExternalLinuxPartition] = []
    /// Linux partition waiting for the in-app mount confirmation (nothing runs until a Mount button is pressed).
    @Published public var linuxMountPrompt: ExternalLinuxPartition? = nil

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

    let fsWorker = FileSystemWorker()
    let ntfsManager = NTFSManager()
    let archiveEngine = ArchiveEngine()
    let searchIndexer = SearchIndexer()
    let contentSearch = ContentSearchEngine()
    let previewEngine = PreviewEngine()
    let aiAssistant = AIAssistant()
    public let userStore: UserStore
    let networkDiscoverer: NetworkDiscovering
    let networkMounter: NetworkMounting
    let networkCredentialStore: NetworkCredentialStoring

    var nextTabID: UInt64 = 2
    var previewGen: UInt64 = 0
    var previewTask: Task<Void, Never>?
    var searchTask: Task<Void, Never>?
    var toastTask: Task<Void, Never>?
    var aiTask: Task<Void, Never>?
    var aiSummaryTask: Task<Void, Never>?
    var nasDiscoveryActive: Bool = false
    var nasDiscoveryLifecycleTask: Task<Void, Never>? = nil
    var nasDiscoveryTimeoutTask: Task<Void, Never>? = nil
    var nasShareBrowseTask: Task<Void, Never>? = nil
    var nasConnectTask: Task<Void, Never>? = nil
    var nasResolveTask: Task<Void, Never>? = nil
    var sessionMountedDrives: [UUID: DriveInfo] = [:]
    var volumeObservers: [NSObjectProtocol] = []
    var diskArbitrationMonitor: DiskArbitrationMonitor?

    public var palette: Palette {
        Palette.forMode(themeMode, iconStyle: iconStyle)
    }

    public var currentTab: TabState? {
        guard activeTabIndex >= 0, activeTabIndex < tabs.count else { return nil }
        return tabs[activeTabIndex]
    }

    public init(
        initialDir: URL? = nil,
        userStore: UserStore? = nil,
        networkDiscoverer: NetworkDiscovering? = nil,
        networkMounter: NetworkMounting? = nil,
        networkCredentialStore: NetworkCredentialStoring? = nil
    ) {
        self.userStore = userStore ?? UserStore()
        self.networkDiscoverer = networkDiscoverer ?? NetworkDiscoveryEngine()
        self.networkMounter = networkMounter ?? NetFSNetworkMountManager()
        self.networkCredentialStore = networkCredentialStore ?? KeychainNetworkCredentialStore()

        let startDir = initialDir ?? FileManager.default.homeDirectoryForCurrentUser
        var first = TabState(id: 1, initialDir: startDir.standardizedFileURL)
        first.showHidden = UserDefaults.standard.bool(forKey: "ui.defaultShowHidden")
        self.tabs = [first]
        self.activeTabIndex = 0
        self.showPreviewPane = self.defaultShowPreviewPane
        self.quickAccess = defaultQuickAccess()
        self.pinnedFolders = self.userStore.pinnedFolders
        self.networkLocations = self.userStore.networkLocations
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

    func startVolumeMountObserver() {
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
        diskArbitrationMonitor = DiskArbitrationMonitor { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshVolumes()
            }
        }
    }

    isolated deinit {
        let nc = NSWorkspace.shared.notificationCenter
        for token in volumeObservers {
            nc.removeObserver(token)
        }
        volumeObservers.removeAll()
        diskArbitrationMonitor = nil
    }
}
