import SwiftUI
import AppKit
import AVKit

extension PreviewPaneView {
    @ViewBuilder
    func imagePreview(imgURL: URL, cgImage: CGImage, w: Int, h: Int, fileSize: UInt64, exifSummary: String?, palette p: Palette) -> some View {
        let rotDeg = Double(vm.previewRotationQuarterTurns) * 90.0
        let isOddRot = (vm.previewRotationQuarterTurns % 2) != 0
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("Image")
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.image)
                    Text("· \(w) × \(h) px · \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                }

                ScrollView(.horizontal, showsIndicators: false) {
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

                        rotatePill(palette: p)
                        zoomPill(palette: p)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(p.bgCard.opacity(0.6))

            if let exifSummary {
                Text(exifSummary)
                    .font(AppFonts.mono(10))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.bgCard.opacity(0.6))
            }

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
        }
    }
}
