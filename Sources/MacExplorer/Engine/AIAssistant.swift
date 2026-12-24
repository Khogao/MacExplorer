import Foundation
import Security
import ImageIO
import AppKit
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum AIProvider: String, CaseIterable, Codable, Sendable {
    case appleIntelligence = "apple_intelligence"
    case gemini = "gemini"
    case localOpenAI = "local_openai"

    public var label: String {
        switch self {
        case .appleIntelligence: return "Apple Intelligence (On-Device)"
        case .gemini: return "Gemini API (Cloud)"
        case .localOpenAI: return "Local LLM (Offline)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .appleIntelligence: return "Apple AI"
        case .gemini: return "Gemini"
        case .localOpenAI: return "Local AI"
        }
    }
}

public struct AIConfig: Sendable {
    public var provider: AIProvider
    public var geminiModel: String
    public var localEndpoint: String
    public var localModel: String

    public static let defaultConfig = AIConfig(
        provider: .appleIntelligence,
        geminiModel: "gemini-2.5-flash",
        localEndpoint: "http://127.0.0.1:8080/v1/chat/completions",
        localModel: "qwen3"
    )
}

public enum AIKeychain {
    private static let service = "com.khogao.MacExplorer.ai"
    private static let account = "gemini_api_key"

    public static func loadGeminiAPIKey() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data,
           let key = String(data: data, encoding: .utf8), !key.isEmpty {
            return key
        }
        return ProcessInfo.processInfo.environment["GEMINI_API_KEY"] ?? ""
    }

    @discardableResult
    public static func saveGeminiAPIKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(deleteQuery as CFDictionary)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return true
        }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
        ]
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }
}

public enum AIConfigStore {
    private static let kProvider = "ai.provider"
    private static let kGeminiModel = "ai.geminiModel"
    private static let kLocalEndpoint = "ai.localEndpoint"
    private static let kLocalModel = "ai.localModel"

    public static func load() -> AIConfig {
        let ud = UserDefaults.standard
        let provider = ud.string(forKey: kProvider).flatMap(AIProvider.init(rawValue:)) ?? .appleIntelligence
        let geminiModel = ud.string(forKey: kGeminiModel).flatMap { $0.isEmpty ? nil : $0 } ?? AIConfig.defaultConfig.geminiModel
        let localEndpoint = ud.string(forKey: kLocalEndpoint).flatMap { $0.isEmpty ? nil : $0 } ?? AIConfig.defaultConfig.localEndpoint
        let localModel = ud.string(forKey: kLocalModel).flatMap { $0.isEmpty ? nil : $0 } ?? AIConfig.defaultConfig.localModel
        return AIConfig(provider: provider, geminiModel: geminiModel, localEndpoint: localEndpoint, localModel: localModel)
    }

    public static func save(_ config: AIConfig) {
        let ud = UserDefaults.standard
        ud.set(config.provider.rawValue, forKey: kProvider)
        ud.set(config.geminiModel, forKey: kGeminiModel)
        ud.set(config.localEndpoint, forKey: kLocalEndpoint)
        ud.set(config.localModel, forKey: kLocalModel)
    }
}

// MARK: - Safe Structured Plan & Undo Types

public enum AIOpKind: String, Codable, Sendable {
    case mkdir
    case copy
    case rename
    case move
    case trash
    case tag

    public var badge: String {
        rawValue.uppercased()
    }
}

public enum AIViewAction: Hashable, Sendable {
    case filter(String)
    case sort(SortKey, SortOrder)
    case selectMatching(String)
    case previewFile(String)
    case searchFolder(String)
    /// Phrase search over file names and document contents (Word/Excel/PowerPoint/PDF/text).
    case searchContent(String)
}

public struct AIPlannedOp: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let kind: AIOpKind
    public let sourceRel: String
    public let destRel: String
    public let tagName: String?
    public let reason: String
    public var enabled: Bool
    public let validationError: String?

    public var isValid: Bool { validationError == nil }

    public init(
        id: UUID = UUID(),
        kind: AIOpKind,
        sourceRel: String,
        destRel: String,
        tagName: String? = nil,
        reason: String,
        enabled: Bool = true,
        validationError: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.sourceRel = sourceRel
        self.destRel = destRel
        self.tagName = tagName
        self.reason = reason
        self.enabled = enabled && (validationError == nil)
        self.validationError = validationError
    }
}

public struct AIFilePlan: Sendable {
    public let baseDir: URL
    public let summary: String
    public let answer: String?
    public let viewAction: AIViewAction?
    public var operations: [AIPlannedOp]

    public var enabledValidCount: Int {
        operations.filter { $0.enabled && $0.isValid }.count
    }

    public init(
        baseDir: URL,
        summary: String,
        answer: String? = nil,
        viewAction: AIViewAction? = nil,
        operations: [AIPlannedOp]
    ) {
        self.baseDir = baseDir
        self.summary = summary
        self.answer = answer
        self.viewAction = viewAction
        self.operations = operations
    }
}

public enum AIUndoStep: Sendable {
    case moveBack(from: URL, to: URL)
    case removeEmptyDir(URL)
    case trashCopied(URL)
}

public struct AIUndoBatch: Sendable {
    public let summary: String
    public let steps: [AIUndoStep]
}

// MARK: - Raw JSON Schema from LLM

private struct RawAIPlanJSON: Decodable {
    let summary: String?
    let answer: String?
    let operations: [RawAIOpJSON]?
}

private struct RawAIOpJSON: Decodable {
    let kind: String
    let source: String?
    let destination: String?
    let tag: String?
    let reason: String?
}

public enum AIPlanParser {
    /// Parses JSON (even if wrapped in ```json fences) and enforces strict directory-sandbox + disk-existence grounding (ECC Safety).
    public static func parseAndValidate(rawText: String, baseDir: URL, existingNames: Set<String>? = nil) throws -> AIFilePlan {
        let jsonText = extractJSONObject(from: rawText)
        guard let data = jsonText.data(using: .utf8) else {
            // If the model replied with plain prose answer instead of JSON, treat it cleanly as an answer
            let plain = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !plain.isEmpty {
                return AIFilePlan(baseDir: baseDir.standardizedFileURL, summary: "AI Answer", answer: plain, operations: [])
            }
            throw "AI response was empty"
        }
        let decoded: RawAIPlanJSON
        do {
            decoded = try JSONDecoder().decode(RawAIPlanJSON.self, from: data)
        } catch {
            // Graceful fallback: if the model answered a question in plain text instead of JSON, show it as an answer
            let plain = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !plain.hasPrefix("{"), !plain.isEmpty {
                return AIFilePlan(baseDir: baseDir.standardizedFileURL, summary: "AI Answer", answer: plain, operations: [])
            }
            throw "Could not parse AI response JSON: \(error.localizedDescription)"
        }

        let stdBase = baseDir.standardizedFileURL
        let fm = FileManager.default
        var ops: [AIPlannedOp] = []
        var seenOpKeys = Set<String>()
        for raw in (decoded.operations ?? []) {
            let lowerKind = raw.kind.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard let kind = AIOpKind(rawValue: lowerKind) else {
                ops.append(AIPlannedOp(
                    kind: .trash,
                    sourceRel: raw.source ?? "",
                    destRel: raw.destination ?? "",
                    reason: raw.reason ?? "Blocked unsupported action '\(raw.kind)'",
                    enabled: false,
                    validationError: "Action '\(raw.kind)' is not permitted (only mkdir/rename/move/trash/tag allowed)"
                ))
                continue
            }

            let src = cleanRelPath(raw.source ?? "")
            let dst = cleanRelPath(raw.destination ?? "")
            let reason = raw.reason ?? ""
            let err = validateOp(kind: kind, src: src, dst: dst, tag: raw.tag, baseDir: stdBase, existingNames: existingNames, fm: fm)
            // Silently drop hallucinated non-existent sources (e.g. small on-device models inventing filenames)
            if err == "__HALLUCINATED_SOURCE__" {
                continue
            }
            let dedupKey = "\(kind.rawValue)|\(src.lowercased())|\(dst.lowercased())|\((raw.tag ?? "").lowercased())"
            guard seenOpKeys.insert(dedupKey).inserted else { continue }
            ops.append(AIPlannedOp(
                kind: kind,
                sourceRel: src,
                destRel: dst,
                tagName: raw.tag,
                reason: reason,
                enabled: err == nil,
                validationError: err
            ))
        }

        let cleanAnswer = decoded.answer?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AIFilePlan(
            baseDir: stdBase,
            summary: decoded.summary ?? (ops.isEmpty ? "AI Response" : "Planned \(ops.count) operation(s)"),
            answer: (cleanAnswer?.isEmpty == false) ? cleanAnswer : nil,
            operations: ops
        )
    }

    public static func safeResolve(relative: String, inside baseDir: URL) -> URL? {
        guard !relative.isEmpty else { return nil }
        if relative.hasPrefix("/") || relative.hasPrefix("~") { return nil }
        let comps = relative.split(separator: "/").map(String.init)
        if comps.isEmpty || comps.contains(".") || comps.contains("..") { return nil }
        let stdBase = baseDir.standardizedFileURL
        let resolved = stdBase.appendingPathComponent(relative).standardizedFileURL
        let basePrefix = stdBase.path.hasSuffix("/") ? stdBase.path : (stdBase.path + "/")
        guard resolved.path.hasPrefix(basePrefix) else { return nil }

        // Resolve symlinks on baseDir and the nearest existing ancestor of resolved to block symlink escape
        let realBase = stdBase.resolvingSymlinksInPath().standardizedFileURL
        let realBasePrefix = realBase.path.hasSuffix("/") ? realBase.path : (realBase.path + "/")
        let fm = FileManager.default
        var probe = resolved
        while !fm.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        let realProbe = probe.resolvingSymlinksInPath().standardizedFileURL
        guard realProbe.path == realBase.path || realProbe.path.hasPrefix(realBasePrefix) else {
            return nil
        }
        return resolved
    }

    private static func cleanRelPath(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func validateOp(
        kind: AIOpKind,
        src: String,
        dst: String,
        tag: String?,
        baseDir: URL,
        existingNames: Set<String>?,
        fm: FileManager
    ) -> String? {
        func sourceExists(_ rel: String, resolved: URL) -> Bool {
            if let existingNames, existingNames.contains(rel) {
                return true
            }
            return fm.fileExists(atPath: resolved.path)
        }

        switch kind {
        case .mkdir:
            guard safeResolve(relative: dst.isEmpty ? src : dst, inside: baseDir) != nil else {
                return "Invalid or out-of-folder directory path"
            }
        case .copy, .rename, .move:
            guard let srcURL = safeResolve(relative: src, inside: baseDir) else {
                return "Invalid or out-of-folder source path"
            }
            guard sourceExists(src, resolved: srcURL) else {
                return "__HALLUCINATED_SOURCE__"
            }
            guard safeResolve(relative: dst, inside: baseDir) != nil else {
                return "Invalid or out-of-folder destination path"
            }
            if src == dst {
                return "Source and destination are identical"
            }
        case .trash:
            guard let srcURL = safeResolve(relative: src, inside: baseDir) else {
                return "Invalid or out-of-folder trash target"
            }
            guard sourceExists(src, resolved: srcURL) else {
                return "__HALLUCINATED_SOURCE__"
            }
        case .tag:
            guard let srcURL = safeResolve(relative: src, inside: baseDir) else {
                return "Invalid or out-of-folder tag target"
            }
            guard sourceExists(src, resolved: srcURL) else {
                return "__HALLUCINATED_SOURCE__"
            }
            guard let t = tag, FinderTag.fromNativeTagNames([t]) != nil else {
                return "Unknown Finder tag '\(tag ?? "")'"
            }
        }
        return nil
    }

    private static func extractJSONObject(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}") {
            return String(trimmed[start...end])
        }
        return trimmed
    }
}

public struct DiscoveredLocalModel: Identifiable, Hashable, Sendable {
    public var id: String { "\(endpoint)|\(model)" }
    public let runtimeLabel: String
    public let endpoint: String
    public let model: String
}

// MARK: - AI Assistant Actor (Off-Main-Thread Networking + Safe Plan Execution)

public actor AIAssistant {
    public init() {}

    /// Probes common local loopback LLM servers in parallel (Ollama, LM Studio, llama.cpp / MLX) via /v1/models.
    public func discoverLocalModels() async -> [DiscoveredLocalModel] {
        let probes: [(label: String, base: String)] = [
            ("Ollama", "http://127.0.0.1:11434"),
            ("LM Studio", "http://127.0.0.1:1234"),
            ("llama.cpp / MLX", "http://127.0.0.1:8080"),
            ("MLX-LM", "http://127.0.0.1:8000"),
        ]

        return await withTaskGroup(of: [DiscoveredLocalModel].self) { group in
            for probe in probes {
                group.addTask {
                    await Self.probeLoopbackServer(label: probe.label, baseURL: probe.base)
                }
            }
            var found: [DiscoveredLocalModel] = []
            for await batch in group {
                found.append(contentsOf: batch)
            }
            return found
        }
    }

    private nonisolated static func probeLoopbackServer(label: String, baseURL: String) async -> [DiscoveredLocalModel] {
        guard let modelsURL = URL(string: "\(baseURL)/v1/models") else { return [] }
        var req = URLRequest(url: modelsURL)
        req.timeoutInterval = 0.75
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            return []
        }
        let chatEndpoint = "\(baseURL)/v1/chat/completions"
        return list.prefix(6).compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            return DiscoveredLocalModel(runtimeLabel: label, endpoint: chatEndpoint, model: id)
        }
    }

    public func generateFilePlan(
        instruction: String,
        baseDir: URL,
        entries: [FileEntry],
        selectedFile: URL? = nil,
        config: AIConfig,
        apiKey: String
    ) async throws -> AIFilePlan {
        // 1. Instant deterministic view actions (fast, zero hallucination, works identically across Siri AI / Gemini / Local)
        if let viewAction = parseInstantViewAction(instruction, entries: entries) {
            return AIFilePlan(
                baseDir: baseDir.standardizedFileURL,
                summary: describeViewAction(viewAction),
                answer: nil,
                viewAction: viewAction,
                operations: []
            )
        }

        // 2. Detect question-style queries so small on-device models answer directly instead of hallucinating file ops
        if looksLikeQuestion(instruction), let target = selectedFile {
            let answerText = try await summarizeFile(
                url: target,
                question: instruction,
                config: config,
                apiKey: apiKey
            )
            return AIFilePlan(
                baseDir: baseDir.standardizedFileURL,
                summary: "Answer about \(target.lastPathComponent)",
                answer: answerText,
                operations: []
            )
        }

        let listing = entries.prefix(200).map { entry -> String in
            let typeTag = entry.isDir ? "DIR" : "FILE"
            let sizeStr = entry.isDir ? "-" : formatSize(entry.size)
            let dateStr = formatDate(entry.modified)
            return "- [\(typeTag)] \(entry.name) (\(sizeStr), \(dateStr))"
        }.joined(separator: "\n")

        let systemPrompt = """
        You are MacExplorer AI, a careful macOS file assistant.
        Reply ONLY with a valid JSON object matching:
        {
          "summary": "Short summary",
          "answer": "Optional text answer if the user asked a question (otherwise null)",
          "operations": [
            { "kind": "mkdir|rename|move|tag|trash", "source": "<exact filename from list>", "destination": "<relative path>", "tag": "Red|Orange|Yellow|Green|Blue|Purple|Gray", "reason": "Why" }
          ]
        }
        STRICT RULES:
        - If the user is asking a question (not requesting file changes), put the reply in "answer" and set "operations": [].
        - ONLY reference EXACT filenames from the provided list. NEVER invent filenames.
        - NEVER change a file's extension unless explicitly requested.
        - All paths MUST be relative to the current folder (no '/' prefix, no '..').
        - Allowed kinds ONLY: mkdir, copy, rename, move, tag, trash. NEVER invent delete.
        """

        let userPrompt = """
        Current folder: \(baseDir.lastPathComponent)
        Selected file: \(selectedFile?.lastPathComponent ?? "none")
        Files (\(entries.count) total):
        \(listing)

        User request: \(instruction)
        """

        let rawResponse = try await callLLM(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            imageJPEGData: nil,
            jsonMode: true,
            config: config,
            apiKey: apiKey
        )
        let existingNames = Set(entries.map(\.name))
        return try AIPlanParser.parseAndValidate(rawText: rawResponse, baseDir: baseDir, existingNames: existingNames)
    }

    /// Pulls the core phrase out of a natural "find documents about X" request, keeping the user's casing.
    /// Returns nil unless the request names documents/content (so "tìm file video" stays a filename search).
    public nonisolated static func documentSearchTerm(_ raw: String) -> String? {
        let quotes = CharacterSet(charactersIn: "\"'“”‘’«»")
        var text = raw.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?.!")))

        let commands = [
            "tìm kiếm", "tim kiem", "tìm giúp tôi", "tìm cho tôi", "tìm giúp", "tìm", "tim", "liệt kê", "liet ke",
            "search for", "search", "find me", "find all", "find", "look for", "show me", "list",
        ]
        let intent: Set<String> = [
            "tài liệu", "tai lieu", "văn bản", "van ban", "hồ sơ", "ho so", "nội dung", "noi dung", "có nội dung",
            "có chứa", "chứa", "nào có", "nào chứa", "có liên quan đến", "có liên quan tới", "có liên quan với", "có liên quan",
            "liên quan đến", "liên quan tới", "liên quan với", "liên quan", "lien quan", "nói về", "đề cập đến", "đề cập",
            "nhắc đến", "nào nhắc đến", "document", "documents", "docs", "related to", "relating to", "that mention",
            "which mention", "mentioning", "mention", "about", "containing", "that contain", "contain",
        ]
        let fillers = intent.union([
            "tất cả", "tat ca", "các", "cac", "những", "nhung", "mọi", "nào", "file", "files", "tệp", "tep",
            "về", "đến", "tới", "của", "công ty", "cty", "tập đoàn", "doanh nghiệp", "all", "any", "company", "for", "of",
        ]).sorted { $0.count > $1.count }

        func dropLeading(_ phrases: [String]) -> String? {
            let lower = text.lowercased()
            for p in phrases where lower == p || lower.hasPrefix(p + " ") {
                text = String(text.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                return p
            }
            return nil
        }

        guard dropLeading(commands.sorted { $0.count > $1.count }) != nil else { return nil }
        var sawIntent = false
        while let f = dropLeading(fillers) {
            if intent.contains(f) { sawIntent = true }
        }
        let term = text.trimmingCharacters(in: quotes.union(.whitespaces))
        guard sawIntent, term.count >= 2 else { return nil }
        return term
    }

    public nonisolated func parseInstantViewAction(_ raw: String, entries: [FileEntry]) -> AIViewAction? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }

        // Sort commands
        if lower.contains("sắp xếp") || lower.hasPrefix("sort ") || lower == "sort" {
            let desc = lower.contains("giảm") || lower.contains("lớn nhất") || lower.contains("mới nhất") || lower.contains("desc") || lower.contains("largest") || lower.contains("newest")
            let order: SortOrder = desc ? .desc : .asc
            if lower.contains("dung lượng") || lower.contains("kích thước") || lower.contains("size") || lower.contains("lớn") {
                return .sort(.size, order)
            }
            if lower.contains("ngày") || lower.contains("thời gian") || lower.contains("date") || lower.contains("modified") || lower.contains("mới") {
                return .sort(.modified, order)
            }
            if lower.contains("loại") || lower.contains("đuôi") || lower.contains("kind") || lower.contains("type") {
                return .sort(.kind, order)
            }
            if lower.contains("tên") || lower.contains("name") {
                return .sort(.name, order)
            }
        }

        // Document search ("tìm tài liệu có liên quan công ty Hưng Long", "find documents about ...")
        if let term = Self.documentSearchTerm(raw) {
            return .searchContent(term)
        }

        // Recursive folder search commands ("find video files", "tìm phim", "list pdf", "search ...")
        for prefix in ["find ", "search ", "tìm kiếm ", "tim kiem ", "tìm ", "tim ", "liệt kê ", "liet ke ", "list ", "show all "] {
            if lower.hasPrefix(prefix) {
                let term = String(lower.dropFirst(prefix.count))
                    .replacingOccurrences(of: "all ", with: "")
                    .replacingOccurrences(of: "tất cả ", with: "")
                    .replacingOccurrences(of: "các ", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !term.isEmpty {
                    return .searchFolder(term)
                }
            }
        }

        // Filter commands
        for prefix in ["lọc ", "loc ", "filter ", "chỉ hiện ", "only show "] {
            if lower.hasPrefix(prefix) {
                let term = String(lower.dropFirst(prefix.count))
                    .replacingOccurrences(of: "file ", with: "")
                    .replacingOccurrences(of: "các ", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !term.isEmpty {
                    return .filter(term)
                }
            }
        }

        // Select commands
        for prefix in ["chọn ", "chon ", "select "] {
            if lower.hasPrefix(prefix) {
                let term = String(lower.dropFirst(prefix.count))
                    .replacingOccurrences(of: "tất cả ", with: "")
                    .replacingOccurrences(of: "all ", with: "")
                    .replacingOccurrences(of: "file ", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !term.isEmpty {
                    return .selectMatching(term)
                }
            }
        }

        // Preview command
        for prefix in ["xem trước ", "preview "] {
            if lower.hasPrefix(prefix) {
                let term = String(lower.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if let match = entries.first(where: { $0.nameLower.contains(term) }) {
                    return .previewFile(match.name)
                }
            }
        }

        return nil
    }

    private func describeViewAction(_ action: AIViewAction) -> String {
        switch action {
        case .filter(let term): return "Filtered folder by \"\(term)\""
        case .sort(let key, let order): return "Sorted by \(key.rawValue.capitalized) (\(order == .asc ? "Asc" : "Desc"))"
        case .selectMatching(let term): return "Selected items matching \"\(term)\""
        case .previewFile(let name): return "Opened Preview for \"\(name)\""
        case .searchFolder(let query): return "Searching folder & subfolders for \"\(query)\""
        case .searchContent(let query): return "Searching file names & document contents for \"\(query)\""
        }
    }

    private func looksLikeQuestion(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasSuffix("?") { return true }
        let questionMarkers = [
            "chứa gì", "là gì", "nội dung", "tóm tắt", "giải thích", "đọc giúp", "xem giúp",
            "what is", "what does", "summarize", "summary", "explain", "describe", "tell me about"
        ]
        let actionMarkers = [
            "đổi tên", "di chuyển", "sắp xếp", "phân loại", "gom", "xóa", "tạo thư mục", "gắn tag",
            "rename", "move", "organize", "sort into", "group into", "trash", "mkdir", "tag "
        ]
        if actionMarkers.contains(where: { lower.contains($0) }) { return false }
        return questionMarkers.contains(where: { lower.contains($0) })
    }

    public func summarizeFile(
        url: URL,
        question: String?,
        config: AIConfig,
        apiKey: String
    ) async throws -> String {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
        let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
        let ext = url.pathExtension.lowercased()
        let kind = classifyFile(isDir: isDir, extLower: ext)

        var textSnippet = ""
        var imageJPEG: Data? = nil

        if isDir {
            let children = (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.prefix(120) ?? []
            textSnippet = "Directory '\(url.lastPathComponent)' containing \(children.count) visible items:\n" + children.joined(separator: "\n")
        } else if kind == .image || ext == "pdf" {
            if config.provider == .gemini {
                imageJPEG = makeBoundedJPEG(url: url, maxPixels: 1024)
            }
            textSnippet = "File: \(url.lastPathComponent) (\(kind.label), \(formatSize(UInt64(max(0, values?.fileSize ?? 0)))))"
        } else if let handle = try? FileHandle(forReadingFrom: url),
                  let data = try? handle.read(upToCount: config.provider == .appleIntelligence ? 6_000 : 32_768) {
            try? handle.close()
            if !data.contains(0), let text = String(data: data, encoding: .utf8) {
                textSnippet = text
            } else {
                textSnippet = "Binary file: \(url.lastPathComponent) (\(kind.label), \(formatSize(UInt64(max(0, values?.fileSize ?? 0)))))"
            }
        }

        let systemPrompt = "You are MacExplorer Quick AI. Reply concisely in the user's language (Vietnamese or English) using short bullet points (3–6 bullets max). Focus on key facts, numbers, dates, or structure."
        let trimmedQuestion = question?.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = (trimmedQuestion.map { !$0.isEmpty } == true)
            ? "Question: \(trimmedQuestion ?? "")\n\nFile: \(url.lastPathComponent)\n\n\(textSnippet)"
            : "Summarize this file concisely:\nFile: \(url.lastPathComponent)\n\n\(textSnippet)"

        return try await callLLM(
            systemPrompt: systemPrompt,
            userPrompt: prompt,
            imageJPEGData: imageJPEG,
            jsonMode: false,
            config: config,
            apiKey: apiKey
        )
    }

    public struct AIPlanExecutionResult: Sendable {
        public let appliedCount: Int
        public let undoBatch: AIUndoBatch
        public let taggedOps: [(URL, FinderTag)]
        public let errorMessage: String?
    }

    public func executePlan(_ plan: AIFilePlan) -> AIPlanExecutionResult {
        let fm = FileManager.default
        var undoSteps: [AIUndoStep] = []
        var taggedOps: [(URL, FinderTag)] = []
        var applied = 0
        var errorMessage: String? = nil

        for op in plan.operations where op.enabled && op.isValid {
            do {
            switch op.kind {
            case .mkdir:
                let rel = op.destRel.isEmpty ? op.sourceRel : op.destRel
                guard let dirURL = AIPlanParser.safeResolve(relative: rel, inside: plan.baseDir) else { continue }
                if !fm.fileExists(atPath: dirURL.path) {
                    try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
                    undoSteps.append(.removeEmptyDir(dirURL))
                    applied += 1
                }

            case .copy:
                guard let srcURL = AIPlanParser.safeResolve(relative: op.sourceRel, inside: plan.baseDir),
                      let dstURL = AIPlanParser.safeResolve(relative: op.destRel, inside: plan.baseDir),
                      fm.fileExists(atPath: srcURL.path),
                      !fm.fileExists(atPath: dstURL.path) else { continue }
                let parent = dstURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: parent.path) {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                    undoSteps.append(.removeEmptyDir(parent))
                }
                try fm.copyItem(at: srcURL, to: dstURL)
                undoSteps.append(.trashCopied(dstURL))
                applied += 1

            case .rename, .move:
                guard let srcURL = AIPlanParser.safeResolve(relative: op.sourceRel, inside: plan.baseDir),
                      let dstURL = AIPlanParser.safeResolve(relative: op.destRel, inside: plan.baseDir),
                      fm.fileExists(atPath: srcURL.path) else { continue }
                let parent = dstURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: parent.path) {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                    undoSteps.append(.removeEmptyDir(parent))
                }
                guard !fm.fileExists(atPath: dstURL.path) else { continue }
                try fm.moveItem(at: srcURL, to: dstURL)
                undoSteps.append(.moveBack(from: dstURL, to: srcURL))
                applied += 1

            case .trash:
                guard let srcURL = AIPlanParser.safeResolve(relative: op.sourceRel, inside: plan.baseDir),
                      fm.fileExists(atPath: srcURL.path) else { continue }
                var trashedURL: NSURL?
                try fm.trashItem(at: srcURL, resultingItemURL: &trashedURL)
                if let finalTrash = trashedURL as URL? {
                    undoSteps.append(.moveBack(from: finalTrash, to: srcURL))
                }
                applied += 1

            case .tag:
                guard let srcURL = AIPlanParser.safeResolve(relative: op.sourceRel, inside: plan.baseDir),
                      let tName = op.tagName,
                      let tag = FinderTag.fromNativeTagNames([tName]),
                      fm.fileExists(atPath: srcURL.path) else { continue }
                try? (srcURL as NSURL).setResourceValue([tag.rawValue], forKey: .tagNamesKey)
                taggedOps.append((srcURL.standardizedFileURL, tag))
                applied += 1
            }
            } catch {
                errorMessage = error.localizedDescription
                break
            }
        }

        return AIPlanExecutionResult(
            appliedCount: applied,
            undoBatch: AIUndoBatch(summary: plan.summary, steps: undoSteps.reversed()),
            taggedOps: taggedOps,
            errorMessage: errorMessage
        )
    }

    public func undoBatch(_ batch: AIUndoBatch) throws -> Int {
        let fm = FileManager.default
        var undone = 0
        for step in batch.steps {
            switch step {
            case .moveBack(let from, let to):
                if fm.fileExists(atPath: from.path) && !fm.fileExists(atPath: to.path) {
                    // A merged Move may have removed the emptied source folder; recreate it first.
                    try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.moveItem(at: from, to: to)
                    undone += 1
                }
            case .removeEmptyDir(let dir):
                if let items = try? fm.contentsOfDirectory(atPath: dir.path), items.isEmpty {
                    try? fm.removeItem(at: dir)
                    undone += 1
                }
            case .trashCopied(let copiedURL):
                if fm.fileExists(atPath: copiedURL.path) {
                    try? fm.trashItem(at: copiedURL, resultingItemURL: nil)
                    undone += 1
                }
            }
        }
        return undone
    }

    // MARK: - HTTP Client (Gemini + Local OpenAI-Compatible)

    private func callLLM(
        systemPrompt: String,
        userPrompt: String,
        imageJPEGData: Data?,
        jsonMode: Bool,
        config: AIConfig,
        apiKey: String
    ) async throws -> String {
        switch config.provider {
        case .appleIntelligence:
            return try await callAppleIntelligence(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt
            )
        case .gemini:
            do {
                return try await callGemini(
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    imageJPEGData: imageJPEGData,
                    jsonMode: jsonMode,
                    model: config.geminiModel,
                    apiKey: apiKey
                )
            } catch let cloudErr {
                // Cloud -> Local automatic fallback (NEVER forwards Cloud API key to local endpoints)
                let locals = await discoverLocalModels()
                if let firstLocal = locals.first,
                   let fallback = try? await callLocalOpenAI(
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    endpoint: firstLocal.endpoint,
                    model: firstLocal.model
                   ) {
                    return fallback
                }
                if let appleFallback = try? await callAppleIntelligence(
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt
                ) {
                    return appleFallback
                }
                throw cloudErr
            }
        case .localOpenAI:
            return try await callLocalOpenAI(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                endpoint: config.localEndpoint,
                model: config.localModel
            )
        }
    }

    private func callAppleIntelligence(
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let model = SystemLanguageModel.default
            guard model.isAvailable else {
                throw "Apple Intelligence đang tắt hoặc chưa sẵn sàng trên Mac này. Bấm 'Settings' để chuyển sang Gemini API hoặc Local LLM."
            }
            let session = LanguageModelSession(instructions: systemPrompt)
            let cappedPrompt = String(userPrompt.prefix(6_500))
            let response = try await session.respond(to: cappedPrompt)
            return response.content
        }
        #endif
        throw "Apple Intelligence yêu cầu macOS 26+ trên Apple Silicon. Hãy chuyển sang Gemini hoặc Local LLM trong AI Settings."
    }

    private func callGemini(
        systemPrompt: String,
        userPrompt: String,
        imageJPEGData: Data?,
        jsonMode: Bool,
        model: String,
        apiKey: String
    ) async throws -> String {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw "Gemini API key not configured. Open AI Settings (gear icon) to save your key in macOS Keychain."
        }
        let safeModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(safeModel):generateContent") else {
            throw "Invalid Gemini model name"
        }

        var parts: [[String: Any]] = [["text": userPrompt]]
        if let jpeg = imageJPEGData {
            parts.append([
                "inlineData": [
                    "mimeType": "image/jpeg",
                    "data": jpeg.base64EncodedString(),
                ]
            ])
        }

        var genConfig: [String: Any] = ["temperature": 0.2]
        if jsonMode {
            genConfig["responseMimeType"] = "application/json"
        }

        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": genConfig,
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw "Gemini API error (\(http.statusCode)): \(msg.prefix(220))"
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let respParts = content["parts"] as? [[String: Any]],
              let text = respParts.compactMap({ $0["text"] as? String }).first else {
            throw "Empty response from Gemini API"
        }
        return text
    }

    private func callLocalOpenAI(
        systemPrompt: String,
        userPrompt: String,
        endpoint: String,
        model: String
    ) async throws -> String {
        guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw "Invalid Local LLM endpoint URL"
        }
        let body: [String: Any] = [
            "model": model,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt],
            ],
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw "Local LLM error (\(http.statusCode)): \(msg.prefix(220))"
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let text = message["content"] as? String else {
            throw "Empty response from Local LLM"
        }
        return text
    }

    private func makeBoundedJPEG(url: URL, maxPixels: Int) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImg)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78])
    }
}
