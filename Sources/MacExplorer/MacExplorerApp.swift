import SwiftUI
import AppKit

@main
struct MacExplorerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var vm = ExplorerViewModel()

    init() {
        AppFonts.registerBundledFonts()
    }

    var body: some Scene {
        WindowGroup("MacExplorer") {
            MainWindowView(vm: vm)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear {
                    KeyboardRouter.shared.attach(viewModel: vm)
                    DispatchQueue.main.async {
                        vm.resignTextInputFocus()
                    }
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1320, height: 840)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { vm.settingsModalOpen.toggle() }
                    .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .newItem) {
                Button("New Tab") { vm.openNewTab() }
                    .keyboardShortcut("t", modifiers: .command)
                Button("Close Tab") { vm.closeActiveTab() }
                    .keyboardShortcut("w", modifiers: .command)
                Divider()
                Button("New Folder") { vm.openNewFolderModal() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }

            CommandMenu("Navigate") {
                Button("Instant Everything Search") { vm.openSearchOverlay() }
                    .keyboardShortcut("k", modifiers: .command)
                Button("AI File Assistant") { vm.openAIModal() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                Button("AI File Assistant (Alt)") { vm.openAIModal() }
                    .keyboardShortcut("i", modifiers: .command)
                Button("AI Provider Settings…") { vm.aiSettingsOpen = true }
                Button("Edit Path Bar") { vm.startEditingAddress() }
                    .keyboardShortcut("l", modifiers: .command)
                Divider()
                Button("Back") { vm.goBack() }
                    .keyboardShortcut("[", modifiers: .command)
                Button("Forward") { vm.goForward() }
                    .keyboardShortcut("]", modifiers: .command)
                Button("Enclosing Folder") { vm.goUp() }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                Button("Reload") { vm.reload() }
                    .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("Open Terminal Here") { vm.openTerminalHere() }
                    .keyboardShortcut("t", modifiers: [.command, .option])
            }

            CommandMenu("View") {
                Button("List View") { vm.setViewMode(.details) }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Grid View") { vm.setViewMode(.grid) }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Columns View") { vm.setViewMode(.columns) }
                    .keyboardShortcut("3", modifiers: .command)
                Divider()
                Button("Zoom In") { vm.zoomInPreview() }
                    .keyboardShortcut("=", modifiers: .command)
                Button("Zoom Out") { vm.zoomOutPreview() }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Zoom Fit / All (100%)") { vm.zoomFitPreview() }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
                Button("Toggle Sidebar") { vm.toggleSidebar() }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                Button("Toggle Dual-Pane Split View") { vm.toggleSplitPane() }
                    .keyboardShortcut("m", modifiers: .command)
                Button("Toggle Preview Pane") { vm.togglePreviewPane() }
                    .keyboardShortcut("p", modifiers: .option)
                Button(vm.showTabBar ? "Hide Tab Bar" : "Show Tab Bar") { vm.toggleTabBar() }
                    .keyboardShortcut("t", modifiers: [.command, .control])
                Button(vm.showPathBar ? "Hide Path Bar" : "Show Path Bar") { vm.togglePathBar() }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                Button(vm.showStatusBar ? "Hide Status Bar" : "Show Status Bar") { vm.toggleStatusBar() }
                    .keyboardShortcut("/", modifiers: .command)
                if vm.hasHiddenBars {
                    Button("Show All Bars") { vm.showAllBars() }
                }
                Button("Storage Breakdown") { vm.openStorageBreakdown() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Batch Rename Selected…") { vm.openBatchRename() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Toggle Hidden Files") { vm.toggleHiddenFiles() }
                    .keyboardShortcut(".", modifiers: [.command, .shift])
                Button("Toggle Dark / Light Theme") { vm.toggleTheme() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                Divider()
                Button("Increase Text Size") { vm.increaseUIFontSize() }
                    .keyboardShortcut("=", modifiers: [.command, .option])
                Button("Decrease Text Size") { vm.decreaseUIFontSize() }
                    .keyboardShortcut("-", modifiers: [.command, .option])
                Button("Reset Text Size") { vm.resetUIFontSize() }
                    .keyboardShortcut("0", modifiers: [.command, .option])
            }

            CommandMenu("File Actions") {
                Button("Undo Last File Action") {
                    if Self.isEditingTextInput() {
                        NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                    } else {
                        vm.undoLastAIBatch()
                    }
                }
                .keyboardShortcut("z", modifiers: .command)
                Divider()
                Button("Copy") {
                    if Self.shouldCopyResponderText() {
                        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                    } else {
                        vm.copySelection()
                    }
                }
                .keyboardShortcut("c", modifiers: .command)
                Button("Cut") {
                    if Self.isEditingTextInput() {
                        NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
                    } else {
                        vm.cutSelection()
                    }
                }
                .keyboardShortcut("x", modifiers: .command)
                Button("Paste") {
                    if Self.isEditingTextInput() {
                        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
                    } else {
                        vm.pasteHere()
                    }
                }
                .keyboardShortcut("v", modifiers: .command)
                Button("Select All") {
                    if Self.shouldSelectAllResponderText() {
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    } else {
                        vm.selectAll()
                    }
                }
                .keyboardShortcut("a", modifiers: .command)
                Divider()
                Button("Rename") {
                    guard !Self.isEditingTextInput() else { return }
                    vm.startRename()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Move to Trash") {
                    guard !Self.isEditingTextInput() else { return }
                    vm.trashSelection()
                }
                .keyboardShortcut(.delete, modifiers: .command)
                Button("Delete Permanently…") {
                    guard !Self.isEditingTextInput() else { return }
                    vm.requestPermanentDelete()
                }
                .keyboardShortcut(.delete, modifiers: [.command, .option])
            }
        }
    }

    @MainActor
    static func isEditingTextInput() -> Bool {
        guard let responder = NSApp?.keyWindow?.firstResponder else { return false }
        if let tv = responder as? NSTextView {
            return tv.isEditable
        }
        if let tf = responder as? NSTextField {
            return tf.isEditable && tf.currentEditor() != nil
        }
        return false
    }

    @MainActor
    private static func shouldCopyResponderText() -> Bool {
        if isEditingTextInput() { return true }
        if let tv = NSApp?.keyWindow?.firstResponder as? NSTextView,
           tv.selectedRange().length > 0 {
            return true
        }
        return false
    }

    @MainActor
    private static func shouldSelectAllResponderText() -> Bool {
        if isEditingTextInput() { return true }
        if let tv = NSApp?.keyWindow?.firstResponder as? NSTextView,
           tv.isSelectable {
            return true
        }
        return false
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        MainThreadWatchdog.shared.start()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

/// Handles Space (Quick Look), Up/Down arrows (including inside Search Overlay & live Quick Look),
/// Return (open), F2 (rename), and Escape without fighting active TextFields.
@MainActor
final class KeyboardRouter {
    static let shared = KeyboardRouter()
    private weak var vm: ExplorerViewModel?
    private var monitor: Any?
    private var initialKeyObserver: NSObjectProtocol?
    private var didResignInitialFocus: Bool = false

    func attach(viewModel: ExplorerViewModel) {
        self.vm = viewModel
        if !didResignInitialFocus && initialKeyObserver == nil {
            initialKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.didResignInitialFocus else { return }
                    self.didResignInitialFocus = true
                    if let obs = self.initialKeyObserver {
                        NotificationCenter.default.removeObserver(obs)
                        self.initialKeyObserver = nil
                    }
                    self.vm?.resignTextInputFocus()
                }
            }
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            if event.type == .scrollWheel {
                return self.handleScrollWheel(event: event)
            }
            return self.handle(event: event)
        }
    }

    private func handleScrollWheel(event: NSEvent) -> NSEvent? {
        guard let vm else { return event }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let userMods = mods.intersection([.command, .option, .control, .shift])
        guard userMods == [.command] else { return event }

        // Do not intercept while any modal/overlay/Quick Look is open
        if vm.quickLookOpen || vm.searchOverlayOpen || vm.aiModalOpen || vm.aiSettingsOpen || vm.settingsModalOpen
            || vm.newFolderModalOpen || vm.connectNASModalOpen || vm.confirmPermDeletePaths != nil
            || vm.propertiesModal != nil || vm.ntfsSetupModalDrive != nil || vm.linuxMountPrompt != nil
            || vm.storageModalOpen || vm.batchRenameModalOpen || vm.activeTransferConflict != nil {
            return event
        }

        // Only resize thumbnails in Grid (⌘2) or Photos Library mode
        guard vm.currentTab?.isPhotosLibrary == true || vm.currentTab?.viewMode == .grid else {
            return event
        }

        // Let Sidebar and Preview panes keep their own scroll/zoom if pointer is over them
        if let win = event.window {
            if win !== NSApp.mainWindow && win !== NSApp.keyWindow {
                return event
            }
            if vm.showSidebar, event.locationInWindow.x <= vm.sidebarWidth + 8 {
                return event
            }
            if vm.showPreviewPane, event.locationInWindow.x >= win.frame.width - vm.previewPaneWidth - 8 {
                return event
            }
        }

        let rawY = event.scrollingDeltaY
        guard rawY != 0 else { return event }
        let step: CGFloat = event.hasPreciseScrollingDeltas
            ? (rawY * 0.45)
            : (rawY > 0 ? 16 : -16)
        guard abs(step) >= 0.5 else { return nil }
        vm.setThumbnailSize((vm.thumbnailSize + step).rounded())
        return nil
    }

    private func handle(event: NSEvent) -> NSEvent? {
        guard let vm else { return event }
        let keyCode = event.keyCode
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape always dismisses overlays/modals
        if keyCode == 53 {
            if vm.settingsModalOpen {
                vm.closeSettings()
                return nil
            }
            if vm.aiSettingsOpen {
                vm.aiSettingsOpen = false
                return nil
            }
            if vm.aiModalOpen {
                vm.closeAIModal()
                return nil
            }
            if vm.searchOverlayOpen {
                vm.closeSearchOverlay()
                return nil
            }
            if vm.quickLookOpen {
                vm.quickLookOpen = false
                return nil
            }
            if vm.editingAddress {
                vm.editingAddress = false
                return nil
            }
            if vm.renameState != nil {
                vm.cancelRename()
                return nil
            }
            if vm.newFolderModalOpen {
                vm.newFolderModalOpen = false
                return nil
            }
            if vm.connectNASModalOpen {
                vm.closeConnectNASModal()
                return nil
            }
            if vm.confirmPermDeletePaths != nil {
                vm.confirmPermDeletePaths = nil
                return nil
            }
            if vm.propertiesModal != nil {
                vm.propertiesModal = nil
                return nil
            }
            if vm.ntfsSetupModalDrive != nil {
                vm.ntfsSetupModalDrive = nil
                return nil
            }
            if vm.linuxMountPrompt != nil {
                vm.linuxMountPrompt = nil
                return nil
            }
            if vm.storageModalOpen {
                vm.closeStorageModal()
                return nil
            }
            if vm.batchRenameModalOpen {
                vm.batchRenameModalOpen = false
                return nil
            }
            if vm.activeTransferConflict != nil {
                vm.resolveTransferConflict(choice: .skip, applyToAll: false)
                return nil
            }
            if MacExplorerApp.isEditingTextInput() {
                NSApp.keyWindow?.makeFirstResponder(nil)
                return nil
            }
            return event
        }

        // Up/Down navigation inside Instant Search Overlay
        if vm.searchOverlayOpen {
            let resultCount = vm.searchMode == .content ? vm.contentSearchResults.count : vm.searchResults.count
            if keyCode == 125 { // Down
                if resultCount > 0 {
                    vm.searchSelectedIndex = min(resultCount - 1, vm.searchSelectedIndex + 1)
                }
                return nil
            }
            if keyCode == 126 { // Up
                if vm.searchSelectedIndex > 0 {
                    vm.searchSelectedIndex -= 1
                }
                return nil
            }
            return event
        }

        // Block file-list shortcuts while any modal dialog is open
        if vm.aiModalOpen || vm.aiSettingsOpen || vm.settingsModalOpen || vm.newFolderModalOpen || vm.connectNASModalOpen
            || vm.confirmPermDeletePaths != nil || vm.propertiesModal != nil || vm.ntfsSetupModalDrive != nil || vm.linuxMountPrompt != nil
            || vm.storageModalOpen || vm.batchRenameModalOpen || vm.activeTransferConflict != nil {
            return event
        }

        // Do not intercept typing when an editable text input is focused
        if MacExplorerApp.isEditingTextInput() {
            return event
        }

        // Ignore modified shortcuts (handled by menu commands)
        let userMods = mods.intersection([.command, .option, .control, .shift])
        if userMods.contains(.command) || userMods.contains(.control) {
            return event
        }

        // Folder Tree keyboard navigation (Up/Down move, Right expand/step in, Left collapse/up 1 level)
        // NOTE: Arrow keys on macOS always include .numericPad & .function in modifierFlags, so check userMods.isEmpty!
        if vm.folderTreeFocused && vm.showSidebar && vm.showFolderTree && !vm.quickLookOpen && userMods.isEmpty {
            switch keyCode {
            case 126: // Up arrow -> previous folder in tree
                vm.moveFolderTreeSelection(delta: -1)
                return nil
            case 125: // Down arrow -> next folder in tree
                vm.moveFolderTreeSelection(delta: 1)
                return nil
            case 124: // Right arrow -> expand folder or step into first child
                vm.expandOrStepIntoFolderTree()
                return nil
            case 123: // Left arrow -> collapse folder or go up 1 level
                vm.collapseOrUpFolderTree()
                return nil
            case 36: // Return -> shift focus to file list
                vm.folderTreeFocused = false
                if vm.currentTab?.focusedIndex == nil, !(vm.currentTab?.filteredEntries.isEmpty ?? true) {
                    vm.selectRow(0)
                }
                return nil
            default:
                break
            }
        }

        switch keyCode {
        case 49: // Space -> Quick Look
            if userMods.isEmpty {
                vm.toggleQuickLook()
                return nil
            }
        case 24, 69: // '+' / '=' / Numpad '+' -> Zoom In
            if (userMods.isEmpty || userMods == [.shift]) && (vm.quickLookOpen || vm.showPreviewPane) {
                vm.zoomInPreview()
                return nil
            }
        case 27, 78: // '-' / Numpad '-' -> Zoom Out
            if userMods.isEmpty && (vm.quickLookOpen || vm.showPreviewPane) {
                vm.zoomOutPreview()
                return nil
            }
        case 29, 82: // '0' / Numpad '0' -> Fit All (100%)
            if userMods.isEmpty && (vm.quickLookOpen || vm.showPreviewPane) {
                vm.zoomFitPreview()
                return nil
            }
        case 123: // Left arrow (Grid: previous card; Columns: parent folder; Photos: previous photo)
            if userMods.isEmpty || userMods == [.shift] {
                if vm.handleArrowKey(.left, shift: userMods.contains(.shift)) {
                    return nil
                }
            }
        case 124: // Right arrow (Grid: next card; Columns: step into folder; Photos: next photo)
            if userMods.isEmpty || userMods == [.shift] {
                if vm.handleArrowKey(.right, shift: userMods.contains(.shift)) {
                    return nil
                }
            }
        case 125: // Down arrow (Details/Columns: +1 row; Grid/Photos: +1 visual row; live-updates Quick Look)
            if userMods.isEmpty || userMods == [.shift] {
                if vm.handleArrowKey(.down, shift: userMods.contains(.shift)) {
                    return nil
                }
            }
        case 126: // Up arrow (Details/Columns: -1 row; Grid/Photos: -1 visual row)
            if userMods.isEmpty || userMods == [.shift] {
                if vm.handleArrowKey(.up, shift: userMods.contains(.shift)) {
                    return nil
                }
            }
        case 36: // Return -> Open
            if !vm.quickLookOpen {
                vm.activateFocusedEntry()
                return nil
            }
        case 120: // F2 -> Rename
            if !vm.quickLookOpen {
                vm.startRename()
                return nil
            }
        case 51: // Backspace -> Go Up
            if userMods.isEmpty && !vm.quickLookOpen {
                vm.goUp()
                return nil
            }
        default:
            break
        }

        return event
    }
}
