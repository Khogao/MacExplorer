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

    private init() {
        cache.countLimit = 600
        appIconCache.countLimit = 400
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

    public func loadThumbnail(for url: URL, maxPixelSize: Int = 280) async -> NSImage? {
        let key = url.path as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        let ext = url.pathExtension.lowercased()
        guard Self.supportsThumbnail(extLower: ext) else { return nil }

        let generated: NSImage? = await Task.detached(priority: .utility) {
            let isRemote = RemoteVolumeGuard.isNetworkFilesystem(at: url)
            if Self.imageExtensions.contains(ext) {
                if isRemote {
                    guard let fileSize = try? await RemoteVolumeGuard.runOffPool(
                        timeoutSeconds: 4.0,
                        at: url,
                        operation: {
                            try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        }
                    ), fileSize <= Self.maxRemoteImageBytes else {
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
                    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                }
                return Self.decodeImageThumbnail(url: url, maxPixelSize: maxPixelSize)
            }
            if Self.videoExtensions.contains(ext) {
                if isRemote {
                    return nil
                }
                return await Self.decodeVideoPoster(url: url, maxPixelSize: maxPixelSize)
            }
            return nil
        }.value

        if let generated {
            cache.setObject(generated, forKey: key)
        }
        return generated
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
        } else {
            Image(systemName: entry.kind.sfSymbol)
                .font(.system(size: symbolSize))
                .foregroundStyle(palette.color(for: entry.kind))
                .frame(width: frameWidth)
        }
    }
}
