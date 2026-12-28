import SwiftUI
import AppKit
import AVKit

public struct PreviewPaneView: View {
    @ObservedObject var vm: ExplorerViewModel
    let isModal: Bool

    public init(vm: ExplorerViewModel, isModal: Bool = false) {
        self.vm = vm
        self.isModal = isModal
    }

    public var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 6) {
                if let photo = vm.selectedPhotoAsset, vm.currentTab?.isPhotosLibrary == true {
                    Image(systemName: photo.isVideo ? "video.fill" : "photo")
                        .font(.system(size: 11))
                        .foregroundStyle(p.image)
                    Text(photo.filename)
                        .font(AppFonts.ui(12.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: 50, alignment: .leading)
                        .layoutPriority(0)
                        .help(photo.filename)
                        .accessibilityLabel(photo.filename)

                    Spacer(minLength: 4)

                    Button {
                        vm.copyPhotoAssetToClipboard(photo)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.textSecondary)
                            .frame(width: 24, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Copy Image to Clipboard")
                    .accessibilityLabel("Copy Image to Clipboard")

                    if !photo.isVideo {
                        Button {
                            vm.copyOCRTextFromPhotoAsset(photo)
                        } label: {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.textSecondary)
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Copy Text from Photo (Offline OCR)")
                        .accessibilityLabel("Copy Text from Photo using OCR")
                    }

                    Button {
                        vm.exportPhotoAssetWithPanel(photo)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 10.5))
                            Text("Export")
                                .font(AppFonts.ui(11, weight: .medium))
                        }
                        .foregroundStyle(p.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgSelected))
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("Export original photo/video to folder")
                    .accessibilityLabel("Export original photo or video")

                    Button {
                        vm.deletePhotoAsset(photo)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.danger)
                            .frame(width: 24, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Delete Photo (Move to Recently Deleted)")
                    .accessibilityLabel("Delete Photo")
                } else {
                if isModal || vm.previewTargetURL == nil {
                    Text(isModal ? "Quick Look" : "Preview")
                        .font(AppFonts.ui(12, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize()
                }

                if let url = vm.previewTargetURL {
                    let headerTitle: String = {
                        if case .cloudPlaceholder(_, let displayName, _) = vm.previewPayload {
                            return displayName
                        }
                        return url.lastPathComponent
                    }()
                    Text(headerTitle)
                        .font(AppFonts.ui(12.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: 50, alignment: .leading)
                        .layoutPriority(0)
                        .help(headerTitle)
                        .accessibilityLabel(headerTitle)
                }

                Spacer(minLength: 4)

                if let url = vm.previewTargetURL {
                    ViewThatFits(in: .horizontal) {
                        previewHeaderActions(url: url, compact: false, palette: p)
                        previewHeaderActions(url: url, compact: true, palette: p)
                    }
                }
                }

                if isModal {
                    Button {
                        vm.quickLookOpen = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .padding(5)
                            .background(Circle().fill(p.bgCard))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close Quick Look")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(p.bgToolbar)
            .overlay(alignment: .bottom) {
                Rectangle().fill(p.border).frame(height: 1)
            }

            // Optional AI Quick Summary Banner
            if let summary = vm.aiPreviewSummary {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("AI Summary (\(vm.aiConfig.provider.shortLabel))", systemImage: "sparkles")
                            .font(AppFonts.ui(10, weight: .bold))
                            .foregroundStyle(p.accent)
                        Spacer()
                        if summary.hasPrefix("Error:") {
                            Button("Settings") {
                                vm.aiSettingsOpen = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        Button {
                            vm.aiPreviewSummary = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(p.textMuted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss AI Summary")
                    }
                    Text(summary)
                        .font(AppFonts.ui(11))
                        .foregroundStyle(p.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(p.bgCard.opacity(0.85))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(p.border).frame(height: 1)
                }
            }

            // Body
            previewBody(palette: p)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
                .background(
                    // The side pane stays under the Quick Look overlay; only the visible one zooms.
                    PreviewPinchCatcher(
                        isActive: { [isModal, vm] in isModal || !vm.quickLookOpen },
                        onPinch: { [vm] magnification in vm.pinchPreview(by: magnification) }
                    )
                )
        }
    }

    @ViewBuilder
    private func previewBody(palette p: Palette) -> some View {
        if let photo = vm.selectedPhotoAsset, vm.currentTab?.isPhotosLibrary == true {
            photoAssetPreview(photo, palette: p)
        } else {
        switch vm.previewPayload {
        case .none:
            VStack(spacing: 8) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 26))
                    .foregroundStyle(p.textMuted)
                Text("Select a file to preview")
                    .font(AppFonts.ui(12.5))
                    .foregroundStyle(p.textMuted)
                Text("Press Space for Quick Look")
                    .font(AppFonts.ui(11))
                    .foregroundStyle(p.textMuted.opacity(0.7))
            }

        case .loading(let url):
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading \(url.lastPathComponent)…")
                    .font(AppFonts.ui(12))
                    .foregroundStyle(p.textMuted)
            }

        case .web(let url, let rawLines, let truncated, let fileSize, let label):
            webPreview(url: url, rawLines: rawLines, truncated: truncated, fileSize: fileSize, label: label, palette: p)

        case .pdf(let url, let fileSize):
            pdfPreview(url: url, fileSize: fileSize, palette: p)

        case .media(let url, let isVideo, let fileSize, let meta):
            mediaPreview(url: url, isVideo: isVideo, fileSize: fileSize, meta: meta, palette: p)

        case .webMedia(let url, let isVideo, let fileSize, let formatLabel):
            webMediaPreview(url: url, isVideo: isVideo, fileSize: fileSize, formatLabel: formatLabel, palette: p)

        case .dashManifest(_, let tracks, let rawLines, let truncated, let fileSize):
            dashManifestPreview(tracks: tracks, rawLines: rawLines, truncated: truncated, fileSize: fileSize, palette: p)

        case .universalMediaFallback(let url, let isVideo, let formatLabel, let hasFFmpeg, let fileSize):
            universalMediaFallbackPreview(url: url, isVideo: isVideo, formatLabel: formatLabel, hasFFmpeg: hasFFmpeg, fileSize: fileSize, palette: p)

        case .animatedImage(let url, let w, let h, let fileSize):
            animatedImagePreview(url: url, w: w, h: h, fileSize: fileSize, palette: p)

        case .quickLookDoc(let url, let kindLabel, let fileSize):
            quickLookDocPreview(url: url, kindLabel: kindLabel, fileSize: fileSize, palette: p)

        case .csv(_, let headers, let rows, let rawLines, let truncated, let fileSize):
            csvPreview(headers: headers, rows: rows, rawLines: rawLines, truncated: truncated, fileSize: fileSize, palette: p)

        case .jsonTree(_, let nodes, let rawLines, let truncated, let fileSize):
            jsonTreePreview(nodes: nodes, rawLines: rawLines, truncated: truncated, fileSize: fileSize, palette: p)

        case .image(let imgURL, let cgImage, let w, let h, let fileSize, let exifSummary):
            imagePreview(imgURL: imgURL, cgImage: cgImage, w: w, h: h, fileSize: fileSize, exifSummary: exifSummary, palette: p)

        case .code(_, let language, let lines, let truncated, let fileSize):
            codeScrollView(language: language, lines: lines, truncated: truncated, fileSize: fileSize, palette: p)

        case .markdown(_, let raw, let truncated, let fileSize):
            markdownPreview(raw: raw, truncated: truncated, fileSize: fileSize, palette: p)

        case .ebook(_, let book, let fileSize):
            ebookPreview(book: book, fileSize: fileSize, palette: p)

        case .archive(let url, let formatLabel, let entries, let total, let fileSize):
            archivePreview(url: url, formatLabel: formatLabel, entries: entries, total: total, fileSize: fileSize, palette: p)

        case .directory(_, let folders, let files, let sample):
            directoryPreview(folders: folders, files: files, sample: sample, palette: p)

        case .cloudPlaceholder(let url, let displayName, let fileSize):
            cloudPlaceholderPreview(url: url, displayName: displayName, fileSize: fileSize, palette: p)

        case .packageInfo(let url, let typeLabel, let isPhotosLibrary):
            packageInfoPreview(url: url, typeLabel: typeLabel, isPhotosLibrary: isPhotosLibrary, palette: p)

        case .hex(_, let hexLines, let fileSize, let kindLabel):
            hexPreview(hexLines: hexLines, fileSize: fileSize, kindLabel: kindLabel, palette: p)

        case .error(_, let msg):
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 24))
                    .foregroundStyle(p.warning)
                Text(msg)
                    .font(AppFonts.ui(12.5))
                    .foregroundStyle(p.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
        }
        }
    }

    @ViewBuilder
    private func previewHeaderActions(url: URL, compact: Bool, palette p: Palette) -> some View {
        HStack(spacing: compact ? 4 : 6) {
            if vm.previewPayload.supportsSourceToggle {
                Button {
                    vm.previewShowSource.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: vm.previewShowSource ? "doc.richtext" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 10.5))
                        if !compact {
                            Text(vm.previewShowSource ? "View" : "Code")
                                .font(AppFonts.ui(11, weight: .medium))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, compact ? 6 : 7)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgSelected))
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .help(vm.previewShowSource ? "Switch to Live Rendered View" : "Switch to Raw Source Code")
                .accessibilityLabel(vm.previewShowSource ? "Switch to Rendered View" : "Switch to Source Code")
            }

            Button {
                vm.summarizeCurrentPreview()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5))
                    if !compact {
                        Text(vm.aiPreviewLoading ? "…" : "AI")
                            .font(AppFonts.ui(11, weight: .medium))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(p.accent)
                .padding(.horizontal, compact ? 6 : 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgCard))
                .fixedSize()
            }
            .buttonStyle(.plain)
            .disabled(vm.aiPreviewLoading)
            .help("Summarize this file with \(vm.aiConfig.provider.shortLabel)")
            .accessibilityLabel("Summarize file with AI")

            Button {
                vm.openNativeQuickLook()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "eye")
                        .font(.system(size: 10.5))
                    if !compact {
                        Text("QL")
                            .font(AppFonts.ui(11, weight: .medium))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(p.textSecondary)
                .padding(.horizontal, compact ? 6 : 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgCard))
                .fixedSize()
            }
            .buttonStyle(.plain)
            .help("Open native Apple Quick Look panel")
            .accessibilityLabel("Open native macOS Quick Look")

            Button {
                vm.openURLOrVirtualEntry(url)
            } label: {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 12.5))
                    .foregroundStyle(p.textSecondary)
            }
            .buttonStyle(.plain)
            .help("Open with Default App")
            .accessibilityLabel("Open with Default App")
        }
    }

}

public struct QuickLookModalOverlay: View {
    @ObservedObject var vm: ExplorerViewModel

    public var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { vm.quickLookOpen = false }

            PreviewPaneView(vm: vm, isModal: true)
                .frame(minWidth: 620, maxWidth: 920, minHeight: 460, maxHeight: 700)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .liquidGlassRounded(16, interactive: false)
                .shadow(color: .black.opacity(0.32), radius: 28, y: 14)
                .padding(36)
        }
    }
}

enum SyntaxHighlighter {
    private static let keywords: Set<String> = [
        "func", "let", "var", "struct", "class", "enum", "actor", "protocol", "import", "return",
        "if", "else", "guard", "switch", "case", "for", "while", "in", "public", "private", "internal",
        "static", "async", "await", "try", "catch", "throw", "throws", "nil", "true", "false", "self",
        "fn", "pub", "use", "mod", "match", "impl", "trait", "mut", "const", "type", "where", "def",
        "from", "as", "with", "yield", "lambda", "function", "export", "default", "interface", "package"
    ]

    static func highlight(line: String, palette p: Palette) -> AttributedString {
        var result = AttributedString(line)
        result.foregroundColor = p.textPrimary

        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("--") {
            result.foregroundColor = p.textMuted
            return result
        }

        // Highlight string literals and keywords lightly for sub-millisecond performance
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == "\"" || ch == "'" {
                let quote = ch
                let start = idx
                idx = line.index(after: idx)
                while idx < line.endIndex {
                    if line[idx] == "\\" {
                        idx = line.index(after: idx)
                        if idx < line.endIndex { idx = line.index(after: idx) }
                        continue
                    }
                    if line[idx] == quote {
                        idx = line.index(after: idx)
                        break
                    }
                    idx = line.index(after: idx)
                }
                if let range = Range(start..<idx, in: result) {
                    result[range].foregroundColor = p.document
                }
            } else if ch.isLetter || ch == "_" {
                let start = idx
                while idx < line.endIndex && (line[idx].isLetter || line[idx].isNumber || line[idx] == "_") {
                    idx = line.index(after: idx)
                }
                let word = String(line[start..<idx])
                if keywords.contains(word), let range = Range(start..<idx, in: result) {
                    result[range].foregroundColor = p.accent
                }
            } else {
                idx = line.index(after: idx)
            }
        }
        return result
    }
}

struct PhotoKitVideoPlayerView: NSViewRepresentable {
    let playerItem: AVPlayerItem
    let assetID: String

    final class Coordinator {
        var currentID: String = ""
        var player: AVPlayer?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .inline
        v.showsFullScreenToggleButton = true
        let player = AVPlayer(playerItem: playerItem)
        v.player = player
        context.coordinator.player = player
        context.coordinator.currentID = assetID
        return v
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if context.coordinator.currentID != assetID {
            context.coordinator.player?.pause()
            let player = AVPlayer(playerItem: playerItem)
            nsView.player = player
            context.coordinator.player = player
            context.coordinator.currentID = assetID
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: Coordinator) {
        coordinator.player?.pause()
        nsView.player = nil
        coordinator.player = nil
    }
}
