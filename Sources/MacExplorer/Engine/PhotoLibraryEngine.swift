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
    case collection(id: String, title: String, isShared: Bool)

    public var label: String {
        switch self {
        case .all: return "All Photos"
        case .favorites: return "Favorites"
        case .videos: return "Videos"
        case .screenshots: return "Screenshots"
        case .collection(_, let title, _): return title
        }
    }

    public var sfSymbol: String {
        switch self {
        case .all: return "photo.on.rectangle.angled"
        case .favorites: return "heart.fill"
        case .videos: return "video.fill"
        case .screenshots: return "camera.viewfinder"
        case .collection(_, _, let isShared): return isShared ? "icloud.and.arrow.down" : "rectangle.stack"
        }
    }
}

public enum PhotoAlbumGroup: String, Sendable {
    case smart = "Smart Albums"
    case user = "My Albums"
    case shared = "Shared Albums"
}

public struct PhotoAlbumSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let count: Int
    public let group: PhotoAlbumGroup
    public let sfSymbol: String
}

public struct PhotoAssetItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let filename: String
    public let isVideo: Bool
    public let isFavorite: Bool
    public let isScreenshot: Bool
    public let isLivePhoto: Bool
    public let isInCloud: Bool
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

/// Snapshot backed directly by PhotoKit's SQLite-indexed `PHFetchResult<PHAsset>`
/// so libraries with 50,000+ photos open in milliseconds with zero artificial cap.
public final class PhotoFetchSnapshot: @unchecked Sendable {
    public let result: PHFetchResult<PHAsset>
    public let count: Int

    public init(result: PHFetchResult<PHAsset>) {
        self.result = result
        self.count = result.count
    }

    public func item(at index: Int) -> PhotoAssetItem? {
        guard index >= 0, index < count else { return nil }
        let asset = result.object(at: index)
        let fallbackName = asset.mediaType == .video ? "Video.mov" : "Photo.jpg"
        let rawName = (asset.value(forKey: "filename") as? String) ?? fallbackName
        let isCloud = asset.sourceType.contains(.typeCloudShared)
        return PhotoAssetItem(
            id: asset.localIdentifier,
            filename: rawName,
            isVideo: asset.mediaType == .video,
            isFavorite: asset.isFavorite,
            isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
            isLivePhoto: asset.mediaSubtypes.contains(.photoLive),
            isInCloud: isCloud,
            duration: asset.duration,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            creationDate: asset.creationDate
        )
    }
}

/// Native macOS PhotoKit engine for browsing, previewing, and exporting the full Apple Photos Library
/// (User Library + iCloud Photos + Shared Albums + iTunes Synced + Smart Albums + Nested User Albums).
public final class PhotoLibraryEngine: @unchecked Sendable {
    public static let shared = PhotoLibraryEngine()

    private let imageManager = PHCachingImageManager()
    private let thumbCache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private var activeSnapshot: PhotoFetchSnapshot?

    private init() {
        thumbCache.countLimit = 800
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

    private func baseFetchOptions(includeHidden: Bool = false) -> PHFetchOptions {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.includeAllBurstAssets = false
        opts.includeHiddenAssets = includeHidden
        // Include ALL photo sources (Local/iCloud Library + Shared Albums + Synced)
        opts.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        return opts
    }

    /// Fetches all non-empty Smart Albums, User Albums (including nested folders), and iCloud Shared Albums.
    public func fetchAllAlbums() -> [PhotoAlbumSummary] {
        guard currentAuthState().isAccessible else { return [] }
        var seen = Set<String>()
        var smart: [PhotoAlbumSummary] = []
        var user: [PhotoAlbumSummary] = []
        var shared: [PhotoAlbumSummary] = []

        let countOpts = baseFetchOptions()

        // 1. Smart Albums (Portrait, Live Photos, Selfies, Panoramas, Slo-Mo, Time-lapse, RAW, Bursts, Animated, etc.)
        let smartCols = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil)
        smartCols.enumerateObjects { col, _, _ in
            guard !seen.contains(col.localIdentifier) else { return }
            let sub = col.assetCollectionSubtype
            // Skip duplicates already in the top quick-filter bar
            if sub == .smartAlbumUserLibrary || sub == .smartAlbumFavorites || sub == .smartAlbumVideos || sub == .smartAlbumScreenshots {
                return
            }
            let opts = self.baseFetchOptions(includeHidden: sub == .smartAlbumAllHidden)
            let cnt = PHAsset.fetchAssets(in: col, options: opts).count
            guard cnt > 0 else { return }
            seen.insert(col.localIdentifier)
            smart.append(PhotoAlbumSummary(
                id: col.localIdentifier,
                title: col.localizedTitle ?? "Smart Album",
                count: cnt,
                group: .smart,
                sfSymbol: self.symbolForSmartSubtype(sub)
            ))
        }

        // 2. iCloud Shared Albums
        let sharedCols = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil)
        sharedCols.enumerateObjects { col, _, _ in
            guard !seen.contains(col.localIdentifier) else { return }
            let cnt = PHAsset.fetchAssets(in: col, options: countOpts).count
            guard cnt > 0 else { return }
            seen.insert(col.localIdentifier)
            shared.append(PhotoAlbumSummary(
                id: col.localIdentifier,
                title: col.localizedTitle ?? "Shared Album",
                count: cnt,
                group: .shared,
                sfSymbol: "icloud.and.arrow.down"
            ))
        }

        // 3. User Albums (regular + synced + imported + nested inside folders)
        func collectUserCollections(_ list: PHFetchResult<PHCollection>) {
            list.enumerateObjects { col, _, _ in
                if let assetCol = col as? PHAssetCollection {
                    guard !seen.contains(assetCol.localIdentifier) else { return }
                    let cnt = PHAsset.fetchAssets(in: assetCol, options: countOpts).count
                    guard cnt > 0 else { return }
                    seen.insert(assetCol.localIdentifier)
                    user.append(PhotoAlbumSummary(
                        id: assetCol.localIdentifier,
                        title: assetCol.localizedTitle ?? "Untitled Album",
                        count: cnt,
                        group: .user,
                        sfSymbol: "rectangle.stack"
                    ))
                } else if let folder = col as? PHCollectionList {
                    let children = PHCollection.fetchCollections(in: folder, options: nil)
                    collectUserCollections(children)
                }
            }
        }
        collectUserCollections(PHCollectionList.fetchTopLevelUserCollections(with: nil))

        // Catch any remaining synced/imported albums not in top-level user collections
        let otherAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        otherAlbums.enumerateObjects { col, _, _ in
            guard !seen.contains(col.localIdentifier), col.assetCollectionSubtype != .albumCloudShared else { return }
            let cnt = PHAsset.fetchAssets(in: col, options: countOpts).count
            guard cnt > 0 else { return }
            seen.insert(col.localIdentifier)
            user.append(PhotoAlbumSummary(
                id: col.localIdentifier,
                title: col.localizedTitle ?? "Album",
                count: cnt,
                group: .user,
                sfSymbol: "rectangle.stack"
            ))
        }

        smart.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        user.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        shared.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        return smart + user + shared
    }

    private func symbolForSmartSubtype(_ subtype: PHAssetCollectionSubtype) -> String {
        switch subtype {
        case .smartAlbumSelfPortraits: return "person.crop.square"
        case .smartAlbumLivePhotos: return "livephoto"
        case .smartAlbumDepthEffect: return "f.cursive.circle"
        case .smartAlbumPanoramas: return "pano"
        case .smartAlbumSlomoVideos: return "slowmo"
        case .smartAlbumTimelapses: return "timelapse"
        case .smartAlbumBursts: return "square.stack.3d.down.right"
        case .smartAlbumAnimated: return "sparkles.rectangle.stack"
        case .smartAlbumRAW: return "camera.aperture"
        case .smartAlbumCinematic: return "film"
        case .smartAlbumAllHidden: return "eye.slash"
        case .smartAlbumRecentlyAdded: return "clock"
        default: return "photo.stack"
        }
    }

    /// Queries the FULL uncapped `PHFetchResult<PHAsset>` and stores it as the active snapshot.
    public func loadSnapshot(filter: PhotoSmartFilter) -> Int {
        guard currentAuthState().isAccessible else {
            lock.withLock { activeSnapshot = nil }
            return 0
        }

        let opts = baseFetchOptions()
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
        case .collection(let colID, _, _):
            let cols = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [colID], options: nil)
            if let col = cols.firstObject {
                let colOpts = baseFetchOptions(includeHidden: col.assetCollectionSubtype == .smartAlbumAllHidden)
                fetchResult = PHAsset.fetchAssets(in: col, options: colOpts)
            } else {
                fetchResult = PHFetchResult<PHAsset>()
            }
        }

        let snap = PhotoFetchSnapshot(result: fetchResult)
        lock.withLock { activeSnapshot = snap }
        return snap.count
    }

    /// O(1) lazy lookup by index — allows browsing 50,000+ photos at 120fps without copying all assets into RAM.
    public func assetItem(at index: Int) -> PhotoAssetItem? {
        let snap = lock.withLock { activeSnapshot }
        return snap?.item(at: index)
    }

    public func cachedThumbnail(for assetID: String) -> NSImage? {
        thumbCache.object(forKey: assetID as NSString)
    }

    /// Progressive thumbnail loader: delivers fast local/opportunistic preview immediately (crucial for iCloud Photos),
    /// then upgrades to sharp high-quality thumbnail when ready.
    public func requestProgressiveThumbnail(
        for assetID: String,
        targetSize: CGSize = CGSize(width: 440, height: 440),
        onUpdate: @escaping @Sendable (NSImage) -> Void
    ) -> PHImageRequestID? {
        if let cached = thumbCache.object(forKey: assetID as NSString) {
            onUpdate(cached)
            return nil
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = assets.firstObject else { return nil }

        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = true

        return imageManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: opts
        ) { [weak self] img, info in
            guard let img else { return }
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            if !isDegraded {
                self?.thumbCache.setObject(img, forKey: assetID as NSString)
            }
            onUpdate(img)
        }
    }

    public func cancelImageRequest(_ requestID: PHImageRequestID) {
        imageManager.cancelImageRequest(requestID)
    }

    public func loadFullImage(
        for assetID: String,
        maxDimension: CGFloat = 2200,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async -> NSImage? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = assets.firstObject else { return nil }

        let opts = PHImageRequestOptions()
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .exact
        opts.isNetworkAccessAllowed = true
        if let onProgress {
            opts.progressHandler = { progress, _, _, _ in
                onProgress(progress)
            }
        }

        final class ImageRequestState: @unchecked Sendable {
            let lock = NSLock()
            var resumed = false
            var requestID: PHImageRequestID = PHInvalidImageRequestID
        }
        let reqState = ImageRequestState()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                let reqID = imageManager.requestImage(
                    for: asset,
                    targetSize: CGSize(width: maxDimension, height: maxDimension),
                    contentMode: .aspectFit,
                    options: opts
                ) { img, info in
                    let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    if isDegraded && img != nil { return }
                    reqState.lock.lock()
                    let shouldResume = !reqState.resumed
                    if shouldResume { reqState.resumed = true }
                    reqState.lock.unlock()
                    if shouldResume {
                        cont.resume(returning: img)
                    }
                }
                reqState.lock.lock()
                reqState.requestID = reqID
                reqState.lock.unlock()
                if Task.isCancelled {
                    imageManager.cancelImageRequest(reqID)
                }
            }
        } onCancel: {
            reqState.lock.lock()
            let id = reqState.requestID
            reqState.lock.unlock()
            if id != PHInvalidImageRequestID {
                self.imageManager.cancelImageRequest(id)
            }
        }
    }

    public func loadVideoPlayerItem(
        for assetID: String,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async -> AVPlayerItem? {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = assets.firstObject, asset.mediaType == .video else { return nil }

        let opts = PHVideoRequestOptions()
        opts.deliveryMode = .automatic
        opts.isNetworkAccessAllowed = true
        if let onProgress {
            opts.progressHandler = { progress, _, _, _ in
                onProgress(progress)
            }
        }

        final class VideoRequestState: @unchecked Sendable {
            let lock = NSLock()
            var resumed = false
            var requestID: PHImageRequestID = PHInvalidImageRequestID
        }
        let reqState = VideoRequestState()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                let reqID = imageManager.requestPlayerItem(forVideo: asset, options: opts) { item, _ in
                    reqState.lock.lock()
                    let shouldResume = !reqState.resumed
                    if shouldResume { reqState.resumed = true }
                    reqState.lock.unlock()
                    if shouldResume {
                        cont.resume(returning: item)
                    }
                }
                reqState.lock.lock()
                reqState.requestID = reqID
                reqState.lock.unlock()
                if Task.isCancelled {
                    imageManager.cancelImageRequest(reqID)
                }
            }
        } onCancel: {
            reqState.lock.lock()
            let id = reqState.requestID
            reqState.lock.unlock()
            if id != PHInvalidImageRequestID {
                self.imageManager.cancelImageRequest(id)
            }
        }
    }

    /// Exports the original photo/video file from Apple Photos Library (including iCloud originals) to a destination folder.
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

    /// Moves a photo/video to Apple Photos "Recently Deleted" (recoverable for 30 days, macOS prompts confirmation).
    public func deleteAsset(assetID: String) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = assets.firstObject else {
            throw "Photo asset no longer exists."
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
        }
    }

    /// Toggles the Favorite heart flag on an Apple Photos asset.
    public func setFavorite(assetID: String, isFavorite: Bool) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = assets.firstObject else {
            throw "Photo asset no longer exists."
        }
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetChangeRequest(for: asset)
            req.isFavorite = isFavorite
        }
    }
}
