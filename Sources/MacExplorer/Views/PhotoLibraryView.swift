import SwiftUI
import AppKit
import Photos

private final class PhotoThumbBox: ObservableObject {
    @Published var image: NSImage? = nil
    var loadedID: String = ""
    var activeRequestID: PHImageRequestID? = nil

    func cancelPending() {
        if let req = activeRequestID {
            PhotoLibraryEngine.shared.cancelImageRequest(req)
            activeRequestID = nil
        }
    }

    deinit {
        cancelPending()
    }
}

@MainActor
public struct PhotoLibraryView: View {
    @ObservedObject var vm: ExplorerViewModel

    public init(vm: ExplorerViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        VStack(spacing: 0) {
            filterBar(palette: p)

            if vm.photoAuthState == .limited {
                limitedAccessBanner(palette: p)
            }

            if !vm.photoAuthState.isAccessible {
                permissionGate(palette: p)
            } else if vm.photoLoading && vm.photoTotalCount == 0 {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Loading Photos Library…")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
            } else if vm.photoTotalCount == 0 {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(p.textMuted)
                    Text("No photos in \(vm.photoFilter.label)")
                        .font(AppFonts.ui(13.5, weight: .medium))
                        .foregroundStyle(p.textSecondary)
                    Text("Try switching filter above or open Apple Photos to check your library.")
                        .font(AppFonts.ui(11.5))
                        .foregroundStyle(p.textMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
            } else {
                GeometryReader { geo in
                    let cardMinWidth = min(vm.thumbnailSize, max(84, geo.size.width - 24))
                    let colCount = ExplorerViewModel.gridColumnCount(
                        forWidth: geo.size.width,
                        minCardWidth: cardMinWidth,
                        spacing: 8,
                        horizontalPadding: 24
                    )
                    let cols = Array(repeating: GridItem(.flexible(minimum: cardMinWidth), spacing: 8), count: colCount)
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVGrid(columns: cols, spacing: 8) {
                                ForEach(0..<vm.photoTotalCount, id: \.self) { index in
                                    if let asset = PhotoLibraryEngine.shared.assetItem(at: index) {
                                        PhotoGridCellView(
                                            vm: vm,
                                            asset: asset,
                                            index: index,
                                            isSelected: vm.selectedPhotoAsset?.id == asset.id,
                                            palette: p
                                        )
                                        .id(index)
                                    }
                                }
                            }
                            .id(vm.photoSnapshotVersion)
                            .padding(12)
                        }
                        .background(p.bgCanvas)
                        .onAppear {
                            vm.photoGridColumnCount = colCount
                        }
                        .onChange(of: colCount) { _, newCount in
                            vm.photoGridColumnCount = newCount
                        }
                        .onChange(of: vm.selectedPhotoIndex) { _, newIdx in
                            if let idx = newIdx, idx >= 0, idx < vm.photoTotalCount {
                                proxy.scrollTo(idx, anchor: nil)
                            }
                        }
                    }
                }
            }
        }
    }

    private func limitedAccessBanner(palette p: Palette) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(p.warning)
            Text("Limited Photos Access — macOS is hiding part of your library. Grant Full Access in Privacy Settings to see all photos.")
                .font(AppFonts.ui(11.5))
                .foregroundStyle(p.textPrimary)
                .lineLimit(1)
            Spacer()
            Button("Privacy Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(p.warning.opacity(0.14))
        .overlay(alignment: .bottom) {
            Rectangle().fill(p.border).frame(height: 1)
        }
    }

    private func filterBar(palette p: Palette) -> some View {
        let smartAlbums = vm.photoAlbums.filter { $0.group == .smart }
        let userAlbums = vm.photoAlbums.filter { $0.group == .user }
        let sharedAlbums = vm.photoAlbums.filter { $0.group == .shared }

        return VStack(spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    vm.closePhotosLibrary()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .bold))
                        Text("Pictures")
                            .font(AppFonts.ui(11.5, weight: .medium))
                    }
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgCard))
                    .overlay(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).stroke(p.border, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Back to Pictures folder")
                .accessibilityLabel("Back to Pictures folder")

                Rectangle()
                    .fill(p.border.opacity(0.8))
                    .frame(width: 1, height: 16)
                    .padding(.horizontal, 2)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        filterChip(.all, palette: p)
                        filterChip(.favorites, palette: p)
                        filterChip(.videos, palette: p)
                        filterChip(.screenshots, palette: p)

                    if !vm.photoAlbums.isEmpty {
                        Menu {
                            if !smartAlbums.isEmpty {
                                Section("Smart Albums") {
                                    ForEach(smartAlbums) { album in
                                        Button {
                                            vm.setPhotoFilter(.collection(id: album.id, title: album.title, isShared: false))
                                        } label: {
                                            Label("\(album.title) (\(album.count.formatted()))", systemImage: album.sfSymbol)
                                        }
                                    }
                                }
                            }
                            if !userAlbums.isEmpty {
                                Section("My Albums") {
                                    ForEach(userAlbums) { album in
                                        Button {
                                            vm.setPhotoFilter(.collection(id: album.id, title: album.title, isShared: false))
                                        } label: {
                                            Label("\(album.title) (\(album.count.formatted()))", systemImage: album.sfSymbol)
                                        }
                                    }
                                }
                            }
                            if !sharedAlbums.isEmpty {
                                Section("Shared Albums (iCloud)") {
                                    ForEach(sharedAlbums) { album in
                                        Button {
                                            vm.setPhotoFilter(.collection(id: album.id, title: album.title, isShared: true))
                                        } label: {
                                            Label("\(album.title) (\(album.count.formatted()))", systemImage: album.sfSymbol)
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "rectangle.stack")
                                    .font(.system(size: 10.5))
                                Text(albumChipLabel)
                                    .font(AppFonts.ui(11.5, weight: isAlbumActive ? .semibold : .medium))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .foregroundStyle(isAlbumActive ? p.accent : p.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                                    .fill(isAlbumActive ? p.bgSelected : p.bgCard.opacity(0.7))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                                    .stroke(isAlbumActive ? p.accent.opacity(0.5) : p.border.opacity(0.7), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .help("Browse Smart Albums, My Albums, and iCloud Shared Albums")
                        .accessibilityLabel("Browse Smart, User, and Shared Albums")
                    }
                }
            }

            Spacer(minLength: 4)

            Button {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Photos.app"))
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 10.5))
                    Text("Photos.app")
                        .font(AppFonts.ui(11, weight: .medium))
                }
                .foregroundStyle(p.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgCard))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open in Apple Photos app")
            .accessibilityLabel("Open in Apple Photos app")
            }

            if vm.photoAuthState.isAccessible {
                HStack(spacing: 8) {
                    Text("\(vm.photoTotalCount.formatted()) items")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                        .fixedSize()

                    Spacer(minLength: 4)

                    ThumbnailSizeControlView(vm: vm, palette: p)

                    Button {
                        vm.reloadPhotosLibrary()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(p.textSecondary)
                            .frame(width: 24, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Refresh Photos Library")
                    .accessibilityLabel("Refresh Photos Library")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(p.bgToolbar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(p.border).frame(height: 1)
        }
    }

    private var isAlbumActive: Bool {
        if case .collection = vm.photoFilter { return true }
        return false
    }

    private var albumChipLabel: String {
        if case .collection(_, let title, _) = vm.photoFilter { return title }
        return "Albums"
    }

    private func filterChip(_ filter: PhotoSmartFilter, palette p: Palette) -> some View {
        let active = vm.photoFilter == filter
        return Button {
            vm.setPhotoFilter(filter)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: filter.sfSymbol)
                    .font(.system(size: 10.5))
                Text(filter.label)
                    .font(AppFonts.ui(11.5, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? p.accent : p.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                    .fill(active ? p.bgSelected : p.bgCard.opacity(0.7))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                    .stroke(active ? p.accent.opacity(0.5) : p.border.opacity(0.7), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show \(filter.label)")
        .accessibilityLabel("Show \(filter.label)")
    }

    private func permissionGate(palette p: Palette) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(p.accent)

            Text("Apple Photos Library")
                .font(AppFonts.ui(16, weight: .bold))
                .foregroundStyle(p.textPrimary)

            Text(
                vm.photoAuthState == .denied || vm.photoAuthState == .restricted
                    ? "macOS blocked access to your Photos Library. Enable MacExplorer in System Settings → Privacy & Security → Photos, then click Re-check Access."
                    : "macOS protects Photos Library.photoslibrary behind Photos privacy permission. Grant one-time Full Access to browse, preview, and export your entire Photos Library right inside MacExplorer."
            )
            .font(AppFonts.ui(12.5))
            .foregroundStyle(p.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)

            HStack(spacing: 10) {
                if vm.photoAuthState == .denied || vm.photoAuthState == .restricted {
                    Button("Open Privacy Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)

                    Button("Re-check Access") {
                        vm.reloadPhotosLibrary()
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button("Grant Photos Access") {
                        vm.requestPhotosLibraryAccess()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.bgCanvas)
    }
}

@MainActor
private struct PhotoGridCellView: View {
    @ObservedObject var vm: ExplorerViewModel
    let asset: PhotoAssetItem
    let index: Int
    let isSelected: Bool
    let palette: Palette

    @StateObject private var thumb = PhotoThumbBox()

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                    .fill(palette.bgCard)

                if let img = thumb.image {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                } else {
                    Image(systemName: asset.isVideo ? "video" : "photo")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(palette.textMuted)
                }

                // Badges overlay (Live Photo, Favorite heart, Video duration)
                VStack {
                    HStack {
                        if asset.isLivePhoto {
                            Image(systemName: "livephoto")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(3.5)
                                .background(Circle().fill(.ultraThinMaterial))
                                .background(Circle().fill(Color.black.opacity(0.45)))
                        }
                        Spacer()
                        if asset.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(Circle().fill(.ultraThinMaterial))
                                .background(Circle().fill(Color.black.opacity(0.45)))
                        }
                    }
                    Spacer()
                    if asset.isVideo {
                        HStack {
                            Spacer()
                            HStack(spacing: 3) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 8))
                                Text(asset.durationLabel.isEmpty ? "Video" : asset.durationLabel)
                                    .font(AppFonts.mono(9.5, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(.ultraThinMaterial))
                            .background(Capsule().fill(Color.black.opacity(0.45)))
                        }
                    }
                }
                .padding(5)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                    .stroke(isSelected ? palette.accent : palette.border.opacity(0.5), lineWidth: isSelected ? 2.5 : 1)
            )

            Text(asset.filename)
                .font(AppFonts.ui(10.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? palette.accent : palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .help(asset.filename)
        .accessibilityLabel(asset.filename)
        .onTapGesture {
            vm.selectPhotoAsset(asset, index: index)
        }
        .contextMenu {
            Button("Copy Image") {
                vm.copyPhotoAssetToClipboard(asset)
            }
            Button("Export Original to Folder…") {
                vm.exportPhotoAssetWithPanel(asset)
            }
            Button("Export to Desktop") {
                let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
                vm.exportPhotoAsset(asset, toFolder: desktop)
            }
            Divider()
            Button(asset.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                vm.toggleFavoritePhotoAsset(asset)
            }
            Button("Open Apple Photos") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Photos.app"))
            }
            Divider()
            Button("Delete Photo…", role: .destructive) {
                vm.deletePhotoAsset(asset)
            }
        }
        .onAppear {
            if thumb.loadedID == asset.id, thumb.image != nil { return }
            thumb.cancelPending()
            thumb.loadedID = asset.id
            if let cached = PhotoLibraryEngine.shared.cachedThumbnail(for: asset.id) {
                thumb.image = cached
                return
            }
            let targetID = asset.id
            thumb.activeRequestID = PhotoLibraryEngine.shared.requestProgressiveThumbnail(for: targetID) { img in
                DispatchQueue.main.async {
                    if thumb.loadedID == targetID {
                        thumb.image = img
                    }
                }
            }
        }
        .onDisappear {
            thumb.cancelPending()
        }
    }
}
