import Foundation
import AppKit
import AVFoundation
import Photos

public enum PhotoLibraryAuthState: Equatable, Sendable {
    case notDetermined
    case authorized
    case limited
    case denied
    case restricted

    public var isAccessible: Bool {
        self == .authorized || self == .limited
    }
}

public enum PhotoSmartFilter: Equatable, Hashable, Sendable {
    case all
    case favorites
    case videos
    case screenshots
    case album(id: String, title: String)

    public var label: String {
        switch self {
        case .all: return "All Photos"
        case .favorites: return "Favorites"
        case .videos: return "Videos"
        case .screenshots: return "Screenshots"
        case .album(_, let title): return title
        }
    }

    public var sfSymbol: String {
        switch self {
        case .all: return "photo.on.rectangle.angled"
        case .favorites: return "heart.fill"
        case .videos: return "video.fill"
        case .screenshots: return "camera.viewfinder"
        case .album: return "rectangle.stack"
        }
    }
}

public struct PhotoAlbumSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let count: Int
}

public struct PhotoAssetItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let filename: String
    public let isVideo: Bool
    public let isFavorite: Bool
    public let isScreenshot: Bool
    public let duration: TimeInterval
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let creationDate: Date?

    public var resolutionLabel: String {
        guard pixelWidth > 0, pixelHeight > 0 else { return "" }
        return "\(pixelWidth) × \(pixelHeight)"
    }

    public var durationLabel: String {
        guard isVideo, duration > 0 else { return "" }
        let total = Int(duration.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

/// Native macOS PhotoKit engine for browsing, previewing, and exporting Apple Photos Library assets.
public final class PhotoLibraryEngine: @unchecked Sendable {
    public static let shared = PhotoLibraryEngine()

    private let imageManager = PHCachingImageManager()
    private let thumbCache = NSCache<NSString, NSImage>()

    private init() {
        thumbCache.countLimit = 400
    }

    public func currentAuthState() -> PhotoLibraryAuthState {
        mapStatus(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    public func requestAccess() async -> PhotoLibraryAuthState {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return mapStatus(status)
    }

    private func mapStatus(_ status: PHAuthorizationStatus) -> PhotoLibraryAuthState {
        switch status {
        case .authorized: return .authorized
        case .limited: return .limited
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    public func fetchAlbums() -> [PhotoAlbumSummary] {
        guard currentAuthState().isAccessible else { return [] }
        var result: [PhotoAlbumSummary] = []
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        collections.enumerateObjects { col, _, _ in
            let title = col.localizedTitle ?? "Untitled Album"
            let count = PHAsset.fetchAssets(in: col, options: nil).count
            if count > 0 {
                result.append(PhotoAlbumSummary(id: col.localIdentifier, title: title, count: count))
            }
        }
        return result.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    public func fetchAssets(filter: PhotoSmartFilter, limit: Int = 2000) -> [PhotoAssetItem] {
        guard currentAuthState().isAccessible else { return [] }
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = limit

        let fetchResult: PHFetchResult<PHAsset>
        switch filter {
        case .all:
            fetchResult = PHAsset.fetchAssets(with: opts)
        case .favorites:
            opts.predicate = NSPredicate(format: "favorite == YES")
            fetchResult = PHAsset.fetchAssets(with: opts)
        case .videos:
            opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
            fetchResult = PHAsset.fetchAssets(with: opts)
        case .screenshots:
            opts.predicate = NSPredicate(format: "(mediaSubtype & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue)
            fetchResult = PHAsset.fetchAssets(with: opts)
        case .album(let albumID, _):
            let cols = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil)
            if let col = cols.firstObject {
                fetchResult = PHAsset.fetchAssets(in: col, options: opts)
            } else {
                return []
            }
        }

        var items: [PhotoAssetItem] = []
        items.reserveCapacity(min(fetchResult.count, limit))
        fetchResult.enumerateObjects { asset, _, _ in
            let fallbackName = asset.mediaType == .video ? "Video.mov" : "Photo.jpg"
            let rawName = (asset.value(forKey: "filename") as? String) ?? fallbackName
            items.append(PhotoAssetItem(
                id: asset.localIdentifier,
                filename: rawName,
                isVideo: asset.mediaType == .video,
                isFavorite: asset.isFavorite,
                isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                duration: asset.duration,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                creationDate: asset.creationDate
            ))
        }
        return items
    }

    public func cachedThumbnail(for assetID: String) -> NSImage? {
        thumbCache.object(forKey: assetID as NSString)
    }

    public func loadThumbnail(for assetID: String, targetSize: CGSize = CGSize(width: 280, height: 280)) async -> NSImage? {
        if let cached = thumbCache.object(forKey: assetID as NSString) {
            return cached
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = assets.firstObject else { return nil }

        let opts = PHImageRequestOptions()
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = true

        return await withCheckedContinuation { cont in
            var resumed = false
            imageManager.requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFill,
                options: opts
            ) { [weak self] img, info in
                guard !resumed else { return }
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if isDegraded && img != nil { return }
                resumed = true
                if let img {
                    self?.thumbCache.setObject(img, forKey: assetID as NSString)
                }
                cont.resume(returning: img)
            }
        }
    }

    public func loadFullImage(for assetID: String, maxDimension: CGFloat = 2048) async -> NSImage? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = assets.firstObject else { return nil }

        let opts = PHImageRequestOptions()
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .exact
        opts.isNetworkAccessAllowed = true

        return await withCheckedContinuation { cont in
            var resumed = false
            imageManager.requestImage(
                for: asset,
                targetSize: CGSize(width: maxDimension, height: maxDimension),
                contentMode: .aspectFit,
                options: opts
            ) { img, info in
                guard !resumed else { return }
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if isDegraded && img != nil { return }
                resumed = true
                cont.resume(returning: img)
            }
        }
    }

    public func loadVideoPlayerItem(for assetID: String) async -> AVPlayerItem? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = assets.firstObject, asset.mediaType == .video else { return nil }

        let opts = PHVideoRequestOptions()
        opts.deliveryMode = .automatic
        opts.isNetworkAccessAllowed = true

        return await withCheckedContinuation { cont in
            imageManager.requestPlayerItem(forVideo: asset, options: opts) { item, _ in
                cont.resume(returning: item)
            }
        }
    }

    /// Exports the original photo/video file from Apple Photos Library to a destination folder.
    public func exportOriginal(assetID: String, toFolder folderURL: URL) async throws -> URL {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = assets.firstObject else {
            throw "Photo asset no longer exists."
        }
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: PHAssetResource? =
            resources.first(where: { $0.type == .fullSizePhoto || $0.type == .fullSizeVideo })
            ?? resources.first(where: { $0.type == .photo || $0.type == .video })
            ?? resources.first
        guard let resource = preferred else {
            throw "No exportable media resource found for this item."
        }

        let fm = FileManager.default
        let baseName = resource.originalFilename.isEmpty ? "ExportedPhoto.jpg" : resource.originalFilename
        var destURL = folderURL.appendingPathComponent(baseName)
        let stem = destURL.deletingPathExtension().lastPathComponent
        let ext = destURL.pathExtension
        var suffix = 2
        while fm.fileExists(atPath: destURL.path) {
            let candidate = ext.isEmpty ? "\(stem) (\(suffix))" : "\(stem) (\(suffix)).\(ext)"
            destURL = folderURL.appendingPathComponent(candidate)
            suffix += 1
        }

        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: destURL, options: opts) { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: ())
                }
            }
        }
        return destURL
    }
}
