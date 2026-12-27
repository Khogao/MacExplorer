import Foundation
import CExplorerCore

public struct RustDuplicateGroup: Identifiable, Hashable, Codable, Sendable {
    public var id: String { hash_hex }
    public let hash_hex: String
    public let file_size: UInt64
    public let wasted_bytes: UInt64
    public let paths: [String]
}

public struct RustContentHit: Codable, Sendable {
    public let path: String
    public let file_name: String
    /// 0 means the file name matched (no content line).
    public let line_number: Int
    public let snippet: String
}

/// Rust content search output: hits plus `.pdf`/`.doc` paths the host must extract itself.
public struct RustContentSearchResult: Codable, Sendable {
    public let hits: [RustContentHit]
    public let host_extract_paths: [String]
    public static let empty = RustContentSearchResult(hits: [], host_extract_paths: [])
}

public struct RustEbookChapter: Codable, Sendable {
    public let title: String
    public let text: String
}

/// Text-only e-book preview from the Rust core (EPUB/FB2/MOBI/AZW/AZW3).
public struct RustEbookPreview: Codable, Sendable {
    public let format: String
    public let title: String
    public let authors: [String]
    public let language: String
    public let publisher: String
    public let description: String
    public let cover_base64: String?
    public let cover_mime: String
    public let chapters: [RustEbookChapter]
    public let truncated: Bool
    public let drm: Bool
    public let error: String?
}

public struct RustDirSearchHit: Codable, Sendable {
    public let path: String
    public let name: String
    public let is_dir: Bool
    public let file_size: UInt64
}

/// Rust-owned cancellation flag for long FFI walks; `cancel()` is safe from any thread.
public final class RustCancelToken: @unchecked Sendable {
    fileprivate let raw: UnsafeMutableRawPointer?

    public init() { raw = explorer_core_cancel_token_new() }
    public func cancel() { explorer_core_cancel_token_cancel(raw) }
    deinit { explorer_core_cancel_token_free(raw) }
}

public struct RustArchiveExtractResult: Codable, Sendable {
    public let ok: Bool
    public let extracted_count: Int
    public let skipped_junk: Int
    public let dest_dir: String
    public let error: String?
}

public struct RustFileTypeQuery: Codable, Sendable, Equatable {
    public let kind: String?
    public let remaining_tokens: [String]
    public let extensions_csv: String

    public var fileKind: FileKind? {
        kind.flatMap(FileKind.init(rawValue:))
    }
}

public struct RustExportItem: Codable, Sendable {
    public let name: String
    public let path: String
    public let is_dir: Bool
    public let file_size: UInt64?

    public init(from item: SearchResultItem) {
        self.name = item.name
        self.path = item.url.standardizedFileURL.path
        self.is_dir = item.isDir
        self.file_size = item.fileSize
    }
}

private struct RustStorageItemDTO: Codable, Sendable {
    let path: String
    let name: String
    let is_dir: Bool
    let bytes: UInt64
    let item_count: Int
}

/// Zero-overhead Swift bridge to the shared native Rust core (`libexplorer_core.a`):
/// - Parallel `jwalk` + `rayon` Storage Breakdown
/// - 3-stage `BLAKE3` Duplicate File Finder
/// - Parallel `ignore` (ripgrep-style) Content Search
/// - Clean Zip-Slip-safe Archive Extractor (auto-skips `__MACOSX` & `.DS_Store`)
public enum RustCoreBridge {

    /// Dedicated concurrent queue for blocking Rust FFI calls so long scans never starve Swift's cooperative pool.
    private static let ffiQueue = DispatchQueue(
        label: "com.khogao.MacExplorer.rustFFI",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private static func takeOwnedString(_ ptr: UnsafeMutablePointer<CChar>?) -> String {
        guard let ptr else { return "[]" }
        defer { explorer_core_free_string(ptr) }
        return String(cString: ptr)
    }

    private static func runCancellableFFI<T: Sendable>(
        _ work: @escaping @Sendable (RustCancelToken) -> T
    ) async -> T {
        let token = RustCancelToken()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                ffiQueue.async {
                    let result = work(token)
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            token.cancel()
        }
    }

    public static func scanStorage(at rootDir: URL) async -> [StorageEntryItem] {
        let rootPath = rootDir.path
        return await runCancellableFFI { token in
            let json = rootPath.withCString { cRoot in
                withExtendedLifetime(token) {
                    takeOwnedString(explorer_core_scan_storage(cRoot, token.raw))
                }
            }
            guard let data = json.data(using: .utf8),
                  let dtos = try? JSONDecoder().decode([RustStorageItemDTO].self, from: data) else {
                return []
            }
            return dtos.map { dto in
                StorageEntryItem(
                    url: URL(fileURLWithPath: dto.path).standardizedFileURL,
                    name: dto.name,
                    isDir: dto.is_dir,
                    bytes: dto.bytes,
                    itemCount: dto.item_count
                )
            }
        }
    }

    public static func findDuplicates(at rootDir: URL, minBytes: UInt64 = 1024, maxGroups: UInt32 = 200) async -> [RustDuplicateGroup] {
        let rootPath = rootDir.path
        return await runCancellableFFI { token in
            let json = rootPath.withCString { cRoot in
                withExtendedLifetime(token) {
                    takeOwnedString(explorer_core_find_duplicates(cRoot, minBytes, maxGroups, token.raw))
                }
            }
            guard let data = json.data(using: .utf8),
                  let groups = try? JSONDecoder().decode([RustDuplicateGroup].self, from: data) else {
                return []
            }
            return groups
        }
    }

    public static func fastContentSearch(at rootDir: URL, query: String, maxHits: UInt32 = 120) async -> RustContentSearchResult {
        let rootPath = rootDir.path
        return await runCancellableFFI { token in
            let json = rootPath.withCString { cRoot in
                query.withCString { cQuery in
                    withExtendedLifetime(token) {
                        takeOwnedString(explorer_core_content_search(cRoot, cQuery, maxHits, token.raw))
                    }
                }
            }
            guard let data = json.data(using: .utf8),
                  let result = try? JSONDecoder().decode(RustContentSearchResult.self, from: data) else {
                return .empty
            }
            return result
        }
    }

    public static func fastDirSearchSync(
        at rootDir: URL,
        tokens: String,
        extensionsCSV: String,
        maxResults: UInt32 = 1000,
        cancelToken: RustCancelToken? = nil
    ) -> [RustDirSearchHit]? {
        let rootPath = rootDir.standardizedFileURL.path
        let json = rootPath.withCString { cRoot in
            tokens.withCString { cTokens in
                extensionsCSV.withCString { cExts in
                    withExtendedLifetime(cancelToken) {
                        takeOwnedString(explorer_core_search_dir(cRoot, cTokens, cExts, maxResults, cancelToken?.raw))
                    }
                }
            }
        }
        guard let data = json.data(using: .utf8),
              let hits = try? JSONDecoder().decode([RustDirSearchHit].self, from: data) else {
            return nil
        }
        return hits
    }

    /// Metadata, cover and opening chapters of an e-book; `nil` only if the core returned no JSON.
    public static func ebookPreview(at url: URL, maxChars: UInt32 = 60_000) async -> RustEbookPreview? {
        let path = url.path
        return await withCheckedContinuation { continuation in
            ffiQueue.async {
                let json = path.withCString { takeOwnedString(explorer_core_ebook_preview($0, maxChars)) }
                let book = json.data(using: .utf8).flatMap { try? JSONDecoder().decode(RustEbookPreview.self, from: $0) }
                continuation.resume(returning: book)
            }
        }
    }

    public static func extractArchiveClean(archiveURL: URL, destDir: URL) async -> RustArchiveExtractResult {
        let arcPath = archiveURL.path
        let dstPath = destDir.path
        return await withCheckedContinuation { continuation in
            ffiQueue.async {
                let json = arcPath.withCString { cArc in
                    dstPath.withCString { cDst in
                        takeOwnedString(explorer_core_extract_clean(cArc, cDst))
                    }
                }
                guard let data = json.data(using: .utf8),
                      let res = try? JSONDecoder().decode(RustArchiveExtractResult.self, from: data) else {
                    continuation.resume(returning: RustArchiveExtractResult(
                        ok: false,
                        extracted_count: 0,
                        skipped_junk: 0,
                        dest_dir: dstPath,
                        error: "Failed to decode Rust extractor response."
                    ))
                    return
                }
                continuation.resume(returning: res)
            }
        }
    }

    public static func parseFileTypeQuery(_ query: String) -> RustFileTypeQuery {
        let json = query.withCString { cQuery in
            takeOwnedString(explorer_core_parse_file_type_query(cQuery))
        }
        guard let data = json.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(RustFileTypeQuery.self, from: data) else {
            return RustFileTypeQuery(kind: nil, remaining_tokens: [], extensions_csv: "")
        }
        return parsed
    }

    public static func generateM3U8Playlist(items: [SearchResultItem]) -> String {
        let payload = items.map(RustExportItem.init(from:))
        guard let encoded = try? JSONEncoder().encode(payload),
              let jsonStr = String(data: encoded, encoding: .utf8) else {
            return "#EXTM3U\n"
        }
        return jsonStr.withCString { cItems in
            guard let ptr = explorer_core_generate_m3u8(cItems) else { return "#EXTM3U\n" }
            defer { explorer_core_free_string(ptr) }
            return String(cString: ptr)
        }
    }

    public static func generateHTMLFileList(
        title: String,
        query: String,
        baseDir: URL?,
        items: [SearchResultItem]
    ) -> String {
        let payload = items.map(RustExportItem.init(from:))
        let jsonStr = (try? JSONEncoder().encode(payload))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let basePath = baseDir?.standardizedFileURL.path ?? ""
        return title.withCString { cTitle in
            query.withCString { cQuery in
                basePath.withCString { cBase in
                    jsonStr.withCString { cItems in
                        guard let ptr = explorer_core_generate_html_list(cTitle, cQuery, cBase, cItems) else {
                            return ""
                        }
                        defer { explorer_core_free_string(ptr) }
                        return String(cString: ptr)
                    }
                }
            }
        }
    }

    public static func thumbPackGet(cacheDir: URL, filePath: String, mtimeSecs: Int64, size: UInt64) -> Data? {
        let dirPath = cacheDir.path
        let hexStr: String? = dirPath.withCString { cDir in
            filePath.withCString { cFile in
                guard let ptr = explorer_core_thumb_pack_get(cDir, cFile, mtimeSecs, size) else {
                    return nil
                }
                defer { explorer_core_free_string(ptr) }
                return String(cString: ptr)
            }
        }
        guard let hexStr, hexStr.count >= 2, hexStr.count.isMultiple(of: 2) else { return nil }
        var out = Data(capacity: hexStr.count / 2)
        var idx = hexStr.startIndex
        while idx < hexStr.endIndex {
            let next = hexStr.index(idx, offsetBy: 2)
            guard let byte = UInt8(hexStr[idx..<next], radix: 16) else { return nil }
            out.append(byte)
            idx = next
        }
        return out
    }

    public static func thumbPackPut(cacheDir: URL, filePath: String, mtimeSecs: Int64, size: UInt64, data: Data) -> Bool {
        guard !data.isEmpty, let count = UInt32(exactly: data.count) else { return false }
        let dirPath = cacheDir.path
        return dirPath.withCString { cDir in
            filePath.withCString { cFile in
                data.withUnsafeBytes { raw in
                    guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
                    return explorer_core_thumb_pack_put(cDir, cFile, mtimeSecs, size, ptr, count) != 0
                }
            }
        }
    }
}
