import Foundation
import Observation

enum TranslationError: LocalizedError {
    case emptyInput
    case noKey

    var errorDescription: String? {
        switch self {
        case .emptyInput: return "没有可翻译的内容"
        case .noKey: return "需要先在设置里填 \(AIChatConfig.current.provider.title) Key"
        }
    }
}

@MainActor
enum TranslationService {
    /// 只翻译，不带工具；语气要求直译，避免模型自由发挥
    static func translateToChinese(_ text: String) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslationError.emptyInput }
        let config = AIChatConfig.current
        guard let apiKey = config.apiKey else { throw TranslationError.noKey }

        let messages: [[String: Any]] = [
            [
                "role": "system",
                "content": "你是翻译。把用户给的内容翻译成简体中文，保留专有名词原文（如 GPT-6、CUDA 不必翻）。只输出译文，不要解释、不要加引号、不要 Markdown。"
            ],
            ["role": "user", "content": trimmed]
        ]

        let reply = try await DeepSeekService.complete(
            apiKey: apiKey,
            messages: messages,
            tools: [],
            config: config
        )
        guard let text = reply.text, !text.isEmpty else {
            throw TranslationError.emptyInput
        }
        return text
    }
}

@MainActor
@Observable
final class TranslationStore {
    private(set) var cache: [String: String] = [:]
    private(set) var inFlight: Set<String> = []
    private(set) var failed: Set<String> = []

    func translation(for id: String) -> String? {
        cache[id]
    }

    func isTranslating(_ id: String) -> Bool {
        inFlight.contains(id)
    }

    func didFail(_ id: String) -> Bool {
        failed.contains(id)
    }

    /// 已经译过就直接返回，否则请求一次并缓存
    func translate(_ item: NewsItem) async {
        guard cache[item.id] == nil, !inFlight.contains(item.id) else { return }
        inFlight.insert(item.id)
        failed.remove(item.id)
        defer { inFlight.remove(item.id) }

        let source = [item.title, item.summary]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        do {
            cache[item.id] = try await TranslationService.translateToChinese(source)
        } catch {
            // 失败要留痕迹，否则按钮转一圈又变回去，看起来像坏了
            failed.insert(item.id)
        }
    }
}