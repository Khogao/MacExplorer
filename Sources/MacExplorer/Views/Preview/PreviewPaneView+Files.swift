import SwiftUI
import AppKit
import AVKit

extension PreviewPaneView {
    @ViewBuilder
    func archivePreview(url: URL, formatLabel: String, entries: [String], total: Int, fileSize: UInt64, palette p: Palette) -> some View {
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
                                .foregroundStyle(isFolder ? p.document : p.textPrimary)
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
    }

    @ViewBuilder
    func directoryPreview(folders: Int, files: Int, sample: [DirectorySampleItem], palette p: Palette) -> some View {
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
    }

    @ViewBuilder
    func cloudPlaceholderPreview(url: URL, displayName: String, fileSize: UInt64, palette p: Palette) -> some View {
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
    }

    @ViewBuilder
    func packageInfoPreview(url: URL, typeLabel: String, isPhotosLibrary: Bool, palette p: Palette) -> some View {
        VStack(spacing: 14) {
            if !isPhotosLibrary && DiskThumbnailCache.supportsAppIcon(extLower: url.pathExtension.lowercased()) {
                AppBundleIconView(
                    url: url,
                    size: 64,
                    fallbackSymbol: "app.dashed",
                    fallbackColor: p.executable
                )
            } else {
                Image(systemName: isPhotosLibrary ? "photo.on.rectangle.angled" : "shippingbox.fill")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(isPhotosLibrary ? p.image : p.accent)
            }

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
    }

    func showHexToggle(palette p: Palette) -> some View {
        Toggle("Show Hex", isOn: $vm.previewShowHex)
            .toggleStyle(.checkbox)
            .font(AppFonts.ui(11))
            .foregroundStyle(p.textSecondary)
            .fixedSize()
            .help("Show the first 4 KB of files that have no viewer as hex")
            .accessibilityLabel("Show Hex for files with no viewer")
    }

    /// No viewer fits this file: a plain info card, or the hex dump when "Show Hex" is ticked.
    @ViewBuilder
    func hexPreview(hexLines: [String], fileSize: UInt64, kindLabel: String, palette p: Palette) -> some View {
        if vm.previewShowHex {
            hexDumpView(hexLines: hexLines, fileSize: fileSize, kindLabel: kindLabel, palette: p)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "doc.questionmark")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(p.textMuted)
                    .accessibilityHidden(true)
                Text("No preview available")
                    .font(AppFonts.ui(13, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text("\(kindLabel) · \(formatSize(fileSize))")
                    .font(AppFonts.mono(11))
                    .foregroundStyle(p.textMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                showHexToggle(palette: p)
                    .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    func hexDumpView(hexLines: [String], fileSize: UInt64, kindLabel: String, palette p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("\(kindLabel) · Binary Hex (first 4 KB)")
                    .font(AppFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(p.textSecondary)
                Text("· \(formatSize(fileSize))")
                    .font(AppFonts.mono(10.5))
                    .foregroundStyle(p.textMuted)
                Spacer()
                showHexToggle(palette: p)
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
    }
}
