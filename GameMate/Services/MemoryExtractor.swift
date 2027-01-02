import Foundation

/// 轻量异步记忆提炼：长对话结束或写完日记后，后台静默提取 1 条值得记住的新变化，
/// 写进对应层并留一条可撤销收据。失败/无 Key/太频繁都静默跳过。
@MainActor
enum MemoryExtractor {
    private static var lastRunAt: Date = .distantPast
    /// 两次提炼的最小间隔：3 分钟防抖，既不会每轮都打模型，也不会错过刚聊出的偏好
    private static let minimumInterval: TimeInterval = 3 * 60
    /// 一次提炼最多花多久
    private static let timeout: TimeInterval = 20
    /// 至少聊满 2 轮（4 条消息）且有信息量才提炼
    private static let minimumMessages = 4
    /// 内容太短（寒暄）不值得提炼
    private static let minimumCharacters = 60

    struct Draft: Codable, Hashable {
        var layer: String
        var text: String
        var kind: String?
        /// 仅偏好层使用：稳定主题键（`preference.<英文小写 slug>`），同一主题覆盖旧说法。
        var key: String?
    }

    /// 对话结束后调用（已自带节流）。不阻塞主流程。
    static func afterConversation() {
        // 统一读当前激活的提供商：提供商、模型、Keychain 槽位保持一致
        let config = AIChatConfig.current
        let apiKey = config.apiKey

        guard let conversationID = ConversationStore.shared.currentID else { return }
        // 事项的局部记忆和本机进度不能再被提炼成全局偏好或未完成承诺。
        let recent = ConversationStore.shared.messages(for: conversationID).suffix(8).filter {
            !$0.isWorkReceipt && $0.workSource?.topic == nil
        }

        // 未闭环话题：只从用户自己说的话里抽，避免把鲸的客套当承诺。
        // 强规则不依赖 Key；弱候选没 Key 时自动跳过。短对话也抽。
        let userText = recent
            .filter { $0.role == .user }
            .map(\.text)
            .joined(separator: "\n")
        ingestOpenLoops(
            text: userText,
            source: .conversation,
            config: apiKey == nil ? nil : config,
            apiKey: apiKey
        )

        // 记忆提炼仍要求至少两轮、内容有信息量
        guard recent.count >= minimumMessages else { return }
        let joined = recent
            .map { "\($0.role == .user ? "用户" : "鲸")：\($0.text)" }
            .joined(separator: "\n")
        guard joined.count > minimumCharacters else { return }

        guard let apiKey, !apiKey.isEmpty, shouldRun() else { return }
        run(config: config, apiKey: apiKey, source: "对话", content: joined)
    }

    /// 写完日记后调用（同样节流）。
    static func afterDiary(_ entry: DiaryEntry) {
        guard entry.workLink == nil else { return }
        let config = AIChatConfig.current
        let apiKey = config.apiKey

        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        // 日记不进对话也可能有承诺/没做完的事；短日记也可以抽，记忆提炼仍要求 30 字以上
        ingestOpenLoops(
            text: String(text.prefix(1200)),
            source: .diary,
            config: apiKey == nil ? nil : config,
            apiKey: apiKey
        )

        guard text.count > 30, let apiKey, !apiKey.isEmpty, shouldRun() else { return }
        run(config: config, apiKey: apiKey, source: "日记", content: String(text.prefix(1200)))
    }

    /// 规则强信号直接建条；「想 / 希望」这类弱信号由 OpenLoopStore 再问一次轻量模型。
    private static func ingestOpenLoops(
        text: String,
        source: OpenLoop.Source,
        config: AIChatConfig?,
        apiKey: String?
    ) {
        guard text.count >= 5 else { return }
        Task { @MainActor in
            await OpenLoopStore.shared.ingest(
                text,
                source: source,
                config: config,
                apiKey: apiKey
            )
        }
    }

    private static func shouldRun() -> Bool {
        guard Date().timeIntervalSince(lastRunAt) > minimumInterval else { return false }
        return true
    }

    private static func run(
        config: AIChatConfig,
        apiKey: String,
        source: String,
        content: String
    ) {
        lastRunAt = Date()
        Task { @MainActor in
            do {
                let draft = try await extract(config: config, apiKey: apiKey, source: source, content: content)
                guard let draft, !draft.text.isEmpty else { return }
                persist(draft)
            } catch {
                // 静默失败：记忆提炼是锦上添花，不该打扰用户
                AppLog.error("记忆提炼跳过：\(error.localizedDescription)")
            }
        }
    }

    private static func extract(
        config: AIChatConfig,
        apiKey: String,
        source: String,
        content: String
    ) async throws -> Draft? {
        let facts = MemoryHub.shared.memoryFacts()
        let existing = facts
            .map(\.text)
            .prefix(20)
            .joined(separator: "；")
        let preferenceKeys = facts
            .filter { $0.kind == .preference }
            .compactMap { validatedPreferenceKey($0.key) }

        let system = systemPrompt(existingPreferenceKeys: preferenceKeys)
        let user = """
        来源：\(source)
        已知记忆：\(existing.isEmpty ? "（空）" : existing)

        今天的内容：
        \(content)
        """

        let reply = try await DeepSeekService.complete(
            apiKey: apiKey,
            messages: [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ],
            tools: [],
            config: config,
            temperature: 0.2,
            timeout: timeout
        )

        guard let text = reply.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        guard let data = jsonSlice(from: text).data(using: .utf8),
              let draft = try? JSONDecoder().decode(Draft.self, from: data) else {
            return nil
        }
        guard !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return draft
    }

    /// 模型偶尔会带 Markdown 代码块，截出第一个 {…}
    private static func jsonSlice(from text: String) -> String {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end else { return text }
        return String(text[start...end])
    }

    /// 提炼提示词是纯函数，单测可以直接检查已有偏好 key 是否带上。
    static func systemPrompt(existingPreferenceKeys: [String]) -> String {
        var seen: [String] = []
        for key in existingPreferenceKeys where !seen.contains(key) {
            seen.append(key)
        }
        let keys = seen.prefix(30).joined(separator: "、")
        return """
        你是「鲸」的记忆提炼器。读一段用户今天的内容，只挑 1 条值得长期记住的新变化。
        输出严格 JSON：{"layer":"longTerm|recentFocus|patterns","kind":"preference|person|event","key":"","text":"一句话，20 字以内"}
        规则：稳定的偏好/称呼/长期习惯 → longTerm；最近在忙/在担心的事 → recentFocus；反复出现的行为规律 → patterns。
        当 kind 是 preference 时，key 输出稳定的主题键 preference.<英文小写 slug>（只能用小写字母、数字、点、下划线、连字符，最长 48 字符）；同一主题必须沿用同一个键，能对上下面已有 key 就直接复用。
        其它 kind 的 key 输出空字符串。
        已有偏好 key：\(keys.isEmpty ? "（暂无）" : keys)
        没有值得记的就输出 {"layer":"","kind":"","key":"","text":""}。不要解释，不要 Markdown。
        """
    }

    /// 只接受稳定的偏好主题键：`preference.` 前缀 + 1…48 位小写 slug。
    /// 缺失或非法返回 nil，退化为「不按 key 合并」，避免误合并。
    static func validatedPreferenceKey(_ key: String?) -> String? {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines),
              key.hasPrefix("preference."),
              key.range(of: "^[a-z0-9._-]{1,48}$", options: .regularExpression) != nil
        else { return nil }
        return key
    }

    private static func persist(_ draft: Draft) {
        let hub = MemoryHub.shared
        let before = Set(AssistantMemory.load().map(\.id))
        guard write(draft, to: hub) != nil else { return }
        let after = AssistantMemory.load()
        guard let added = after.first(where: { !before.contains($0.id) }) else { return }

        ActionReceiptStore.shared.record(
            action: "memory.add",
            target: added.text,
            summary: "记住：\(added.text)",
            payload: .removeMemory(added.id)
        )
    }

    /// 落库并返回写入的事实；key 只在偏好层且通过校验时生效。
    /// 拆出来是为了让单测用临时 `MemoryHub` 验证覆盖行为，不碰全局存储。
    @discardableResult
    static func write(
        _ draft: Draft,
        to hub: MemoryHub,
        now: Date = Date()
    ) -> MemoryFact? {
        let layer: MemoryFact.Layer = {
            switch draft.layer {
            case "recentFocus": return .recent
            case "patterns": return .pattern
            default: return .profile
            }
        }()
        let kind: AssistantMemoryFact.Kind = {
            switch draft.kind ?? "" {
            case "preference": return .preference
            case "person": return .person
            default: return .event
            }
        }()
        let key = kind == .preference ? validatedPreferenceKey(draft.key) : nil
        return hub.remember(draft.text, layer: layer, source: "extractor", key: key, kind: kind, now: now)
    }
}
