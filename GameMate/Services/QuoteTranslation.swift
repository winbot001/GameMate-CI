import Foundation

/// 古文白话译文：优先读本地缓存，没有时请当前模型提供商翻一次并缓存下来
@MainActor
enum QuoteTranslation {
    private static var cache: [String: String]?

    static var hasKey: Bool {
        AIChatConfig.current.apiKey != nil
    }

    static func cached(_ text: String) -> String? {
        load()[text]
    }

    static func translate(_ text: String) async throws -> String {
        let config = AIChatConfig.current
        guard let key = config.apiKey else {
            throw DeepSeekError.missingKey
        }

        let messages: [[String: Any]] = [
            [
                "role": "system",
                "content": "你是古文讲解助手。把用户给的文言文翻译成通顺的现代汉语，保持段落顺序；译文长度约为原文的一半到一倍。只输出译文，不要解释，不要加引号。"
            ],
            ["role": "user", "content": text]
        ]

        let reply = try await DeepSeekService.completeStreamed(
            apiKey: key,
            messages: messages,
            tools: [],
            config: config,
            timeout: 25,
            onDelta: { _ in }
        )

        let trimmed = (reply.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DeepSeekError.emptyReply }

        store(text, trimmed)
        return trimmed
    }

    private static func store(_ text: String, _ translation: String) {
        var all = load()
        all[text] = translation
        cache = all
        if let data = try? JSONEncoder().encode(all) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private static func load() -> [String: String] {
        if let cache { return cache }
        let decoded = (try? Data(contentsOf: fileURL))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        cache = decoded
        return decoded
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("quote_translations.json")
    }
}
