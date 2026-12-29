import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Preview & Quick Look

    public func clearPreview() {
        previewTask?.cancel()
        aiSummaryTask?.cancel()
        previewTargetURL = nil
        previewPayload = .none
        aiPreviewSummary = nil
        aiPreviewLoading = false
    }

    public func setActivePane(_ pane: ActivePane) {
        guard activePane != pane else { return }
        activePane = pane
        if pane == .primary || pane == .secondary {
            syncPreviewWithFocus()
        }
    }

    public func showsAccentBorder(for pane: ActivePane) -> Bool {
        activePane == pane && (pane != .primary || showSplitPane)
    }

    public func syncPreviewWithFocus() {
        let targetURL: URL?
        if showSplitPane && activePane == .secondary {
            targetURL = secondarySelectedPath
        } else {
            targetURL = currentTab?.focusedEntry?.path
        }
        guard let url = targetURL else {
            clearPreview()
            return
        }
        NativeQuickLookController.shared.updateIfVisible(for: [url])
        if showPreviewPane || quickLookOpen {
            requestPreview(for: url)
        }
    }

    public func setPreviewPaneWidth(_ width: CGFloat, maxWidth: CGFloat, persist: Bool = true) {
        guard width.isFinite else { return }
        let clamped = max(240, min(maxWidth, width))
        previewPaneWidth = clamped
        if persist {
            persistPreviewPaneWidth()
        }
    }

    public func persistPreviewPaneWidth() {
        UserDefaults.standard.set(Double(previewPaneWidth), forKey: "ui.previewPaneWidth")
    }

    public func resetPreviewPaneWidth() {
        previewPaneWidth = 380
        persistPreviewPaneWidth()
    }

    public func setSidebarWidth(_ width: CGFloat, maxWidth: CGFloat = 340, persist: Bool = true) {
        guard width.isFinite else { return }
        let clamped = min(max(width, 180), max(220, maxWidth))
        sidebarWidth = clamped
        if persist {
            persistSidebarWidth()
        }
    }

    public func persistSidebarWidth() {
        UserDefaults.standard.set(Double(sidebarWidth), forKey: "ui.sidebarWidth")
    }

    public func resetSidebarWidth() {
        sidebarWidth = 220
        persistSidebarWidth()
    }

    public func setSplitPaneRatio(_ ratio: CGFloat, persist: Bool = true) {
        guard ratio.isFinite else { return }
        let clamped = min(max(ratio, 0.22), 0.78)
        splitPaneRatio = clamped
        if persist {
            persistSplitPaneRatio()
        }
    }

    public func persistSplitPaneRatio() {
        UserDefaults.standard.set(Double(splitPaneRatio), forKey: "ui.splitPaneRatio")
    }

    public func resetSplitPaneRatio() {
        splitPaneRatio = 0.50
        persistSplitPaneRatio()
    }
}
