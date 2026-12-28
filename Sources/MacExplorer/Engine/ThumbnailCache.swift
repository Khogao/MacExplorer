import Foundation
import AppKit
import SwiftUI
import ImageIO
import AVFoundation

/// Fast, non-blocking thumbnail cache for disk images (EXIF-oriented via ImageIO),
/// native videos (via AVAssetImageGenerator), and macOS `.app` bundle icons (via NSWorkspace).
public final class DiskThumbnailCache: @unchecked Sendable {
    public static let shared = DiskThumbnailCache()

    private let cache = NSCache<NSString, NSImage>()
    private let appIconCache = NSCache<NSString, NSImage>()
    private let stateLock = NSLock()
    private var inFlightTasks: [String: Task<NSImage?, Never>] = [:]
    private let packCacheDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MacExplorer/thumbs", isDirectory: true)
    }()

    private init() {
        cache.countLimit = 600
        appIconCache.countLimit = 400
    }

    /// Cancels an in-flight thumbnail decode when a Grid card scrolls out of the viewport.
    public func cancelLoad(for url: URL) {
        let pathKey = url.path
        let task: Task<NSImage?, Never>? = stateLock.withLock {
            inFlightTasks.removeValue(forKey: pathKey)
        }
        task?.cancel()
    }

    /// Cancels all pending/in-flight thumbnail decodes when navigating to a new directory.
    public func cancelAllLoads() {
        let tasks: [Task<NSImage?, Never>] = stateLock.withLock {
            let values = Array(inFlightTasks.values)
            inFlightTasks.removeAll()
            return values
        }
        for t in tasks {
            t.cancel()
        }
    }

    public static func supportsThumbnail(extLower: String) -> Bool {
        imageExtensions.contains(extLower) || videoExtensions.contains(extLower)
    }

    public static func supportsAppIcon(extLower: String) -> Bool {
        extLower == "app" || extLower == "prefpane"
    }

    public func cachedAppIcon(for url: URL) -> NSImage? {
        appIconCache.object(forKey: url.standardizedFileURL.path as NSString)
    }

    public func loadAppIcon(for url: URL) async -> NSImage? {
        let std = url.standardizedFileURL
        let key = std.path as NSString
        if let hit = appIconCache.object(forKey: key) {
            return hit
        }
        let icon: NSImage? = await Task.detached(priority: .userInitiated) {
            let img = NSWorkspace.shared.icon(forFile: std.path)
            return img.size.width > 0 ? img : nil
        }.value
        if let icon {
            appIconCache.setObject(icon, forKey: key)
        }
        return icon
    }

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "gif",
        "bmp", "tif", "tiff", "ico", "icns", "psd",
        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2",
    ]

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "3gp",
    ]

    private static let maxRemoteImageBytes = 32 * 1024 * 1024

    public func cached(for url: URL) -> NSImage? {
        cache.object(forKey: url.path as NSString)
    }

    public func loadThumbnail(for url: URL, maxPixelSize: Int = 440) async -> NSImage? {
        let pathKey = url.path
        let key = pathKey as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        let ext = url.pathExtension.lowercased()
        guard Self.supportsThumbnail(extLower: ext) else { return nil }

        // Reuse or spawn a cancellable viewport-priority decode task
        let existingTask: Task<NSImage?, Never>? = stateLock.withLock {
            inFlightTasks[pathKey]
        }
        if let existingTask {
            return await existingTask.value
        }

        let packDir = packCacheDir
        let task = Task<NSImage?, Never>.detached(priority: .utility) {
            if Task.isCancelled { return nil }
            let isRemote = RemoteVolumeGuard.isNetworkFilesystem(at: url)

            // Check persistent Rust thumbs-*.pack store for local files before decoding source
            let metaVals = isRemote ? nil : (try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]))
            let mtimeSecs = Int64(metaVals?.contentModificationDate?.timeIntervalSince1970 ?? 0)
            let fileSize = UInt64(max(0, metaVals?.fileSize ?? 0))
            if !isRemote, fileSize > 0,
               let packedData = RustCoreBridge.thumbPackGet(cacheDir: packDir, filePath: pathKey, mtimeSecs: mtimeSecs, size: fileSize),
               let img = NSImage(data: packedData) {
                return img
            }
            if Task.isCancelled { return nil }

            let decoded: NSImage?
            if Self.imageExtensions.contains(ext) {
                if isRemote {
                    guard let remoteSize = try? await RemoteVolumeGuard.runOffPool(
                        timeoutSeconds: 4.0,
                        at: url,
                        operation: {
                            try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        }
                    ), remoteSize <= Self.maxRemoteImageBytes else {
                        return nil
                    }
                    guard let cg = try? await RemoteVolumeGuard.runOffPool(
                        timeoutSeconds: 4.0,
                        at: url,
                        operation: {
                            Self.decodeImageCGThumbnail(url: url, maxPixelSize: maxPixelSize)
                        }
                    ) else {
                        return nil
                    }
                    decoded = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                } else {
                    decoded = Self.decodeImageThumbnail(url: url, maxPixelSize: maxPixelSize)
                }
            } else if Self.videoExtensions.contains(ext) {
                if isRemote {
                    decoded = nil
                } else {
                    decoded = await Self.decodeVideoPoster(url: url, maxPixelSize: maxPixelSize)
                }
            } else {
                decoded = nil
            }

            if !Task.isCancelled, !isRemote, fileSize > 0, let decoded,
               let jpeg = Self.encodeJPEG(image: decoded) {
                _ = RustCoreBridge.thumbPackPut(
                    cacheDir: packDir,
                    filePath: pathKey,
                    mtimeSecs: mtimeSecs,
                    size: fileSize,
                    data: jpeg
                )
            }
            return decoded
        }

        stateLock.withLock {
            inFlightTasks[pathKey] = task
        }
        let generated = await task.value
        stateLock.withLock {
            if inFlightTasks[pathKey] == task {
                inFlightTasks.removeValue(forKey: pathKey)
            }
        }

        if let generated {
            cache.setObject(generated, forKey: key)
        }
        return generated
    }

    private static func encodeJPEG(image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    private static func decodeImageCGThumbnail(url: URL, maxPixelSize: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    private static func decodeImageThumbnail(url: URL, maxPixelSize: Int) -> NSImage? {
        guard let cg = decodeImageCGThumbnail(url: url, maxPixelSize: maxPixelSize) else {
            return nil
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private static func decodeVideoPoster(url: URL, maxPixelSize: Int) async -> NSImage? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        let time = CMTime(seconds: 1.0, preferredTimescale: 600)
        if let (cg, _) = try? await gen.image(at: time) {
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        if let (cg, _) = try? await gen.image(at: .zero) {
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        return nil
    }
}

@MainActor
private final class AppIconBox: ObservableObject {
    @Published var image: NSImage?
    var loadedPath: String?
}

/// Async, cached macOS app bundle icon view (CLT Swift 6 safe: uses `@StateObject`, zero `@State`).
@MainActor
public struct AppBundleIconView: View {
    public let url: URL
    public let size: CGFloat
    public let fallbackSymbol: String
    public let fallbackColor: Color

    @StateObject private var box = AppIconBox()

    public init(url: URL, size: CGFloat, fallbackSymbol: String, fallbackColor: Color) {
        self.url = url
        self.size = size
        self.fallbackSymbol = fallbackSymbol
        self.fallbackColor = fallbackColor
    }

    public var body: some View {
        let icon = box.loadedPath == url.standardizedFileURL.path
            ? box.image
            : DiskThumbnailCache.shared.cachedAppIcon(for: url)
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.72, weight: .light))
                    .foregroundStyle(fallbackColor)
                    .frame(width: size, height: size)
            }
        }
        .task(id: url) {
            let path = url.standardizedFileURL.path
            if box.loadedPath == path, box.image != nil { return }
            if let hit = DiskThumbnailCache.shared.cachedAppIcon(for: url) {
                box.loadedPath = path
                box.image = hit
                return
            }
            if let loaded = await DiskThumbnailCache.shared.loadAppIcon(for: url), !Task.isCancelled {
                box.loadedPath = path
                box.image = loaded
            }
        }
    }
}

/// Renders the real macOS bundle icon for `.app`/`.prefpane` entries, falling back to SF Symbols for other kinds.
@MainActor
public struct EntryIconView: View {
    public let entry: FileEntry
    public let iconSize: CGFloat
    public let symbolSize: CGFloat
    public let frameWidth: CGFloat
    public let palette: Palette

    public init(entry: FileEntry, iconSize: CGFloat, symbolSize: CGFloat, frameWidth: CGFloat, palette: Palette) {
        self.entry = entry
        self.iconSize = iconSize
        self.symbolSize = symbolSize
        self.frameWidth = frameWidth
        self.palette = palette
    }

    public var body: some View {
        if !entry.isDir && DiskThumbnailCache.supportsAppIcon(extLower: entry.extensionLower) {
            AppBundleIconView(
                url: entry.path,
                size: iconSize,
                fallbackSymbol: entry.kind.sfSymbol,
                fallbackColor: palette.color(for: entry.kind)
            )
            .frame(width: frameWidth)
        } else if palette.iconStyle == .windowsExplorer {
            WindowsExplorerIconView(isDir: entry.isDir, kind: entry.kind, size: iconSize)
                .frame(width: frameWidth)
        } else {
            Image(systemName: entry.kind.sfSymbol)
                .font(.system(size: symbolSize))
                .foregroundStyle(palette.color(for: entry.kind))
                .frame(width: frameWidth)
        }
    }
}
