import SwiftUI
import AppKit

extension PreviewPaneView {
    /// Cover, details and the opening chapters of an EPUB/FB2/MOBI/AZW3 book as plain, selectable text.
    @ViewBuilder
    func ebookPreview(book: EbookPreviewInfo, fileSize: UInt64, palette p: Palette) -> some View {
        let details = [book.format, book.language.isEmpty ? nil : book.language, formatSize(fileSize)]
            .compactMap { $0 }
            .joined(separator: " · ")
        let z = vm.previewTextScale
        // Same base size the app font scale gives body text, multiplied by the preview text size.
        let bodyPt = max(9.0, AppFonts.bodySize + AppFonts.fontSizeOffset) * z
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("E-book")
                    .font(AppFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(p.document)
                Text("· \(book.format)")
                    .font(AppFonts.mono(10.5))
                    .foregroundStyle(p.textMuted)
                Spacer()
                zoomPill(palette: p)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(p.bgCard.opacity(0.6))

        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    if let cover = book.cover {
                        Image(decorative: cover, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 110, maxHeight: 165)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(p.imageOutline, lineWidth: 0.5))
                            .accessibilityLabel("Book cover")
                    } else {
                        Image(systemName: "book.closed")
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(p.document)
                            .frame(width: 70, height: 96)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title)
                            .font(AppFonts.ui(15, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        if !book.authors.isEmpty {
                            Text(book.authors.joined(separator: ", "))
                                .font(AppFonts.ui(12))
                                .foregroundStyle(p.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !book.publisher.isEmpty {
                            Text(book.publisher)
                                .font(AppFonts.ui(11))
                                .foregroundStyle(p.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(details)
                            .font(AppFonts.mono(10.5))
                            .foregroundStyle(p.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let message = book.message {
                    Label(message, systemImage: book.drm ? "lock.fill" : "exclamationmark.triangle")
                        .font(AppFonts.ui(11.5))
                        .foregroundStyle(p.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !book.description.isEmpty {
                    Text(book.description)
                        .font(.system(size: bodyPt))
                        .italic()
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }

                if !book.blocks.isEmpty {
                    Divider().overlay(p.border)
                }

                ForEach(book.blocks) { block in
                    Text(block.text)
                        .font(.system(size: bodyPt, weight: block.isHeading ? .semibold : .regular))
                        .foregroundStyle(block.isHeading ? p.textPrimary : p.textSecondary)
                        .lineSpacing(block.isHeading ? 0 : 3 * z)
                        .padding(.top, block.isHeading ? 8 : 0)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }

                if book.truncated {
                    Text("Preview shows the opening of the book. Open it to keep reading.")
                        .font(AppFonts.ui(11))
                        .foregroundStyle(p.textMuted)
                        .padding(.top, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        }
    }
}
