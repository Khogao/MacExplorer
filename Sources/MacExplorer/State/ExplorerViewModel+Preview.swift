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
}
