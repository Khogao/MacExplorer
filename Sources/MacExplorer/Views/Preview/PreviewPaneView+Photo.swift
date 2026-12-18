import SwiftUI
import AppKit
import AVKit

extension PreviewPaneView {
    @ViewBuilder
    func photoAssetPreview(_ photo: PhotoAssetItem, palette p: Palette) -> some View {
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

    func rotatePill(palette p: Palette) -> some View {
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

    func zoomPill(palette p: Palette) -> some View {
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
}
