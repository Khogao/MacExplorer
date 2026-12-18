import SwiftUI
import AppKit
import AVKit

extension PreviewPaneView {
    @ViewBuilder
    func mediaPreview(url: URL, isVideo: Bool, fileSize: UInt64, meta: MediaMetadata, palette p: Palette) -> some View {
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
    }

    @ViewBuilder
    func webMediaPreview(url: URL, isVideo: Bool, fileSize: UInt64, formatLabel: String, palette p: Palette) -> some View {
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
    }

    @ViewBuilder
    func dashManifestPreview(tracks: [DASHStreamTrack], rawLines: [String], truncated: Bool, fileSize: UInt64, palette p: Palette) -> some View {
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
    }

    @ViewBuilder
    func universalMediaFallbackPreview(url: URL, isVideo: Bool, formatLabel: String, hasFFmpeg: Bool, fileSize: UInt64, palette p: Palette) -> some View {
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
                .overlay(alignment: .bottom) {
                    Rectangle().fill(p.border).frame(height: 1)
                }
            }

            EmbeddedQuickLookView(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    func animatedImagePreview(url: URL, w: Int, h: Int, fileSize: UInt64, palette p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Animated GIF")
                    .font(AppFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(p.image)
                Text("· \(w) × \(h) px · \(formatSize(fileSize))")
                    .font(AppFonts.mono(10.5))
                    .foregroundStyle(p.textMuted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                zoomPill(palette: p)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(p.bgCard.opacity(0.6))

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
        }
    }

    func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}
