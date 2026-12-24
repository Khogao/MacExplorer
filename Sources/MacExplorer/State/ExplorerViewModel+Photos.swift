import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Apple Photos Library (PhotoKit)

    public func openPhotosLibrary() {
        guard activeTabIndex < tabs.count else { return }
        tabs[activeTabIndex].isPhotosLibrary = true
        tabs[activeTabIndex].activeTag = nil
        editingAddress = false
        renameState = nil
        folderTreeFocused = false
        resignTextInputFocus()
        clearPreview()
        clearSelectedPhoto()
        photoAuthState = PhotoLibraryEngine.shared.currentAuthState()
        if photoAuthState.isAccessible {
            reloadPhotosLibrary()
        } else if photoAuthState == .notDetermined {
            requestPhotosLibraryAccess()
        }
    }

    public func closePhotosLibrary() {
        guard activeTabIndex < tabs.count else { return }
        tabs[activeTabIndex].isPhotosLibrary = false
        clearSelectedPhoto()
        syncPreviewWithFocus()
    }

    public func requestPhotosLibraryAccess() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let state = await PhotoLibraryEngine.shared.requestAccess()
            self.photoAuthState = state
            if state.isAccessible {
                self.reloadPhotosLibrary()
            }
        }
    }

    public func setPhotoFilter(_ filter: PhotoSmartFilter) {
        photoFilter = filter
        clearSelectedPhoto()
        reloadPhotosLibrary()
    }

    public func reloadPhotosLibrary() {
        let state = PhotoLibraryEngine.shared.currentAuthState()
        photoAuthState = state
        guard state.isAccessible else { return }
        photoLoading = true
        let filter = photoFilter
        Task.detached(priority: .userInitiated) {
            let count = PhotoLibraryEngine.shared.loadSnapshot(filter: filter)
            let albums = PhotoLibraryEngine.shared.fetchAllAlbums()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.photoTotalCount = count
                self.photoSnapshotVersion &+= 1
                self.photoAlbums = albums
                self.photoLoading = false
            }
        }
    }

    public func selectPhotoAsset(_ asset: PhotoAssetItem, index: Int? = nil) {
        folderTreeFocused = false
        resignTextInputFocus()
        selectedPhotoAsset = asset
        if let index {
            selectedPhotoIndex = index
        }
        selectedPhotoFullImage = PhotoLibraryEngine.shared.cachedThumbnail(for: asset.id)
        selectedPhotoPlayerItem = nil
        selectedPhotoLoading = true
        selectedPhotoCloudProgress = nil
        previewAutoFit = true
        previewImageZoom = 1.0
        previewRotationQuarterTurns = 0
        showPreviewPane = true

        photoPreviewTask?.cancel()
        let assetID = asset.id
        let reportProgress: @Sendable (Double) -> Void = { [weak self] progress in
            Task { @MainActor in
                guard let self, self.selectedPhotoAsset?.id == assetID else { return }
                self.selectedPhotoCloudProgress = progress
            }
        }
        photoPreviewTask = Task.detached(priority: .userInitiated) { [weak self] in
            if asset.isVideo {
                let item = await PhotoLibraryEngine.shared.loadVideoPlayerItem(for: assetID, onProgress: reportProgress)
                let poster = await PhotoLibraryEngine.shared.loadFullImage(for: assetID, maxDimension: 1200)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.selectedPhotoAsset?.id == assetID else { return }
                    self.selectedPhotoPlayerItem = item
                    if let poster { self.selectedPhotoFullImage = poster }
                    self.selectedPhotoLoading = false
                    self.selectedPhotoCloudProgress = nil
                }
            } else {
                let full = await PhotoLibraryEngine.shared.loadFullImage(for: assetID, maxDimension: 2200, onProgress: reportProgress)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.selectedPhotoAsset?.id == assetID else { return }
                    if let full { self.selectedPhotoFullImage = full }
                    self.selectedPhotoLoading = false
                    self.selectedPhotoCloudProgress = nil
                }
            }
        }
    }

    public func movePhotoSelection(delta: Int) {
        guard photoTotalCount > 0 else { return }
        let nextIndex: Int
        if let cur = selectedPhotoIndex {
            nextIndex = max(0, min(photoTotalCount - 1, cur + delta))
        } else {
            nextIndex = delta >= 0 ? 0 : photoTotalCount - 1
        }
        guard nextIndex != selectedPhotoIndex else { return }
        if let asset = PhotoLibraryEngine.shared.assetItem(at: nextIndex) {
            selectPhotoAsset(asset, index: nextIndex)
        }
    }

    public func clearSelectedPhoto() {
        photoPreviewTask?.cancel()
        photoPreviewTask = nil
        selectedPhotoAsset = nil
        selectedPhotoIndex = nil
        selectedPhotoFullImage = nil
        selectedPhotoPlayerItem = nil
        selectedPhotoLoading = false
        selectedPhotoCloudProgress = nil
    }

    public func exportPhotoAssetWithPanel(_ asset: PhotoAssetItem) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Export Here"
        panel.message = "Choose destination folder for \(asset.filename)"
        if panel.runModal() == .OK, let folder = panel.url {
            exportPhotoAsset(asset, toFolder: folder)
        }
    }

    public func exportPhotoAsset(_ asset: PhotoAssetItem, toFolder folderURL: URL) {
        Task.detached(priority: .userInitiated) {
            do {
                let dest = try await PhotoLibraryEngine.shared.exportOriginal(assetID: asset.id, toFolder: folderURL)
                await MainActor.run { [weak self] in
                    self?.showToast("Exported \(dest.lastPathComponent) to \(folderURL.lastPathComponent)")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Export failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func copyPhotoAssetToClipboard(_ asset: PhotoAssetItem) {
        let assetID = asset.id
        let name = asset.filename
        Task.detached(priority: .userInitiated) {
            if let img = await PhotoLibraryEngine.shared.loadFullImage(for: assetID, maxDimension: 3000) {
                await MainActor.run { [weak self] in
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.writeObjects([img])
                    self?.showToast("Copied \(name) to clipboard")
                }
            } else {
                await MainActor.run { [weak self] in
                    self?.showToast("Could not load \(name) to copy", isError: true)
                }
            }
        }
    }

    public func deletePhotoAsset(_ asset: PhotoAssetItem) {
        let assetID = asset.id
        let name = asset.filename
        Task.detached(priority: .userInitiated) {
            do {
                try await PhotoLibraryEngine.shared.deleteAsset(assetID: assetID)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.selectedPhotoAsset?.id == assetID {
                        self.clearSelectedPhoto()
                    }
                    self.showToast("Moved \(name) to Recently Deleted")
                    self.reloadPhotosLibrary()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Delete cancelled or failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func toggleFavoritePhotoAsset(_ asset: PhotoAssetItem) {
        let assetID = asset.id
        let nextFav = !asset.isFavorite
        Task.detached(priority: .userInitiated) {
            do {
                try await PhotoLibraryEngine.shared.setFavorite(assetID: assetID, isFavorite: nextFav)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.showToast(nextFav ? "Added to Favorites" : "Removed from Favorites")
                    self.reloadPhotosLibrary()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Could not update Favorite: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func rotatePreviewLeft() {
        previewRotationQuarterTurns = (previewRotationQuarterTurns + 3) % 4
    }

    public func rotatePreviewRight() {
        previewRotationQuarterTurns = (previewRotationQuarterTurns + 1) % 4
    }

    public func copyImageFileToClipboard(_ url: URL) {
        let name = url.lastPathComponent
        Task.detached(priority: .userInitiated) { [weak self] in
            if let img = NSImage(contentsOf: url) {
                await MainActor.run { [weak self] in
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.writeObjects([img])
                    self?.showToast("Copied image \(name) to clipboard")
                }
            } else {
                await MainActor.run { [weak self] in
                    self?.showToast("Could not decode image \(name)", isError: true)
                }
            }
        }
    }
}
