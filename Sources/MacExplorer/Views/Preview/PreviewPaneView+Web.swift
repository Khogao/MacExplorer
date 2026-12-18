import SwiftUI
import AppKit
import AVKit

extension PreviewPaneView {
    @ViewBuilder
    func webPreview(url: URL, rawLines: [String], truncated: Bool, fileSize: UInt64, label: String, palette p: Palette) -> some View {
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
    }

    @ViewBuilder
    func pdfPreview(url: URL, fileSize: UInt64, palette p: Palette) -> some View {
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
    }

    @ViewBuilder
    func quickLookDocPreview(url: URL, kindLabel: String, fileSize: UInt64, palette p: Palette) -> some View {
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
    }
}
