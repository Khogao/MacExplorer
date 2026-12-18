import Foundation
import AVFoundation

public struct DASHStreamTrack: Identifiable, Hashable, Sendable {
    public let id: String
    public let mimeType: String
    public let codecs: String
    public let resolution: String?
    public let bandwidthKbps: Int?
}

public struct UniversalMediaInfo: Sendable {
    public let playableURL: URL?
    public let isVideo: Bool
    public let formatLabel: String
    public let hasFFmpeg: Bool
    public let durationSeconds: Double?
    public let resolution: String?
    public let codecLabel: String?
}

/// Universal media preview helper:
/// - Supports MKV, MPG, MPEG, VOB, MTS, M2TS, AVI, WMV, FLV, VID, 3GP, RMVB, WMA, APE, WV, DSF, etc.
/// - When `ffmpeg` is available on the system, fast-remuxes or hardware-transcodes a bounded preview into a temporary
///   cached `.mp4`/`.m4a` so `AVPlayerView` plays it natively inline with audio & scrubbing.
/// - When `ffmpeg` is not installed, falls back gracefully to AVFoundation check / Quick Look without ever showing a hex dump.
public actor UniversalMediaEngine {
    public static let nativeAVVideoExts: Set<String> = ["mp4", "mov", "m4v", "3gp", "m3u8"]
    public static let nativeAVAudioExts: Set<String> = ["mp3", "m4a", "wav", "aac", "aiff", "aif", "alac", "flac", "caf"]
    public static let webKitVideoExts: Set<String> = ["webm", "ogv"]
    public static let webKitAudioExts: Set<String> = ["ogg", "opus"]
    public static let universalVideoExts: Set<String> = ["mkv", "mpg", "mpeg", "vob", "ts", "mts", "m2ts", "avi", "wmv", "flv", "vid", "rmvb", "asf", "divx"]
    public static let universalAudioExts: Set<String> = ["wma", "ape", "wv", "dsf", "mpc", "ac3", "dts", "mid", "midi"]

    private static let cacheDir: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("MacExplorerMediaCache", isDirectory: true)
    private static let maxCachedFiles = 18

    public init() {}

    public nonisolated static func findExecutable(_ name: String) -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "\(home)/.local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        if let resPath = Bundle.main.resourcePath {
            let bundled = "\(resPath)/bin/\(name)"
            if fm.isExecutableFile(atPath: bundled) { return bundled }
        }
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    public func prepareUniversalMedia(url: URL, isVideo: Bool) async -> UniversalMediaInfo {
        let ext = url.pathExtension.uppercased()
        let label = "\(ext.isEmpty ? "Media" : ext) \(isVideo ? "Video" : "Audio")"

        // 1. Check if Apple AVFoundation can actually open and play this file directly (e.g. some MPG/AVI containers)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        if let isPlayable = try? await asset.load(.isPlayable), isPlayable {
            let dur = try? await asset.load(.duration)
            let secs = (dur?.isNumeric == true && (dur?.seconds.isFinite == true) && (dur?.seconds ?? 0) > 0) ? dur?.seconds : nil
            return UniversalMediaInfo(
                playableURL: url,
                isVideo: isVideo,
                formatLabel: label,
                hasFFmpeg: Self.findExecutable("ffmpeg") != nil,
                durationSeconds: secs,
                resolution: nil,
                codecLabel: nil
            )
        }

        // 2. If ffmpeg is available, fast full-duration remux (or hardware transcode) to cached MP4/M4A for inline playback
        guard let ffmpeg = Self.findExecutable("ffmpeg") else {
            return UniversalMediaInfo(
                playableURL: nil,
                isVideo: isVideo,
                formatLabel: label,
                hasFFmpeg: false,
                durationSeconds: nil,
                resolution: nil,
                codecLabel: nil
            )
        }

        let probe = probeWithFFprobe(url: url)
        guard !Task.isCancelled else {
            return UniversalMediaInfo(
                playableURL: nil,
                isVideo: isVideo,
                formatLabel: label,
                hasFFmpeg: true,
                durationSeconds: probe.duration,
                resolution: probe.resolution,
                codecLabel: probe.codec
            )
        }
        let cachedURL = await transcodePreview(url: url, isVideo: isVideo, videoCodec: probe.codec, ffmpegPath: ffmpeg)
        return UniversalMediaInfo(
            playableURL: cachedURL,
            isVideo: isVideo,
            formatLabel: label,
            hasFFmpeg: true,
            durationSeconds: probe.duration,
            resolution: probe.resolution,
            codecLabel: probe.codec
        )
    }

    /// Parses an MPEG-DASH `.mpd` XML manifest into clean stream track rows (zero external tools).
    public nonisolated static func parseDASHManifest(xml: String) -> [DASHStreamTrack] {
        var tracks: [DASHStreamTrack] = []
        let pattern = #"<Representation\b([^>]*)>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let ns = xml as NSString
        let matches = regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
        for (idx, m) in matches.prefix(40).enumerated() {
            let attrs = ns.substring(with: m.range(at: 1))
            let id = extractXMLAttr("id", from: attrs) ?? "track-\(idx + 1)"
            let mime = extractXMLAttr("mimeType", from: attrs) ?? (attrs.contains("width=") ? "video/mp4" : "audio/mp4")
            let codecs = extractXMLAttr("codecs", from: attrs) ?? "—"
            let w = extractXMLAttr("width", from: attrs)
            let h = extractXMLAttr("height", from: attrs)
            let res: String? = w.flatMap { width in h.map { "\(width) × \($0)" } }
            let bw = extractXMLAttr("bandwidth", from: attrs).flatMap(Int.init).map { $0 / 1000 }
            tracks.append(DASHStreamTrack(
                id: "\(id)-\(idx)",
                mimeType: mime,
                codecs: codecs,
                resolution: res,
                bandwidthKbps: bw
            ))
        }
        return tracks
    }

    private nonisolated static func extractXMLAttr(_ name: String, from attrs: String) -> String? {
        let pattern = #"\b"# + name + #"\s*=\s*"([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: attrs, range: NSRange(location: 0, length: (attrs as NSString).length)) else {
            return nil
        }
        return (attrs as NSString).substring(with: match.range(at: 1))
    }

    private func probeWithFFprobe(url: URL) -> (duration: Double?, resolution: String?, codec: String?) {
        guard let ffprobe = Self.findExecutable("ffprobe") else {
            return (nil, nil, nil)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffprobe)
        proc.arguments = [
            "-v", "error",
            "-show_entries", "format=duration:stream=codec_name,width,height",
            "-of", "json",
            url.path,
        ]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (nil, nil, nil)
            }
            let fmt = root["format"] as? [String: Any]
            let dur = (fmt?["duration"] as? String).flatMap(Double.init)
            let streams = root["streams"] as? [[String: Any]] ?? []
            var res: String?
            var codec: String?
            for s in streams {
                if codec == nil, let c = s["codec_name"] as? String { codec = c.uppercased() }
                if res == nil, let w = s["width"] as? Int, let h = s["height"] as? Int, w > 0, h > 0 {
                    res = "\(w) × \(h)"
                }
            }
            return (dur, res, codec)
        } catch {
            return (nil, nil, nil)
        }
    }

    private nonisolated static func deterministicPathHash(_ input: String) -> String {
        // Stable 64-bit FNV-1a hash so media preview cache survives app restarts
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    private func transcodePreview(url: URL, isVideo: Bool, videoCodec: String?, ffmpegPath: String) async -> URL? {
        guard !Task.isCancelled else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
        pruneCacheIfNeeded()

        let attrs = try? fm.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        let mtime = Int((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        let key = "\(Self.deterministicPathHash(url.path))_\(size)_\(mtime)"
        let outExt = isVideo ? "mp4" : "m4a"
        let outURL = Self.cacheDir.appendingPathComponent("prev_full_\(key).\(outExt)")
        if fm.fileExists(atPath: outURL.path) {
            return outURL
        }

        if isVideo {
            // Fast path: lossless full-duration stream-copy remux for H.264 / HEVC containers (MKV/TS/M2TS/FLV)
            // Takes ~1-3s even for multi-hour movies and preserves 100% of the timeline.
            let codecUpper = videoCodec?.uppercased() ?? ""
            if codecUpper == "H264" || codecUpper == "HEVC" || codecUpper == "H265" {
                var remuxArgs = [
                    "-y", "-v", "error", "-i", url.path,
                    "-map", "0:v:0", "-map", "0:a:0?",
                    "-c:v", "copy",
                ]
                if codecUpper == "HEVC" || codecUpper == "H265" {
                    remuxArgs += ["-tag:v", "hvc1"]
                }
                remuxArgs += [
                    "-c:a", "aac", "-b:a", "160k",
                    "-movflags", "+faststart",
                    outURL.path,
                ]
                if await runFFmpeg(ffmpegPath: ffmpegPath, arguments: remuxArgs, outURL: outURL) {
                    return outURL
                }
                guard !Task.isCancelled else { return nil }
            }

            // Fallback: full-duration Apple Silicon VideoToolbox hardware transcode (no 90s truncation)
            let transcodeArgs = [
                "-y", "-v", "error", "-i", url.path,
                "-map", "0:v:0", "-map", "0:a:0?",
                "-c:v", "h264_videotoolbox", "-b:v", "2500k",
                "-c:a", "aac", "-b:a", "128k",
                "-movflags", "+faststart",
                outURL.path,
            ]
            return await runFFmpeg(ffmpegPath: ffmpegPath, arguments: transcodeArgs, outURL: outURL) ? outURL : nil
        } else {
            // Full-duration audio conversion (no 180s truncation)
            let audioArgs = [
                "-y", "-v", "error", "-i", url.path,
                "-vn", "-c:a", "aac", "-b:a", "192k",
                outURL.path,
            ]
            return await runFFmpeg(ffmpegPath: ffmpegPath, arguments: audioArgs, outURL: outURL) ? outURL : nil
        }
    }

    private func runFFmpeg(ffmpegPath: String, arguments: [String], outURL: URL) async -> Bool {
        guard !Task.isCancelled else { return false }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let fm = FileManager.default
                    do {
                        try proc.run()
                        proc.waitUntilExit()
                        if proc.terminationStatus == 0, fm.fileExists(atPath: outURL.path) {
                            continuation.resume(returning: true)
                            return
                        }
                    } catch {}
                    try? fm.removeItem(at: outURL)
                    continuation.resume(returning: false)
                }
            }
        } onCancel: {
            if proc.isRunning {
                proc.terminate()
            }
        }
    }

    private func pruneCacheIfNeeded() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: Self.cacheDir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ), files.count > Self.maxCachedFiles else { return }

        let sorted = files.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
        for old in sorted.prefix(files.count - Self.maxCachedFiles) {
            try? fm.removeItem(at: old)
        }
    }
}
