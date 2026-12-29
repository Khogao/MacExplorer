import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Details View Column Customization

    func persistDetailsColumns() {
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

    public func setDetailsColumnWidth(_ col: DetailsColumnID, width: CGFloat, persist: Bool = true) {
        guard width.isFinite else { return }
        let clamped = min(max(Double(width), col.minWidth), col.maxWidth)
        detailsColumns.widths[col.rawValue] = clamped
        if persist {
            persistDetailsColumns()
        }
    }

    /// Smoothly resizes a column during live drag without writing UserDefaults on every frame.
    /// When dragging `Name` while it is auto-filled to the viewport width, adjusts the adjacent column
    /// so dragging left shrinks `Name` visibly instead of locking an oversized minimum width.
    public func resizeDetailsColumnLive(
        at index: Int,
        startWidth: CGFloat,
        adjacentStartWidth: CGFloat?,
        delta: CGFloat,
        isNameAutoFilled: Bool
    ) {
        guard index >= 0, index < detailsColumns.order.count, delta.isFinite else { return }
        let col = detailsColumns.order[index]
        if col == .name, isNameAutoFilled, let adjStart = adjacentStartWidth, index + 1 < detailsColumns.order.count {
            let nextCol = detailsColumns.order[index + 1]
            let proposedAdj = Double(adjStart - delta)
            let clampedAdj = min(max(proposedAdj, nextCol.minWidth), nextCol.maxWidth)
            detailsColumns.widths[nextCol.rawValue] = clampedAdj
            // If user dragged further right than the adjacent column can shrink, expand Name beyond viewport
            if delta > 0, proposedAdj < nextCol.minWidth {
                let overflow = nextCol.minWidth - proposedAdj
                let clampedName = min(max(Double(startWidth) + overflow, col.minWidth), col.maxWidth)
                detailsColumns.widths[col.rawValue] = clampedName
            } else if delta < 0 {
                // Keep Name flexible so shrinking the window later never traps an oversized min width
                detailsColumns.widths.removeValue(forKey: col.rawValue)
            }
            return
        }
        setDetailsColumnWidth(col, width: startWidth + delta, persist: false)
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

    public static let previewTextScaleRange: ClosedRange<CGFloat> = 0.7...3.0

    static func storedPreviewTextScale() -> CGFloat {
        let raw = UserDefaults.standard.double(forKey: "preview.textScale")
        guard raw > 0 else { return 1.0 }
        return min(previewTextScaleRange.upperBound, max(previewTextScaleRange.lowerBound, CGFloat(raw)))
    }

    /// Next text-size step (10% per step), clamped to `previewTextScaleRange`.
    public static func steppedPreviewTextScale(_ current: CGFloat, by steps: Int) -> CGFloat {
        let next = ((current * 10).rounded() + CGFloat(steps)) / 10
        return min(previewTextScaleRange.upperBound, max(previewTextScaleRange.lowerBound, next))
    }

    /// True when the current preview shows mostly text, so +/− change the text size instead of zoom.
    public var previewIsTextKind: Bool {
        switch previewPayload {
        case .code, .markdown, .csv, .jsonTree, .ebook, .web, .quickLookDoc, .pdf: return true
        default: return false
        }
    }

    public func zoomInPreview() {
        if previewIsTextKind {
            previewTextScale = Self.steppedPreviewTextScale(previewTextScale, by: 1)
            return
        }
        previewAutoFit = false
        previewImageZoom = min(4.0, ((previewImageZoom + 0.25) * 100).rounded() / 100)
    }

    /// Trackpad pinch: `magnification` is the per-event change (+0.05 ≈ 5% larger).
    public func pinchPreview(by magnification: CGFloat) {
        let factor = max(0.5, 1 + magnification)
        if previewIsTextKind {
            let range = Self.previewTextScaleRange
            previewTextScale = min(range.upperBound, max(range.lowerBound, previewTextScale * factor))
        } else {
            previewAutoFit = false
            previewImageZoom = min(4.0, max(0.5, previewImageZoom * factor))
        }
    }

    public func zoomOutPreview() {
        if previewIsTextKind {
            previewTextScale = Self.steppedPreviewTextScale(previewTextScale, by: -1)
            return
        }
        previewAutoFit = false
        previewImageZoom = max(0.5, ((previewImageZoom - 0.25) * 100).rounded() / 100)
    }

    public func zoomFitPreview() {
        if previewIsTextKind {
            previewTextScale = 1.0
            return
        }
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
        let isVirtual = ArchiveEngine.isVirtualURL(url)
        let std = isVirtual ? url : url.standardizedFileURL
        if previewTargetURL == std, case .loading = previewPayload { return }
        if isVirtual,
           let entry = currentTab?.filteredEntries.first(where: { $0.path == std }),
           entry.isDir {
            clearPreview()
            return
        }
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
        let archive = archiveEngine
        previewTask = Task.detached(priority: .userInitiated) {
            let targetForPreview: URL
            if let (archiveURL, innerPath) = ArchiveEngine.parseVirtualURL(std), !innerPath.isEmpty {
                let tmpDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("MacExplorerArchivePreview", isDirectory: true)
                try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                guard let extracted = try? await archive.extractSingleEntry(innerPath, from: archiveURL, into: tmpDir) else {
                    await MainActor.run { [weak self] in
                        guard let self, self.previewGen == gen else { return }
                        self.previewPayload = .none
                    }
                    return
                }
                targetForPreview = extracted
            } else {
                targetForPreview = std
            }
            let payload = await engine.loadPreview(for: targetForPreview)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.previewGen == gen else { return }
                self.previewPayload = payload
            }
        }
    }
}
