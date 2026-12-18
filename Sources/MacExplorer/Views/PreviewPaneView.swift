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
                    Text(isModal ? "QUICK LOOK" : "PREVIEW")
                        .font(AppFonts.ui(10.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(p.accent)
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
                    if vm.previewPayload.supportsSourceToggle {
                        Button {
                            vm.previewShowSource.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: vm.previewShowSource ? "doc.richtext" : "chevron.left.forwardslash.chevron.right")
                                    .font(.system(size: 10.5))
                                Text(vm.previewShowSource ? "View" : "Code")
                                    .font(AppFonts.ui(11, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(p.textPrimary)
                            .padding(.horizontal, 7)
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
                            Text(vm.aiPreviewLoading ? "…" : "AI")
                                .font(AppFonts.ui(11, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(p.accent)
                        .padding(.horizontal, 7)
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
                            Text("QL")
                                .font(AppFonts.ui(11, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(p.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgCard))
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("Open native Apple Quick Look panel")
                    .accessibilityLabel("Open native macOS Quick Look")

                    Button {
                        MacSystemActions.openDefault(url)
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
            if vm.previewShowSource {
                codeScrollView(language: label, lines: rawLines, truncated: truncated, fileSize: fileSize, palette: p)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "globe")
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.accent)
                        Text(label)
                            .font(AppFonts.mono(10.5, weight: .semibold))
                            .foregroundStyle(p.accent)
                        Text("· \(formatSize(fileSize))")
                            .font(AppFonts.mono(10.5))
                            .foregroundStyle(p.textMuted)
                        Spacer()
                        zoomPill(palette: p)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(p.bgCard.opacity(0.6))

                    HTMLWebPreviewView(url: url, zoomFactor: vm.previewImageZoom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

        case .pdf(let url, let fileSize):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("PDF Document")
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.document)
                    Text("· \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    zoomPill(palette: p)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                NativePDFPreviewView(
                    url: url,
                    zoomFactor: vm.previewImageZoom,
                    autoFit: vm.previewAutoFit,
                    fitToken: vm.previewFitToken
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        case .media(let url, let isVideo, let fileSize, let meta):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(isVideo ? "Video" : "Audio")
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.media)
                    if let res = meta.resolution {
                        Text("· \(res)")
                            .font(AppFonts.mono(10.5))
                            .foregroundStyle(p.textMuted)
                    }
                    if let dur = meta.durationSeconds {
                        Text("· \(formatDuration(dur))")
                            .font(AppFonts.mono(10.5))
                            .foregroundStyle(p.textMuted)
                    }
                    Text("· \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                if isVideo {
                    NativeMediaPreviewView(url: url)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 14) {
                        Spacer(minLength: 8)
                        if let art = meta.artwork {
                            Image(decorative: art, scale: 1.0)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 200, maxHeight: 200)
                                .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                                        .stroke(p.imageOutline, lineWidth: 1)
                                )
                                .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                                    .fill(p.bgCard)
                                    .frame(width: 140, height: 140)
                                Image(systemName: "music.note")
                                    .font(.system(size: 46, weight: .light))
                                    .foregroundStyle(p.media)
                            }
                        }

                        VStack(spacing: 3) {
                            Text(meta.title ?? url.deletingPathExtension().lastPathComponent)
                                .font(AppFonts.ui(15, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                            if let artist = meta.artist {
                                let subtitle = meta.album.map { "\(artist) · \($0)" } ?? artist
                                Text(subtitle)
                                    .font(AppFonts.ui(12))
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 16)

                        NativeMediaPreviewView(url: url)
                            .frame(height: 54)
                            .padding(.horizontal, 16)

                        Spacer(minLength: 8)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

        case .webMedia(let url, let isVideo, let fileSize, let formatLabel):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(formatLabel)
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.media)
                    Text("· \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                WebMediaPreviewView(url: url, isVideo: isVideo)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        case .dashManifest(_, let tracks, let rawLines, let truncated, let fileSize):
            if vm.previewShowSource {
                codeScrollView(language: "MPEG-DASH (MPD)", lines: rawLines, truncated: truncated, fileSize: fileSize, palette: p)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text("MPEG-DASH Stream")
                            .font(AppFonts.mono(10.5, weight: .semibold))
                            .foregroundStyle(p.media)
                        Text("· \(tracks.count) tracks · \(formatSize(fileSize))")
                            .font(AppFonts.mono(10.5))
                            .foregroundStyle(p.textMuted)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(p.bgCard.opacity(0.6))

                    ScrollView(.vertical) {
                        if tracks.isEmpty {
                            Text("Valid MPD manifest (switch to Code to inspect XML).")
                                .font(AppFonts.ui(12))
                                .foregroundStyle(p.textMuted)
                                .padding(14)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(tracks) { track in
                                    HStack(spacing: 8) {
                                        Image(systemName: track.mimeType.contains("audio") ? "waveform" : "film")
                                            .font(.system(size: 12))
                                            .foregroundStyle(p.media)
                                            .frame(width: 16)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(track.resolution ?? track.mimeType)
                                                .font(AppFonts.ui(12, weight: .semibold))
                                                .foregroundStyle(p.textPrimary)
                                            Text("Codec: \(track.codecs)" + (track.bandwidthKbps.map { " · \($0) kbps" } ?? ""))
                                                .font(AppFonts.mono(10.5))
                                                .foregroundStyle(p.textMuted)
                                        }
                                        Spacer()
                                    }
                                    .padding(8)
                                    .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCard))
                                }
                            }
                            .padding(10)
                        }
                    }
                }
            }

        case .universalMediaFallback(let url, let isVideo, let formatLabel, let hasFFmpeg, let fileSize):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(formatLabel)
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.media)
                    Text("· \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    Button("Open App") {
                        MacSystemActions.openDefault(url)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityLabel("Open media in default application")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                EmbeddedQuickLookView(url: url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !hasFFmpeg {
                    HStack(spacing: 8) {
                        Image(systemName: isVideo ? "film" : "music.note")
                            .font(.system(size: 11))
                            .foregroundStyle(p.accent)
                        Text("Install ffmpeg for inline \(formatLabel) playback")
                            .font(AppFonts.ui(11))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Button("Copy cmd") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("brew install ffmpeg", forType: .string)
                            vm.showToast("Copied 'brew install ffmpeg'")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .accessibilityLabel("Copy ffmpeg install command")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(p.bgToolbar)
                    .overlay(alignment: .top) {
                        Rectangle().fill(p.border).frame(height: 1)
                    }
                }
            }

        case .animatedImage(let url, let w, let h, let fileSize):
            VStack(spacing: 8) {
                GeometryReader { geo in
                    let availW = max(40, geo.size.width - 24)
                    let availH = max(40, geo.size.height - 24)
                    let imgW = max(1, CGFloat(w))
                    let imgH = max(1, CGFloat(h))
                    let fitScale = min(availW / imgW, availH / imgH)
                    let targetW = imgW * fitScale * vm.previewImageZoom
                    let targetH = imgH * fitScale * vm.previewImageZoom

                    if vm.previewAutoFit {
                        AnimatedImagePreviewView(url: url)
                            .padding(12)
                            .frame(width: geo.size.width, height: geo.size.height)
                    } else {
                        ScrollView([.horizontal, .vertical]) {
                            AnimatedImagePreviewView(url: url)
                                .frame(width: targetW, height: targetH)
                                .padding(12)
                                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 8) {
                    Text("Animated GIF · \(w) × \(h) px · \(formatSize(fileSize))")
                        .font(AppFonts.mono(11))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    zoomPill(palette: p)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }

        case .quickLookDoc(let url, let kindLabel, let fileSize):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(kindLabel)
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.document)
                    Text("· \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    zoomPill(palette: p)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                EmbeddedQuickLookView(
                    url: url,
                    zoomFactor: vm.previewAutoFit ? 1.0 : vm.previewImageZoom
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        case .csv(_, let headers, let rows, let rawLines, let truncated, let fileSize):
            if vm.previewShowSource {
                codeScrollView(language: "CSV", lines: rawLines, truncated: truncated, fileSize: fileSize, palette: p)
            } else {
                let z = vm.previewImageZoom
                let cellFont = max(9.0, min(20.0, 11.0 * z))
                let colW = max(90.0, min(320.0, 130.0 * z))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text("Table Preview")
                            .font(AppFonts.mono(10.5, weight: .semibold))
                            .foregroundStyle(p.code)
                        Text("· \(rows.count) rows · \(headers.count) cols · \(formatSize(fileSize))")
                            .font(AppFonts.mono(10.5))
                            .foregroundStyle(p.textMuted)
                        Spacer()
                        zoomPill(palette: p)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(p.bgCard.opacity(0.6))

                    GeometryReader { geo in
                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 1) {
                                if !headers.isEmpty {
                                    HStack(spacing: 1) {
                                        ForEach(Array(headers.enumerated()), id: \.offset) { _, h in
                                            Text(h)
                                                .font(.system(size: cellFont, weight: .semibold))
                                                .foregroundStyle(p.textPrimary)
                                                .frame(width: colW, alignment: .leading)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 5)
                                                .background(p.bgToolbar)
                                        }
                                    }
                                }
                                ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, cols in
                                    HStack(spacing: 1) {
                                        ForEach(0..<max(headers.count, cols.count), id: \.self) { cIdx in
                                            Text(cIdx < cols.count ? cols[cIdx] : "")
                                                .font(.system(size: cellFont, design: .monospaced))
                                                .foregroundStyle(p.textSecondary)
                                                .lineLimit(1)
                                                .frame(width: colW, alignment: .leading)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(rIdx % 2 == 0 ? p.bgCanvas : p.bgCard.opacity(0.4))
                                        }
                                    }
                                }
                            }
                            .padding(8)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                        }
                    }
                }
            }

        case .jsonTree(_, let nodes, let rawLines, let truncated, let fileSize):
            if vm.previewShowSource {
                codeScrollView(language: "JSON", lines: rawLines, truncated: truncated, fileSize: fileSize, palette: p)
            } else {
                let treeFont = max(9.0, min(20.0, 11.0 * vm.previewImageZoom))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text("JSON Tree")
                            .font(AppFonts.mono(10.5, weight: .semibold))
                            .foregroundStyle(p.code)
                        Text("· \(formatSize(fileSize))")
                            .font(AppFonts.mono(10.5))
                            .foregroundStyle(p.textMuted)
                        Spacer()
                        zoomPill(palette: p)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(p.bgCard.opacity(0.6))

                    List(nodes, children: \.children) { node in
                        HStack(spacing: 6) {
                            Text(node.key)
                                .font(.system(size: treeFont, weight: .semibold, design: .monospaced))
                                .foregroundStyle(p.textPrimary)
                            Text(node.valueSummary)
                                .font(.system(size: treeFont, design: .monospaced))
                                .foregroundStyle(jsonColor(node.leafKind, palette: p))
                                .lineLimit(1)
                                .textSelection(.enabled)
                        }
                    }
                    .listStyle(.inset)
                }
            }

        case .image(let imgURL, let cgImage, let w, let h, let fileSize, let exifSummary):
            let rotDeg = Double(vm.previewRotationQuarterTurns) * 90.0
            let isOddRot = (vm.previewRotationQuarterTurns % 2) != 0
            VStack(spacing: 8) {
                GeometryReader { geo in
                    let availW = max(40, geo.size.width - 24)
                    let availH = max(40, geo.size.height - 24)
                    let imgW = max(1, CGFloat(isOddRot ? h : w))
                    let imgH = max(1, CGFloat(isOddRot ? w : h))
                    let fitScale = min(availW / imgW, availH / imgH)
                    let targetW = CGFloat(w) * fitScale * vm.previewImageZoom
                    let targetH = CGFloat(h) * fitScale * vm.previewImageZoom

                    if vm.previewAutoFit {
                        Image(decorative: cgImage, scale: 1.0)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: isOddRot ? availH : availW, maxHeight: isOddRot ? availW : availH)
                            .clipShape(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                    .stroke(p.imageOutline, lineWidth: 1)
                            )
                            .rotationEffect(.degrees(rotDeg))
                            .padding(12)
                            .frame(width: geo.size.width, height: geo.size.height)
                    } else {
                        ScrollView([.horizontal, .vertical]) {
                            Image(decorative: cgImage, scale: 1.0)
                                .resizable()
                                .scaledToFit()
                                .frame(width: targetW, height: targetH)
                                .clipShape(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                        .stroke(p.imageOutline, lineWidth: 1)
                                )
                                .rotationEffect(.degrees(rotDeg))
                                .padding(12)
                                .frame(
                                    minWidth: max(geo.size.width, (isOddRot ? targetH : targetW) + 24),
                                    minHeight: max(geo.size.height, (isOddRot ? targetW : targetH) + 24)
                                )
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("\(w) × \(h) px · \(formatSize(fileSize))")
                            .font(AppFonts.mono(11))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                        if let exifSummary {
                            Text("· \(exifSummary)")
                                .font(AppFonts.mono(10))
                                .foregroundStyle(p.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 6) {
                        Button {
                            vm.copyOCRTextFromImage(url: imgURL)
                        } label: {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                                .frame(width: 24, height: 22)
                                .background(Capsule().fill(p.bgCard))
                                .overlay(Capsule().stroke(p.border, lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Copy Text from Image (Offline OCR)")
                        .accessibilityLabel("Copy Text from Image using OCR")

                        Menu {
                            Button { vm.convertImageFile(imgURL, format: .png, stripMetadata: false) } label: {
                                Label("Convert to PNG", systemImage: "photo")
                            }
                            Button { vm.convertImageFile(imgURL, format: .jpeg, stripMetadata: false) } label: {
                                Label("Convert to JPEG", systemImage: "photo")
                            }
                            Button { vm.convertImageFile(imgURL, format: .heic, stripMetadata: false) } label: {
                                Label("Convert to HEIC", systemImage: "photo")
                            }
                            Divider()
                            Button { vm.convertImageFile(imgURL, format: .jpeg, stripMetadata: true) } label: {
                                Label("Save Clean Copy (Strip GPS / EXIF)", systemImage: "location.slash")
                            }
                        } label: {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                                .frame(width: 24, height: 22)
                                .background(Capsule().fill(p.bgCard))
                                .overlay(Capsule().stroke(p.border, lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Convert Image Format / Strip GPS & EXIF")
                        .accessibilityLabel("Convert Image Format or Strip Metadata")

                        Button {
                            vm.copyImageFileToClipboard(imgURL)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                                .frame(width: 24, height: 22)
                                .background(Capsule().fill(p.bgCard))
                                .overlay(Capsule().stroke(p.border, lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Copy Image to Clipboard")
                        .accessibilityLabel("Copy Image to Clipboard")

                        Spacer(minLength: 4)
                        rotatePill(palette: p)
                        zoomPill(palette: p)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }

        case .code(_, let language, let lines, let truncated, let fileSize):
            codeScrollView(language: language, lines: lines, truncated: truncated, fileSize: fileSize, palette: p)

        case .markdown(_, let raw, let truncated, let fileSize):
            if vm.previewShowSource {
                codeScrollView(language: "Markdown", lines: raw.components(separatedBy: .newlines), truncated: truncated, fileSize: fileSize, palette: p)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text("Markdown")
                            .font(AppFonts.mono(10.5, weight: .semibold))
                            .foregroundStyle(p.markdown)
                        Text("· \(formatSize(fileSize))")
                            .font(AppFonts.mono(10.5))
                            .foregroundStyle(p.textMuted)
                        if truncated {
                            Text("(truncated)")
                                .font(AppFonts.ui(10.5))
                                .foregroundStyle(p.warning)
                        }
                        Spacer()
                        zoomPill(palette: p)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(p.bgCard.opacity(0.6))

                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(raw.components(separatedBy: .newlines).prefix(1500).enumerated()), id: \.offset) { _, line in
                                markdownLineView(line, zoom: vm.previewImageZoom, palette: p)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .textSelection(.enabled)
                    }
                }
            }

        case .archive(let url, let formatLabel, let entries, let total, let fileSize):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(formatLabel)
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.archive)
                    Text("· \(total) entries · \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    Button {
                        vm.extractArchiveHere(url)
                    } label: {
                        Label("Extract Here", systemImage: "tray.and.arrow.down")
                            .font(AppFonts.ui(10.5, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityLabel("Extract entire archive into subfolder")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(entries.enumerated()), id: \.offset) { _, item in
                            let isFolder = item.hasSuffix("/")
                            HStack(spacing: 6) {
                                Image(systemName: isFolder ? "folder.fill" : "doc")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(isFolder ? p.folder : p.textMuted)
                                    .frame(width: 14)
                                Text(item)
                                    .font(AppFonts.mono(11))
                                    .foregroundStyle(isFolder ? p.folder : p.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                if !isFolder {
                                    Button {
                                        vm.extractSingleArchiveEntry(item, from: url)
                                    } label: {
                                        Image(systemName: "arrow.down.doc")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(p.accent)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Extract '\(URL(fileURLWithPath: item).lastPathComponent)' here")
                                    .accessibilityLabel("Extract single file \(item)")
                                }
                            }
                            .padding(.vertical, 1)
                        }
                    }
                    .padding(10)
                }
            }

        case .directory(_, let folders, let files, let sample):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(p.folder)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(folders) folders · \(files) files")
                            .font(AppFonts.ui(13, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Text("\(folders + files) visible items")
                            .font(AppFonts.mono(11))
                            .foregroundStyle(p.textMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)

                Divider().overlay(p.border)

                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(sample.enumerated()), id: \.offset) { _, item in
                            HStack(spacing: 6) {
                                Image(systemName: item.isDir ? "folder.fill" : "doc")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(item.isDir ? p.folder : p.textMuted)
                                    .frame(width: 14)
                                Text(item.name)
                                    .font(AppFonts.ui(12))
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }

        case .cloudPlaceholder(let url, let displayName, let fileSize):
            VStack(spacing: 14) {
                Image(systemName: "icloud.and.arrow.down")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(p.accent)

                VStack(spacing: 4) {
                    Text(displayName)
                        .font(AppFonts.ui(14, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                    Text(fileSize > 0 ? "Stored in iCloud · \(formatSize(fileSize))" : "Stored in iCloud")
                        .font(AppFonts.mono(11))
                        .foregroundStyle(p.textSecondary)
                }

                Text("This file is currently in iCloud Drive and not downloaded to this Mac.")
                    .font(AppFonts.ui(12))
                    .foregroundStyle(p.textMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)

                Button {
                    vm.downloadCloudItem(at: url, displayName: displayName)
                } label: {
                    Label("Download from iCloud", systemImage: "icloud.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .tint(p.accent)
                .accessibilityLabel("Download \(displayName) from iCloud")
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .packageInfo(let url, let typeLabel, let isPhotosLibrary):
            VStack(spacing: 14) {
                Image(systemName: isPhotosLibrary ? "photo.on.rectangle.angled" : "shippingbox.fill")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(isPhotosLibrary ? p.image : p.accent)

                VStack(spacing: 4) {
                    Text(url.lastPathComponent)
                        .font(AppFonts.ui(14, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(typeLabel)
                        .font(AppFonts.mono(11))
                        .foregroundStyle(p.textSecondary)
                }

                if isPhotosLibrary {
                    Text("Browse your Apple Photos albums, photos, and videos directly inside MacExplorer.")
                        .font(AppFonts.ui(12))
                        .foregroundStyle(p.textMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)

                    HStack(spacing: 8) {
                        Button("Open Photos Library") {
                            vm.openPhotosLibrary()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)

                        Button("Photos.app") {
                            MacSystemActions.openDefault(url)
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    HStack(spacing: 8) {
                        Button("Open") {
                            MacSystemActions.openDefault(url)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)

                        Button("Show Package Contents") {
                            vm.navigate(to: url)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .hex(_, let hexLines, let fileSize, let kindLabel):
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("\(kindLabel) · Binary Hex (first 4 KB)")
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                    Text("· \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                GeometryReader { geo in
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(hexLines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(AppFonts.mono(10.5))
                                    .foregroundStyle(p.textSecondary)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(10)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                    }
                }
            }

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
    private func photoAssetPreview(_ photo: PhotoAssetItem, palette p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(photo.isVideo ? "Photos Video" : "Photos Image")
                    .font(AppFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(p.image)
                if !photo.resolutionLabel.isEmpty {
                    Text("· \(photo.resolutionLabel)")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                }
                if photo.isVideo && !photo.durationLabel.isEmpty {
                    Text("· \(photo.durationLabel)")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                }
                Spacer()
                if !photo.isVideo {
                    rotatePill(palette: p)
                    zoomPill(palette: p)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(p.bgCard.opacity(0.6))

            if photo.isVideo, let playerItem = vm.selectedPhotoPlayerItem {
                PhotoKitVideoPlayerView(playerItem: playerItem, assetID: photo.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let img = vm.selectedPhotoFullImage {
                let rotDeg = Double(vm.previewRotationQuarterTurns) * 90.0
                let isOddRot = (vm.previewRotationQuarterTurns % 2) != 0
                GeometryReader { geo in
                    let availW = max(40, geo.size.width - 24)
                    let availH = max(40, geo.size.height - 24)
                    let rawW = max(1, img.size.width)
                    let rawH = max(1, img.size.height)
                    let imgW = isOddRot ? rawH : rawW
                    let imgH = isOddRot ? rawW : rawH
                    let fitScale = min(availW / imgW, availH / imgH)
                    let targetW = rawW * fitScale * vm.previewImageZoom
                    let targetH = rawH * fitScale * vm.previewImageZoom

                    if vm.previewAutoFit {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: isOddRot ? availH : availW, maxHeight: isOddRot ? availW : availH)
                            .rotationEffect(.degrees(rotDeg))
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                    } else {
                        ScrollView([.vertical, .horizontal], showsIndicators: true) {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: targetW, height: targetH)
                                .rotationEffect(.degrees(rotDeg))
                                .frame(
                                    minWidth: max(geo.size.width, (isOddRot ? targetH : targetW) + 24),
                                    minHeight: max(geo.size.height, (isOddRot ? targetW : targetH) + 24),
                                    alignment: .center
                                )
                        }
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading from Photos Library…")
                        .font(AppFonts.ui(12))
                        .foregroundStyle(p.textMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack(spacing: 10) {
                if let date = photo.creationDate {
                    Text(formatDate(date))
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                }
                if photo.isFavorite {
                    Label("Favorite", systemImage: "heart.fill")
                        .font(AppFonts.ui(10.5))
                        .foregroundStyle(p.danger)
                }
                Spacer()
                if let progress = vm.selectedPhotoCloudProgress, progress < 1.0 {
                    HStack(spacing: 4) {
                        Image(systemName: "icloud.and.arrow.down")
                            .font(.system(size: 10))
                            .foregroundStyle(p.accent)
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(AppFonts.mono(10))
                            .foregroundStyle(p.accent)
                    }
                } else if vm.selectedPhotoLoading {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(p.bgToolbar)
            .overlay(alignment: .top) {
                Rectangle().fill(p.border).frame(height: 1)
            }
        }
    }

    private func rotatePill(palette p: Palette) -> some View {
        HStack(spacing: 2) {
            Button {
                vm.rotatePreviewLeft()
            } label: {
                Image(systemName: "rotate.left")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Rotate Left 90°")
            .accessibilityLabel("Rotate Left 90 degrees")

            Button {
                vm.rotatePreviewRight()
            } label: {
                Image(systemName: "rotate.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Rotate Right 90°")
            .accessibilityLabel("Rotate Right 90 degrees")
        }
        .foregroundStyle(p.textPrimary)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(Capsule().fill(p.bgCard))
        .overlay(Capsule().stroke(p.border, lineWidth: 1))
        .fixedSize()
    }

    private func zoomPill(palette p: Palette) -> some View {
        HStack(spacing: 4) {
            Button {
                vm.zoomOutPreview()
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Zoom Out (- or ⌘-)")
            .accessibilityLabel("Zoom Out")

            Button {
                vm.zoomFitPreview()
            } label: {
                Text(vm.previewAutoFit ? "Fit" : "\(Int((vm.previewImageZoom * 100).rounded()))%")
                    .font(AppFonts.mono(10, weight: .semibold))
                    .foregroundStyle(vm.previewAutoFit ? p.accent : p.textPrimary)
                    .frame(minWidth: 32)
            }
            .buttonStyle(.plain)
            .help(vm.previewAutoFit ? "Auto Zoom-Fit active (0 or ⌘0)" : "Reset to Auto Zoom-Fit (0 or ⌘0)")
            .accessibilityLabel("Auto Zoom Fit")

            Button {
                vm.zoomInPreview()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Zoom In (+ or ⌘+)")
            .accessibilityLabel("Zoom In")
        }
        .foregroundStyle(p.textSecondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .liquidGlassCapsule(interactive: true)
        .fixedSize()
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func jsonColor(_ kind: JSONLeafKind, palette p: Palette) -> Color {
        switch kind {
        case .string: return p.folder
        case .number: return p.accent
        case .bool: return p.markdown
        case .null: return p.textMuted
        case .container: return p.textSecondary
        }
    }

    private func codeScrollView(language: String, lines: [String], truncated: Bool, fileSize: UInt64, palette p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language)
                    .font(AppFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(p.code)
                Text("· \(lines.count) lines · \(formatSize(fileSize))")
                    .font(AppFonts.mono(10.5))
                    .foregroundStyle(p.textMuted)
                if truncated {
                    Text("(truncated at 512 KB)")
                        .font(AppFonts.ui(10.5))
                        .foregroundStyle(p.warning)
                }
                Spacer()
                zoomPill(palette: p)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(p.bgCard.opacity(0.6))

            let scaledCodeSize = max(9.0, min(22.0, 11.5 * vm.previewImageZoom))
            let gutterW = max(36.0, ceil(scaledCodeSize * 3.2))
            let visibleLines = Array(lines.prefix(2000).enumerated())
            GeometryReader { geo in
                ScrollView([.vertical, .horizontal]) {
                    Group {
                        if visibleLines.count <= 400 {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(visibleLines, id: \.offset) { idx, line in
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("\(idx + 1)")
                                            .font(Font.system(size: scaledCodeSize, design: .monospaced).monospacedDigit())
                                            .foregroundStyle(p.textMuted.opacity(0.55))
                                            .frame(width: gutterW, alignment: .trailing)
                                        Text(SyntaxHighlighter.highlight(line: line, palette: p))
                                            .font(Font.system(size: scaledCodeSize, design: .monospaced))
                                            .fixedSize(horizontal: true, vertical: false)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        } else {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(visibleLines, id: \.offset) { idx, line in
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("\(idx + 1)")
                                            .font(Font.system(size: scaledCodeSize, design: .monospaced).monospacedDigit())
                                            .foregroundStyle(p.textMuted.opacity(0.55))
                                            .frame(width: gutterW, alignment: .trailing)
                                        Text(SyntaxHighlighter.highlight(line: line, palette: p))
                                            .font(Font.system(size: scaledCodeSize, design: .monospaced))
                                            .fixedSize(horizontal: true, vertical: false)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                    .padding(10)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                }
            }
        }
    }

    @ViewBuilder
    private func markdownLineView(_ line: String, zoom: CGFloat, palette p: Palette) -> some View {
        let z = max(0.7, min(2.2, zoom))
        if line.hasPrefix("### ") {
            Text(line.dropFirst(4))
                .font(.system(size: 13.5 * z, weight: .bold))
                .foregroundStyle(p.textPrimary)
                .padding(.top, 4)
        } else if line.hasPrefix("## ") {
            Text(line.dropFirst(3))
                .font(.system(size: 15.0 * z, weight: .bold))
                .foregroundStyle(p.accent)
                .padding(.top, 6)
        } else if line.hasPrefix("# ") {
            Text(line.dropFirst(2))
                .font(.system(size: 17.0 * z, weight: .bold))
                .foregroundStyle(p.textPrimary)
                .padding(.top, 6)
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
            HStack(alignment: .top, spacing: 6) {
                Text("•").foregroundStyle(p.accent)
                Text(inlineMarkdown(String(line.dropFirst(2))))
                    .font(.system(size: 12.5 * z))
                    .foregroundStyle(p.textPrimary)
            }
        } else if line.hasPrefix("```") {
            Text(line)
                .font(.system(size: 11.0 * z, design: .monospaced))
                .foregroundStyle(p.textMuted)
        } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
            Spacer().frame(height: 4)
        } else {
            Text(inlineMarkdown(line))
                .font(.system(size: 12.5 * z))
                .foregroundStyle(p.textPrimary)
        }
    }

    private func inlineMarkdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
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

private enum SyntaxHighlighter {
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
                    result[range].foregroundColor = p.folder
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

private struct PhotoKitVideoPlayerView: NSViewRepresentable {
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
