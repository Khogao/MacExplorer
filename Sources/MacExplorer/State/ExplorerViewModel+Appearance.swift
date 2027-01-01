import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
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

    // MARK: - Thumbnail Size (Grid & Photos Library)

    public static let thumbnailSizeRange: ClosedRange<CGFloat> = 84...240
    public static let defaultThumbnailSize: CGFloat = 120

    public func setThumbnailSize(_ size: CGFloat) {
        let clamped = min(max(size.rounded(), Self.thumbnailSizeRange.lowerBound), Self.thumbnailSizeRange.upperBound)
        guard clamped != thumbnailSize else { return }
        thumbnailSize = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "ui.thumbnailSize")
    }

    public func increaseThumbnailSize() {
        setThumbnailSize(thumbnailSize + 20)
    }

    public func decreaseThumbnailSize() {
        setThumbnailSize(thumbnailSize - 20)
    }

    public func resetThumbnailSize() {
        setThumbnailSize(Self.defaultThumbnailSize)
    }

    public func setTheme(_ mode: ThemeMode) {
        themeMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "ui.themeMode")
        applySystemAppearance()
        showToast("Appearance: \(mode.label)")
    }

    public func setIconStyle(_ style: IconStyle) {
        guard iconStyle != style else { return }
        iconStyle = style
        UserDefaults.standard.set(style.rawValue, forKey: "ui.iconStyle")
        showToast("Icons: \(style.label)")
    }

    public func setDefaultShowHidden(_ enabled: Bool) {
        defaultShowHidden = enabled
        UserDefaults.standard.set(enabled, forKey: "ui.defaultShowHidden")
    }

    public func setDefaultShowPreviewPane(_ enabled: Bool) {
        defaultShowPreviewPane = enabled
        UserDefaults.standard.set(enabled, forKey: "ui.defaultShowPreviewPane")
    }

    public func openSettings(category: SettingsCategory = .general) {
        settingsCategory = category
        settingsModalOpen = true
    }

    public func closeSettings() {
        settingsModalOpen = false
    }

    public func reindexAllFromSettings() {
        indexMode = .indexing
        startBackgroundIndexer()
        showToast("Re-indexing files in background…")
    }

    func applySystemAppearance() {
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

    public func toggleTabBar() {
        showTabBar.toggle()
        UserDefaults.standard.set(showTabBar, forKey: "ui.showTabBar")
    }

    public func togglePathBar() {
        showPathBar.toggle()
        UserDefaults.standard.set(showPathBar, forKey: "ui.showPathBar")
    }

    public func toggleStatusBar() {
        showStatusBar.toggle()
        UserDefaults.standard.set(showStatusBar, forKey: "ui.showStatusBar")
    }

    public func showAllBars() {
        showTabBar = true
        showPathBar = true
        showStatusBar = true
        UserDefaults.standard.set(true, forKey: "ui.showTabBar")
        UserDefaults.standard.set(true, forKey: "ui.showPathBar")
        UserDefaults.standard.set(true, forKey: "ui.showStatusBar")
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
        resignTextInputFocus()
        persistCurrentFolderPreference()
        if mode == .columns {
            ensureColumnsLoaded()
        }
    }

    func persistCurrentFolderPreference() {
        guard activeTabIndex < tabs.count else { return }
        let tab = tabs[activeTabIndex]
        guard !tab.isPhotosLibrary && tab.activeTag == nil else { return }
        let pref = FolderViewPreference(viewMode: tab.viewMode, sortKey: tab.sortKey, sortOrder: tab.sortOrder)
        userStore.setFolderPreference(pref, for: tab.currentDir)
    }

    func applySavedFolderPreference(for url: URL, tabIndex: Int) {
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
}
