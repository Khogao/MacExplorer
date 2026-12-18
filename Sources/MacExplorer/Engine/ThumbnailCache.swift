import Foundation
import AppKit
import ImageIO
import AVFoundation

/// Fast, non-blocking thumbnail cache for disk images (EXIF-oriented via ImageIO)
/// and native videos (via AVAssetImageGenerator) used by Grid View in regular folders.
public final class DiskThumbnailCache: @unchecked Sendable {
    public static let shared = DiskThumbnailCache()

    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 600
    }

    public static func supportsThumbnail(extLower: String) -> Bool {
        imageExtensions.contains(extLower) || videoExtensions.contains(extLower)
    }

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "gif",
        "bmp", "tif", "tiff", "ico", "icns", "psd",
        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2",
    ]

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "3gp",
    ]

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
            if Self.imageExtensions.contains(ext) {
                return Self.decodeImageThumbnail(url: url, maxPixelSize: maxPixelSize)
            }
            if Self.videoExtensions.contains(ext) {
                return await Self.decodeVideoPoster(url: url, maxPixelSize: maxPixelSize)
            }
            return nil
        }.value

        if let generated {
            cache.setObject(generated, forKey: key)
        }
        return generated
    }

    private static func decodeImageThumbnail(url: URL, maxPixelSize: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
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
