import Foundation
import AppKit
import ImageIO
import Quartz
import AVFoundation

public struct MediaMetadata: Sendable {
    public let title: String?
    public let artist: String?
    public let album: String?
    public let durationSeconds: Double?
    public let resolution: String?
    public let artwork: CGImage?
}

public struct DirectorySampleItem: Hashable, Sendable {
    public let name: String
    public let isDir: Bool
}

public enum JSONLeafKind: Sendable {
    case string
    case number
    case bool
    case null
    case container
}

public struct JSONTreeNode: Identifiable, Sendable {
    public let id: String
    public let key: String
    public let valueSummary: String
    public let leafKind: JSONLeafKind
    public let children: [JSONTreeNode]?
}

/// One paragraph or chapter heading of an e-book preview, pre-split for a lazy list.
public struct EbookBlock: Identifiable, Sendable {
    public let id: Int
    public let isHeading: Bool
    public let text: String
}

public struct EbookPreviewInfo: Sendable {
    public let format: String
    public let title: String
    public let authors: [String]
    public let language: String
    public let publisher: String
    public let description: String
    public let cover: CGImage?
    public let blocks: [EbookBlock]
    public let chapterCount: Int
    public let truncated: Bool
    public let drm: Bool
    public let message: String?
}

public enum PreviewPayload: Sendable {
    case none
    case loading(URL)
    case web(url: URL, rawLines: [String], truncated: Bool, fileSize: UInt64, label: String)
    case pdf(url: URL, fileSize: UInt64)
    case media(url: URL, isVideo: Bool, fileSize: UInt64, metadata: MediaMetadata)
    case webMedia(url: URL, isVideo: Bool, fileSize: UInt64, formatLabel: String)
    case dashManifest(url: URL, tracks: [DASHStreamTrack], rawLines: [String], truncated: Bool, fileSize: UInt64)
    case universalMediaFallback(url: URL, isVideo: Bool, formatLabel: String, hasFFmpeg: Bool, fileSize: UInt64)
    case animatedImage(url: URL, pixelWidth: Int, pixelHeight: Int, fileSize: UInt64)
    case quickLookDoc(url: URL, kindLabel: String, fileSize: UInt64)
    case csv(url: URL, headers: [String], rows: [[String]], rawLines: [String], truncated: Bool, fileSize: UInt64)
    case jsonTree(url: URL, nodes: [JSONTreeNode], rawLines: [String], truncated: Bool, fileSize: UInt64)
    case image(url: URL, cgImage: CGImage, pixelWidth: Int, pixelHeight: Int, fileSize: UInt64, exifSummary: String?)
    case code(url: URL, language: String, lines: [String], truncated: Bool, fileSize: UInt64)
    case markdown(url: URL, raw: String, truncated: Bool, fileSize: UInt64)
    case archive(url: URL, formatLabel: String, entries: [String], totalEntries: Int, fileSize: UInt64)
    case ebook(url: URL, book: EbookPreviewInfo, fileSize: UInt64)
    case directory(url: URL, folderCount: Int, fileCount: Int, sampleChildren: [DirectorySampleItem])
    case packageInfo(url: URL, typeLabel: String, isPhotosLibrary: Bool)
    case cloudPlaceholder(url: URL, displayName: String, fileSize: UInt64)
    case hex(url: URL, hexLines: [String], fileSize: UInt64, kindLabel: String)
    case error(url: URL, message: String)

    public var supportsSourceToggle: Bool {
        switch self {
        case .web, .markdown, .csv, .jsonTree, .dashManifest:
            return true
        default:
            return false
        }
    }
}

public actor PreviewEngine {
    private static let maxTextBytes = 512 * 1024
    private static let maxHexBytes = 4096
    private static let maxImagePixels = 1600
    private static let maxZipEntries = 2000
    private static let remoteMetadataTimeoutSeconds: TimeInterval = 4.0
    private static let remoteContentTimeoutSeconds: TimeInterval = 5.0
    private static let maxRemoteTranscodeBytes: UInt64 = 256 * 1024 * 1024
    private static let networkTimeoutMessage = "Network preview timed out or share disconnected."
    static let ebookExtensions: Set<String> = ["epub", "fb2", "mobi", "azw", "azw3", "prc"]

    private struct ResourceMeta: Sendable {
        let isDirectory: Bool
        let isPackage: Bool
        let fileSize: UInt64
    }

    public init() {}

    public func loadPreview(for url: URL) async -> PreviewPayload {
        let isRemote = RemoteVolumeGuard.isNetworkFilesystem(at: url)
        do {
            return try await performLoadPreview(for: url, isRemote: isRemote)
        } catch RemoteVolumeError.timedOut, RemoteVolumeError.volumeDisconnected {
            return .error(url: url, message: Self.networkTimeoutMessage)
        } catch let err as RemoteVolumeError {
            return .error(url: url, message: err.localizedDescription)
        } catch {
            return .error(url: url, message: error.localizedDescription)
        }
    }

    private func performLoadPreview(for url: URL, isRemote: Bool) async throws -> PreviewPayload {
        let meta: ResourceMeta
        if isRemote {
            meta = try await RemoteVolumeGuard.runOffPool(
                timeoutSeconds: Self.remoteMetadataTimeoutSeconds,
                at: url
            ) {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
                return ResourceMeta(
                    isDirectory: values.isDirectory ?? false,
                    isPackage: values.isPackage ?? false,
                    fileSize: UInt64(max(0, values.fileSize ?? 0))
                )
            }
        } else {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
            meta = ResourceMeta(
                isDirectory: values?.isDirectory ?? false,
                isPackage: values?.isPackage ?? false,
                fileSize: UInt64(max(0, values?.fileSize ?? 0))
            )
        }

        let isPackage = meta.isPackage
        let isDir = meta.isDirectory && !isPackage
        let fileSize = meta.fileSize
        let ext = url.pathExtension.lowercased()

        // E-books first: Apple Books keeps an EPUB as an unpacked `.epub` folder (often a package).
        if Self.ebookExtensions.contains(ext) {
            let book = try await runAsyncWithTimeout(
                seconds: Self.remoteContentTimeoutSeconds,
                isNetwork: isRemote
            ) {
                await self.loadEbookPreview(url: url, isFolder: meta.isDirectory)
            }
            if let book {
                return .ebook(url: url, book: book, fileSize: fileSize)
            }
        }

        if isDir {
            if isRemote {
                return try await RemoteVolumeGuard.runOffPool(
                    timeoutSeconds: Self.remoteMetadataTimeoutSeconds,
                    at: url
                ) {
                    try Self.loadDirectoryPreview(url: url, throwing: true)
                }
            }
            return try Self.loadDirectoryPreview(url: url, throwing: false)
        }

        if !isRemote, let cloudMeta = FileSystemWorker.parseICloudPlaceholder(rawName: url.lastPathComponent, url: url) {
            return .cloudPlaceholder(url: url, displayName: cloudMeta.displayName, fileSize: cloudMeta.fileSize)
        }

        if isPackage {
            let isPhotos = (ext == "photoslibrary" || ext == "migratedphotolibrary")
            let typeLabel: String
            switch ext {
            case "photoslibrary", "migratedphotolibrary": typeLabel = "Apple Photos Library"
            case "app": typeLabel = "macOS Application"
            case "framework": typeLabel = "macOS Framework"
            case "bundle", "plugin": typeLabel = "macOS Bundle"
            default: typeLabel = ext.isEmpty ? "macOS Package" : "\(ext.uppercased()) Package"
            }
            return .packageInfo(url: url, typeLabel: typeLabel, isPhotosLibrary: isPhotos)
        }

        let kind = classifyFile(isDir: false, extLower: ext)

        // 1. Live Rendered Web / SVG (WKWebView) with source toggle
        if ext == "html" || ext == "htm" || ext == "svg" {
            let (rawText, truncated) = (try await Self.readBoundedUTF8Guarded(url: url, maxBytes: Self.maxTextBytes, isRemote: isRemote)) ?? ("", false)
            let lines = rawText.components(separatedBy: .newlines)
            return .web(url: url, rawLines: lines, truncated: truncated, fileSize: fileSize, label: ext == "svg" ? "SVG Vector" : "Live HTML")
        }

        // 2. Full Multi-Page Interactive PDF (PDFKit)
        if ext == "pdf" {
            return .pdf(url: url, fileSize: fileSize)
        }

        // 3. Universal Video & Audio Preview:
        //    Tier 1: Native AVFoundation (MP4/MOV/M4V/3GP/M3U8 & MP3/M4A/WAV/FLAC/AAC/AIFF/ALAC/CAF)
        //    Tier 2: Native WebKit HTML5 Media (WebM/OGV & OGG/OPUS)
        //    Tier 3: MPEG-DASH Manifest (.mpd) structured track viewer + Source toggle
        //    Tier 4: Universal Media (MKV/MPG/MPEG/VOB/MTS/M2TS/AVI/WMV/FLV/VID/WMA/APE/WV/DSF/etc.)
        //            -> AVFoundation check or ffmpeg hardware-transcoded cached preview -> fallback QLPreviewView
        if UniversalMediaEngine.nativeAVVideoExts.contains(ext) {
            let metaInfo = try await runAsyncWithTimeout(
                seconds: Self.remoteContentTimeoutSeconds,
                isNetwork: isRemote
            ) {
                await self.loadMediaMetadata(url: url, isVideo: true)
            }
            return .media(url: url, isVideo: true, fileSize: fileSize, metadata: metaInfo)
        }
        if UniversalMediaEngine.nativeAVAudioExts.contains(ext) {
            let metaInfo = try await runAsyncWithTimeout(
                seconds: Self.remoteContentTimeoutSeconds,
                isNetwork: isRemote
            ) {
                await self.loadMediaMetadata(url: url, isVideo: false)
            }
            return .media(url: url, isVideo: false, fileSize: fileSize, metadata: metaInfo)
        }
        if UniversalMediaEngine.webKitVideoExts.contains(ext) {
            return .webMedia(url: url, isVideo: true, fileSize: fileSize, formatLabel: "\(ext.uppercased()) Video")
        }
        if UniversalMediaEngine.webKitAudioExts.contains(ext) {
            return .webMedia(url: url, isVideo: false, fileSize: fileSize, formatLabel: "\(ext.uppercased()) Audio")
        }
        if ext == "mpd" {
            if let (text, truncated) = try await Self.readBoundedUTF8Guarded(url: url, maxBytes: Self.maxTextBytes, isRemote: isRemote) {
                let tracks = UniversalMediaEngine.parseDASHManifest(xml: text)
                let lines = text.components(separatedBy: .newlines)
                return .dashManifest(url: url, tracks: tracks, rawLines: lines, truncated: truncated, fileSize: fileSize)
            }
        }
        if UniversalMediaEngine.universalVideoExts.contains(ext) || UniversalMediaEngine.universalAudioExts.contains(ext) {
            let isVid = UniversalMediaEngine.universalVideoExts.contains(ext)
            if isRemote && fileSize > Self.maxRemoteTranscodeBytes {
                let label = "\(ext.isEmpty ? "Media" : ext.uppercased()) \(isVid ? "Video" : "Audio")"
                return .universalMediaFallback(
                    url: url,
                    isVideo: isVid,
                    formatLabel: label,
                    hasFFmpeg: UniversalMediaEngine.findExecutable("ffmpeg") != nil,
                    fileSize: fileSize
                )
            }
            let universal = UniversalMediaEngine()
            let info = try await runAsyncWithTimeout(
                seconds: Self.remoteContentTimeoutSeconds,
                isNetwork: isRemote
            ) {
                await universal.prepareUniversalMedia(url: url, isVideo: isVid)
            }
            if let playable = info.playableURL {
                let mediaMeta = MediaMetadata(
                    title: url.deletingPathExtension().lastPathComponent,
                    artist: info.codecLabel,
                    album: info.formatLabel,
                    durationSeconds: info.durationSeconds,
                    resolution: info.resolution,
                    artwork: nil
                )
                return .media(url: playable, isVideo: isVid, fileSize: fileSize, metadata: mediaMeta)
            }
            return .universalMediaFallback(
                url: url,
                isVideo: isVid,
                formatLabel: info.formatLabel,
                hasFFmpeg: info.hasFFmpeg,
                fileSize: fileSize
            )
        }

        // 4. Office / iWork / RTF / 3D / Fonts / PSD via embedded native QLPreviewView
        let qlDocExts: Set<String> = [
            "doc", "docx", "docm", "dotx",
            "xls", "xlsx", "xlsm", "xlsb",
            "ppt", "pptx", "pptm",
            "pages", "numbers", "key",
            "rtf", "rtfd", "odt", "ods", "odp",
            "usdz", "obj", "dae", "stl",
            "ttf", "otf", "woff", "woff2", "psd"
        ]
        if qlDocExts.contains(ext) {
            return .quickLookDoc(url: url, kindLabel: ext.uppercased() + " Preview", fileSize: fileSize)
        }

        // 5. CSV / TSV Table Preview with source toggle
        if ext == "csv" || ext == "tsv" {
            if let (text, truncated) = try await Self.readBoundedUTF8Guarded(url: url, maxBytes: Self.maxTextBytes, isRemote: isRemote) {
                let delimiter: Character = (ext == "tsv") ? "\t" : ","
                let lines = text.components(separatedBy: .newlines)
                let parsed = parseDelimitedRows(lines: lines, delimiter: delimiter, maxRows: 200)
                let headers = parsed.first ?? []
                let bodyRows = parsed.count > 1 ? Array(parsed.dropFirst()) : []
                return .csv(url: url, headers: headers, rows: bodyRows, rawLines: lines, truncated: truncated, fileSize: fileSize)
            }
        }

        // 5b. Collapsible JSON Tree Preview with source toggle
        if ext == "json" {
            if let (text, truncated) = try await Self.readBoundedUTF8Guarded(url: url, maxBytes: Self.maxTextBytes, isRemote: isRemote),
               let data = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                var budget = 1500
                let nodes = buildJSONNodes(key: url.lastPathComponent, value: obj, path: "root", depth: 0, budget: &budget)
                let lines = text.components(separatedBy: .newlines)
                return .jsonTree(url: url, nodes: nodes, rawLines: lines, truncated: truncated, fileSize: fileSize)
            }
        }

        // 6. Image via ImageIO (animated GIF support + EXIF camera metadata + bounded 1600px thumbnail)
        if kind == .image {
            if isRemote {
                if let payload = try await RemoteVolumeGuard.runOffPool(
                    timeoutSeconds: Self.remoteContentTimeoutSeconds,
                    at: url,
                    operation: {
                        Self.loadImagePayload(url: url, ext: ext, fileSize: fileSize)
                    }
                ) {
                    return payload
                }
            } else if let payload = Self.loadImagePayload(url: url, ext: ext, fileSize: fileSize) {
                return payload
            }
        }

        // 7. Archive & Disk Image inspection (.zip, .tar, .tgz, .tar.gz, .tar.bz2, .tar.xz, .iso) without extracting
        if ArchiveEngine.isSupportedArchive(url: url) {
            let listing: ArchiveListing?
            if isRemote {
                listing = try await RemoteVolumeGuard.runOffPool(
                    timeoutSeconds: Self.remoteContentTimeoutSeconds,
                    at: url
                ) {
                    Self.listArchiveContentsOffPool(of: url)
                }
            } else {
                let archiveEngine = ArchiveEngine()
                listing = await archiveEngine.listContents(of: url)
            }
            if let listing {
                return .archive(
                    url: url,
                    formatLabel: listing.formatLabel,
                    entries: listing.entries,
                    totalEntries: listing.totalEntries,
                    fileSize: fileSize
                )
            }
        }

        // 8. Markdown
        if kind == .markdown {
            if let (text, truncated) = try await Self.readBoundedUTF8Guarded(url: url, maxBytes: Self.maxTextBytes, isRemote: isRemote) {
                return .markdown(url: url, raw: text, truncated: truncated, fileSize: fileSize)
            }
        }

        // 9. Code / Text (or small unknown files that are valid UTF-8)
        if kind == .code || (kind == .other && fileSize <= UInt64(Self.maxTextBytes)) {
            if let (text, truncated) = try await Self.readBoundedUTF8Guarded(url: url, maxBytes: Self.maxTextBytes, isRemote: isRemote) {
                let lines = text.components(separatedBy: .newlines)
                let lang = languageLabel(for: ext, filename: url.lastPathComponent)
                return .code(url: url, language: lang, lines: lines, truncated: truncated, fileSize: fileSize)
            }
        }

        // 10. Fallback: 4 KB Hex + ASCII dump
        if isRemote {
            return try await RemoteVolumeGuard.runOffPool(
                timeoutSeconds: Self.remoteContentTimeoutSeconds,
                at: url
            ) {
                guard FileManager.default.isReadableFile(atPath: url.path) else {
                    return .error(url: url, message: "Cannot read file (permission denied)")
                }
                return try Self.loadHexDump(url: url, fileSize: fileSize, kindLabel: kind.label, throwing: true)
            }
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            return .error(url: url, message: "Cannot read file (permission denied)")
        }
        return (try? Self.loadHexDump(url: url, fileSize: fileSize, kindLabel: kind.label, throwing: false))
            ?? .error(url: url, message: "Unable to read file bytes")
    }

    private final class AsyncTimeoutState<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?
        private var workTask: Task<Void, Never>?
        private var timerTask: Task<Void, Never>?
        private var resumed = false
        private var preCancelled = false

        func attach(continuation: CheckedContinuation<T, Error>) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if preCancelled {
                return false
            }
            self.continuation = continuation
            return true
        }

        func attachTasks(work: Task<Void, Never>, timer: Task<Void, Never>) {
            lock.lock()
            if resumed || preCancelled {
                lock.unlock()
                work.cancel()
                timer.cancel()
                return
            }
            self.workTask = work
            self.timerTask = timer
            lock.unlock()
        }

        func cancelFromCaller() {
            lock.lock()
            preCancelled = true
            guard !resumed else {
                let w = workTask
                let t = timerTask
                workTask = nil
                timerTask = nil
                lock.unlock()
                w?.cancel()
                t?.cancel()
                return
            }
            resumed = true
            let cont = continuation
            continuation = nil
            let w = workTask
            let t = timerTask
            workTask = nil
            timerTask = nil
            lock.unlock()

            w?.cancel()
            t?.cancel()
            cont?.resume(throwing: CancellationError())
        }

        func resumeOnce(with result: Result<T, Error>) {
            lock.lock()
            guard !resumed else {
                lock.unlock()
                return
            }
            resumed = true
            let cont = continuation
            continuation = nil
            let w = workTask
            let t = timerTask
            workTask = nil
            timerTask = nil
            lock.unlock()

            w?.cancel()
            t?.cancel()
            cont?.resume(with: result)
        }
    }

    private func runAsyncWithTimeout<T: Sendable>(
        seconds: TimeInterval,
        isNetwork: Bool,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        guard isNetwork else {
            return try await operation()
        }
        if Task.isCancelled {
            throw CancellationError()
        }
        let state = AsyncTimeoutState<T>()
        let nanos = UInt64(max(0.05, seconds) * 1_000_000_000)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard state.attach(continuation: continuation) else {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                let workTask = Task.detached(priority: .userInitiated) {
                    do {
                        let value = try await operation()
                        state.resumeOnce(with: .success(value))
                    } catch {
                        state.resumeOnce(with: .failure(error))
                    }
                }

                let timerTask = Task.detached(priority: .userInitiated) {
                    try? await Task.sleep(nanoseconds: nanos)
                    guard !Task.isCancelled else { return }
                    state.resumeOnce(with: .failure(RemoteVolumeError.timedOut))
                }

                state.attachTasks(work: workTask, timer: timerTask)
            }
        } onCancel: {
            state.cancelFromCaller()
        }
    }

    private nonisolated static func listArchiveContentsOffPool(of url: URL) -> ArchiveListing? {
        let ext = url.pathExtension.lowercased()
        let exe = (ext == "zip") ? "/usr/bin/zipinfo" : "/usr/bin/bsdtar"
        let args = (ext == "zip") ? ["-1", url.path] : ["-tf", url.path]
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: exe)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let killer = DispatchWorkItem {
            if proc.isRunning {
                proc.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5.2, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        killer.cancel()
        guard proc.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8) else {
            return nil
        }
        let allLines = output
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return ArchiveListing(
            formatLabel: ArchiveEngine.formatLabel(for: url),
            entries: Array(allLines.prefix(Self.maxZipEntries)),
            totalEntries: allLines.count
        )
    }

    /// `nil` lets a folder that merely ends in `.epub` fall back to the normal folder/package preview.
    private func loadEbookPreview(url: URL, isFolder: Bool) async -> EbookPreviewInfo? {
        guard let raw = await RustCoreBridge.ebookPreview(at: url) else { return nil }
        if isFolder && raw.error != nil { return nil }
        var cover: CGImage?
        if let b64 = raw.cover_base64, let data = Data(base64Encoded: b64),
           let src = CGImageSourceCreateWithData(data as CFData, nil) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 600,
            ]
            cover = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }
        var blocks: [EbookBlock] = []
        for chapter in raw.chapters {
            let heading = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !heading.isEmpty {
                blocks.append(EbookBlock(id: blocks.count, isHeading: true, text: heading))
            }
            var paragraphs = chapter.text.components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            // The heading is usually repeated as the chapter's first paragraph.
            if !heading.isEmpty, paragraphs.first == heading { paragraphs.removeFirst() }
            for para in paragraphs {
                blocks.append(EbookBlock(id: blocks.count, isHeading: false, text: para))
            }
        }
        let description = raw.description.count > 800 ? String(raw.description.prefix(800)) + "…" : raw.description
        return EbookPreviewInfo(
            format: raw.format,
            title: raw.title,
            authors: raw.authors,
            language: raw.language,
            publisher: raw.publisher,
            description: description,
            cover: cover,
            blocks: blocks,
            chapterCount: raw.chapters.count,
            truncated: raw.truncated,
            drm: raw.drm,
            message: raw.error
        )
    }

    private nonisolated static func loadDirectoryPreview(url: URL, throwing: Bool) throws -> PreviewPayload {
        let fm = FileManager.default
        let children: [URL]
        if throwing {
            children = try fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles]
            )
        } else if let listed = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: [.skipsHiddenFiles]
        ) {
            children = listed
        } else {
            return .error(url: url, message: "Unable to read folder contents")
        }

        var folderCount = 0
        var fileCount = 0
        var sample: [DirectorySampleItem] = []
        let sorted = children.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for child in sorted {
            let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let childIsDir = (vals?.isDirectory ?? false) && !(vals?.isPackage ?? false)
            if childIsDir {
                folderCount += 1
            } else {
                fileCount += 1
            }
            if sample.count < 40 {
                sample.append(DirectorySampleItem(name: child.lastPathComponent, isDir: childIsDir))
            }
        }
        return .directory(url: url, folderCount: folderCount, fileCount: fileCount, sampleChildren: sample)
    }

    private func loadMediaMetadata(url: URL, isVideo: Bool) async -> MediaMetadata {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let durationSec: Double? = await {
            guard let dur = try? await asset.load(.duration), dur.isNumeric, dur.seconds.isFinite, dur.seconds > 0 else {
                return nil
            }
            return dur.seconds
        }()

        var resolution: String? = nil
        if isVideo, let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first {
            if let natural = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform) {
                let transformed = natural.applying(transform)
                let w = Int(abs(transformed.width).rounded())
                let h = Int(abs(transformed.height).rounded())
                if w > 0 && h > 0 {
                    resolution = "\(w) × \(h)"
                }
            }
        }

        var title: String? = nil
        var artist: String? = nil
        var album: String? = nil
        var artwork: CGImage? = nil

        if let commonMeta = try? await asset.load(.commonMetadata) {
            for item in commonMeta {
                switch item.commonKey {
                case .commonKeyTitle:
                    title = try? await item.load(.stringValue)
                case .commonKeyArtist:
                    artist = try? await item.load(.stringValue)
                case .commonKeyAlbumName:
                    album = try? await item.load(.stringValue)
                case .commonKeyArtwork:
                    if let data = try? await item.load(.dataValue),
                       let src = CGImageSourceCreateWithData(data as CFData, nil) {
                        let opts: [CFString: Any] = [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceThumbnailMaxPixelSize: 480,
                        ]
                        artwork = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                    }
                default:
                    break
                }
            }
        }

        return MediaMetadata(
            title: title,
            artist: artist,
            album: album,
            durationSeconds: durationSec,
            resolution: resolution,
            artwork: artwork
        )
    }

    private struct BoundedTextResult: Sendable {
        let text: String
        let truncated: Bool
    }

    private nonisolated static func loadImagePayload(url: URL, ext: String, fileSize: UInt64) -> PreviewPayload? {
        if ext == "gif", let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 1 {
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let w = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let h = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0
            return .animatedImage(url: url, pixelWidth: w, pixelHeight: h, fileSize: fileSize)
        }
        return loadImageThumbnail(url: url, fileSize: fileSize)
    }

    private nonisolated static func loadImageThumbnail(url: URL, fileSize: UInt64) -> PreviewPayload? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let rawW = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let rawH = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let orientation = (props?[kCGImagePropertyOrientation] as? Int) ?? 1
        let isTransposed = (orientation >= 5 && orientation <= 8)
        let origW = isTransposed ? rawH : rawW
        let origH = isTransposed ? rawW : rawH

        // Extract concise camera EXIF summary if available (e.g. "FUJIFILM X-T2 · f/2.0 · ISO 200")
        var exifParts: [String] = []
        if let tiff = props?[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           let model = tiff[kCGImagePropertyTIFFModel] as? String, !model.isEmpty {
            exifParts.append(model.trimmingCharacters(in: .whitespaces))
        }
        if let exif = props?[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let fNum = exif[kCGImagePropertyExifFNumber] as? Double, fNum > 0 {
                exifParts.append(String(format: "f/%.1f", fNum))
            }
            if let isoArr = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let iso = isoArr.first {
                exifParts.append("ISO \(iso)")
            }
        }
        let exifSummary = exifParts.isEmpty ? nil : exifParts.joined(separator: " · ")

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxImagePixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            return nil
        }
        return .image(
            url: url,
            cgImage: cgImage,
            pixelWidth: origW > 0 ? origW : cgImage.width,
            pixelHeight: origH > 0 ? origH : cgImage.height,
            fileSize: fileSize,
            exifSummary: exifSummary
        )
    }

    private nonisolated static func readBoundedUTF8Guarded(
        url: URL,
        maxBytes: Int,
        isRemote: Bool
    ) async throws -> (String, Bool)? {
        if isRemote {
            let result = try await RemoteVolumeGuard.runOffPool(
                timeoutSeconds: Self.remoteContentTimeoutSeconds,
                at: url
            ) {
                try Self.readBoundedUTF8(url: url, maxBytes: maxBytes, throwing: true)
            }
            return result.map { ($0.text, $0.truncated) }
        }
        let result = try Self.readBoundedUTF8(url: url, maxBytes: maxBytes, throwing: false)
        return result.map { ($0.text, $0.truncated) }
    }

    private nonisolated static func readBoundedUTF8(
        url: URL,
        maxBytes: Int,
        throwing: Bool
    ) throws -> BoundedTextResult? {
        let handle: FileHandle
        let data: Data
        if throwing {
            handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        } else {
            guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? h.close() }
            guard let d = try? h.read(upToCount: maxBytes + 1) else { return nil }
            data = d
        }
        let truncated = data.count > maxBytes
        let slice = truncated ? data.prefix(maxBytes) : data
        // Reject binary files containing NUL bytes
        if slice.contains(0) { return nil }
        guard let str = String(data: slice, encoding: .utf8) else { return nil }
        return BoundedTextResult(text: str, truncated: truncated)
    }

    private nonisolated static func loadHexDump(
        url: URL,
        fileSize: UInt64,
        kindLabel: String,
        throwing: Bool
    ) throws -> PreviewPayload {
        let data: Data
        if throwing {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: Self.maxHexBytes) ?? Data()
        } else {
            guard let handle = try? FileHandle(forReadingFrom: url),
                  let d = try? handle.read(upToCount: Self.maxHexBytes) else {
                return .error(url: url, message: "Unable to read file bytes")
            }
            try? handle.close()
            data = d
        }

        let bytes = [UInt8](data)
        var lines: [String] = []
        lines.reserveCapacity((bytes.count + 15) / 16)
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + 16, bytes.count)
            let chunk = bytes[offset..<end]
            var hexPart = ""
            var asciiPart = ""
            for (idx, byte) in chunk.enumerated() {
                if idx == 8 { hexPart += " " }
                hexPart += String(format: "%02X ", byte)
                if byte >= 32 && byte <= 126 {
                    asciiPart.append(Character(UnicodeScalar(byte)))
                } else {
                    asciiPart.append(".")
                }
            }
            let paddedHex = hexPart.padding(toLength: 49, withPad: " ", startingAt: 0)
            lines.append(String(format: "%08X  %@ |%@|", offset, paddedHex, asciiPart))
            offset += 16
        }
        if lines.isEmpty {
            lines.append("(Empty file — 0 bytes)")
        }
        return .hex(url: url, hexLines: lines, fileSize: fileSize, kindLabel: kindLabel)
    }

    private func buildJSONNodes(key: String, value: Any, path: String, depth: Int, budget: inout Int) -> [JSONTreeNode] {
        guard budget > 0 else { return [] }
        budget -= 1

        if let dict = value as? [String: Any] {
            let sortedKeys = dict.keys.sorted()
            let children: [JSONTreeNode] = depth < 8
                ? sortedKeys.flatMap { k in
                    buildJSONNodes(key: k, value: dict[k] as Any, path: "\(path).\(k)", depth: depth + 1, budget: &budget)
                }
                : []
            return [JSONTreeNode(
                id: path,
                key: key,
                valueSummary: "{ \(dict.count) keys }",
                leafKind: .container,
                children: children.isEmpty ? nil : children
            )]
        } else if let arr = value as? [Any] {
            let children: [JSONTreeNode] = depth < 8
                ? arr.prefix(200).enumerated().flatMap { idx, item in
                    buildJSONNodes(key: "[\(idx)]", value: item, path: "\(path)[\(idx)]", depth: depth + 1, budget: &budget)
                }
                : []
            return [JSONTreeNode(
                id: path,
                key: key,
                valueSummary: "[ \(arr.count) items ]",
                leafKind: .container,
                children: children.isEmpty ? nil : children
            )]
        } else if let str = value as? String {
            return [JSONTreeNode(id: path, key: key, valueSummary: "\"\(str)\"", leafKind: .string, children: nil)]
        } else if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return [JSONTreeNode(id: path, key: key, valueSummary: num.boolValue ? "true" : "false", leafKind: .bool, children: nil)]
            }
            return [JSONTreeNode(id: path, key: key, valueSummary: "\(num)", leafKind: .number, children: nil)]
        } else {
            return [JSONTreeNode(id: path, key: key, valueSummary: "null", leafKind: .null, children: nil)]
        }
    }

    private func parseDelimitedRows(lines: [String], delimiter: Character, maxRows: Int) -> [[String]] {
        var rows: [[String]] = []
        rows.reserveCapacity(min(lines.count, maxRows))
        for rawLine in lines {
            if rows.count >= maxRows { break }
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            var cols: [String] = []
            var current = ""
            var inQuotes = false
            for ch in rawLine {
                if ch == "\"" {
                    inQuotes.toggle()
                } else if ch == delimiter && !inQuotes {
                    cols.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                } else {
                    current.append(ch)
                }
            }
            cols.append(current.trimmingCharacters(in: .whitespaces))
            rows.append(cols)
        }
        return rows
    }

    private func languageLabel(for ext: String, filename: String) -> String {
        switch ext {
        case "swift": return "Swift"
        case "rs": return "Rust"
        case "py": return "Python"
        case "js", "jsx": return "JavaScript"
        case "ts", "tsx": return "TypeScript"
        case "c", "h": return "C"
        case "cpp", "hpp", "cc": return "C++"
        case "go": return "Go"
        case "json": return "JSON"
        case "toml": return "TOML"
        case "yaml", "yml": return "YAML"
        case "html", "htm": return "HTML"
        case "css", "scss": return "CSS"
        case "sh", "bash", "zsh": return "Shell"
        case "sql": return "SQL"
        case "xml", "plist": return "XML / Plist"
        case "pine": return "Pine Script"
        default: return ext.isEmpty ? filename : ext.uppercased()
        }
    }
}

/// Bridge to native macOS Quick Look panel (QLPreviewPanel) for rich media, PDF, Keynote, Office, etc.
@MainActor
public final class NativeQuickLookController: NSObject, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    public static let shared = NativeQuickLookController()
    private var currentURLs: [URL] = []

    public func toggle(for urls: [URL]) {
        guard !urls.isEmpty else { return }
        currentURLs = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    public func updateIfVisible(for urls: [URL]) {
        guard let panel = QLPreviewPanel.shared(), panel.isVisible else { return }
        currentURLs = urls
        panel.dataSource = self
        panel.reloadData()
    }

    public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        currentURLs.count
    }

    public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard index >= 0, index < currentURLs.count else { return nil }
        return currentURLs[index] as NSURL
    }
}
