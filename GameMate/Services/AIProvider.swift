import Foundation

/// 模型提供商。老用户升级后默认仍是 DeepSeek，配置与 Key 都不动也能继续用。
///
/// 目前两家都是 OpenAI 兼容协议：
/// - DeepSeek：`https://api.deepseek.com/chat/completions`
/// - 智谱 BigModel：`https://open.bigmodel.cn/api/paas/v4/chat/completions`
///   （Base 自带 `/v4`，拼地址时只把末尾斜杠归一化，绝不重复或丢掉 `/v4`）
enum AIProvider: String, Codable, CaseIterable, Identifiable {
    case deepseek
    case zhipu

    var id: String { rawValue }

    /// 老用户的默认提供商：升级后即使 UserDefaults 里没有新键也走 DeepSeek
    static let defaultProvider: AIProvider = .deepseek

    /// 从 UserDefaults 里存的原始值解析；缺失/非法一律回退 DeepSeek
    static func provider(from raw: String?) -> AIProvider {
        guard let raw, let provider = AIProvider(rawValue: raw) else { return .deepseek }
        return provider
    }

    var title: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .zhipu: return "智谱 BigModel（免费）"
        }
    }

    /// 分段选择器上的文字
    var segmentTitle: String { title }

    /// 控制台/厂商简称，用于提示文案
    var consoleTitle: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .zhipu: return "智谱 BigModel"
        }
    }

    /// 官方 API Base，不带结尾斜杠
    var baseURLString: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        }
    }

    var baseURL: URL? { URL(string: baseURLString) }

    /// OpenAI 兼容的对话补全地址
    var chatCompletionsURL: URL? {
        Self.join(base: baseURLString, path: "chat/completions")
    }

    /// 拼接 Base + 路径：两端斜杠都归一化，避免 `//chat/completions` 或丢掉 `/v4`
    static func join(base: String, path: String) -> URL? {
        var normalizedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while normalizedBase.hasSuffix("/") { normalizedBase.removeLast() }

        var normalizedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while normalizedPath.hasPrefix("/") { normalizedPath.removeFirst() }

        guard !normalizedBase.isEmpty, !normalizedPath.isEmpty else { return nil }
        return URL(string: normalizedBase + "/" + normalizedPath)
    }

    /// API Key 的 Keychain 槽位。两家各自独立，切换提供商绝不会覆盖彼此的 Key。
    /// 注意：DeepSeek 的槽位保持 `deepseek.apiKey` 不变，老用户升级后无需重填。
    var keychainKey: String {
        switch self {
        case .deepseek: return "deepseek.apiKey"
        case .zhipu: return "zhipu.apiKey"
        }
    }

    /// 去控制台申请 Key 的地址
    var consoleURL: URL? {
        URL(string: consoleURLString)
    }

    var consoleURLString: String {
        switch self {
        case .deepseek: return "https://platform.deepseek.com/api_keys"
        case .zhipu: return "https://bigmodel.cn/usercenter/apikeys"
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .deepseek: return "sk-..."
        case .zhipu: return "智谱 API Key"
        }
    }

    /// 内置预设模型
    var presetModels: [String] {
        switch self {
        case .deepseek:
            // deepseek-flash 是当前默认路由；deepseek-chat / deepseek-reasoner 是官方标准名
            return ["deepseek-chat", "deepseek-reasoner", "deepseek-flash"]
        case .zhipu:
            return ["glm-4-flash", "glm-4-flash-250414", "glm-4.5-flash", "glm-4-air"]
        }
    }

    /// 默认模型：智谱走免费档 glm-4-flash；DeepSeek 走官方标准 chat
    var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .zhipu: return "glm-4-flash"
        }
    }

    /// 只有智谱需要支持「官方出了新免费模型，用户自己填模型 ID」
    var allowsCustomModel: Bool { self == .zhipu }

    /// 去空白；空值回退默认模型，保证请求体里永远有合法 model
    func resolveModel(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultModel : trimmed
    }
}

/// 提供商相关配置在 UserDefaults 里的键。
/// 只存「选哪家 + 用哪个模型」这种非敏感信息，Key 一律走 Keychain。
enum AIProviderKeys {
    static let provider = "gm.aiProvider.v1"
    static let deepseekModel = "gm.deepseekModel.v1"
    static let zhipuModel = "gm.zhipuModel.v1"
}

/// 一次请求要用到的提供商 + 模型快照。
/// 在一轮对话开始时取一次，工具调用多轮之间不会因为用户在设置里切了提供商而串台。
struct AIChatConfig: Equatable {
    let provider: AIProvider
    let model: String

    init(provider: AIProvider, model: String? = nil) {
        self.provider = provider
        self.model = provider.resolveModel(model)
    }

    /// 读取当前激活配置（UserDefaults 只存提供商与模型名）
    static var current: AIChatConfig {
        let provider = AIProvider.provider(from: UserDefaults.standard.string(forKey: AIProviderKeys.provider))
        return config(for: provider)
    }

    /// 指定提供商的配置：读它自己的模型槽位，换模型重答时不会串到别家的模型名
    static func config(for provider: AIProvider) -> AIChatConfig {
        let defaults = UserDefaults.standard
        let rawModel: String?
        switch provider {
        case .deepseek:
            rawModel = defaults.string(forKey: AIProviderKeys.deepseekModel)
        case .zhipu:
            rawModel = defaults.string(forKey: AIProviderKeys.zhipuModel)
        }
        return AIChatConfig(provider: provider, model: rawModel)
    }

    var url: URL? { provider.chatCompletionsURL }
    var keychainKey: String { provider.keychainKey }

    /// 仅调试用：CI 构建没有签名，Keychain 写入会失败，
    /// 通过 SIMCTL_CHILD_* 注入的 Key 同时留在内存里兜底。
    private static var injectedKeys: [AIProvider: String] = [:]

    static func inject(_ key: String, for provider: AIProvider) {
        injectedKeys[provider] = key
    }

    /// 当前提供商的 Key：优先用注入值，其次读它自己的 Keychain 槽位
    static func apiKey(for provider: AIProvider) -> String? {
        if let injected = injectedKeys[provider], !injected.isEmpty { return injected }
        return KeychainStore.read(provider.keychainKey)
    }

    var apiKey: String? { Self.apiKey(for: provider) }
}

/// 按提供商拼 OpenAI 兼容请求体。
///
/// 两家的协议大体一致，但差异必须在这里处理掉，否则智谱会直接 400：
/// - 空的 `tool_calls` / `tools` 数组不能发；`tool_choice` 只在有工具时出现；
/// - 历史消息里可能混入别家私有字段（如 `reasoning_content`、`prefix`），统一剔除；
/// - assistant 带 `tool_calls` 且没有正文时，智谱用空字符串、DeepSeek 保持原来的 null；
/// - 只发送协议内允许的 message 字段。
enum AIRequestBuilder {
    /// OpenAI 兼容协议允许出现在 message 里的字段
    private static let allowedMessageKeys: Set<String> = [
        "role", "content", "tool_calls", "tool_call_id", "name"
    ]

    static func body(
        config: AIChatConfig,
        messages: [[String: Any]],
        tools: [[String: Any]] = [],
        stream: Bool,
        temperature: Double = 0.7,
        maxTokens: Int? = nil
    ) -> [String: Any] {
        var body: [String: Any] = [
            "model": config.model,
            "messages": sanitizedMessages(messages, provider: config.provider),
            "stream": stream,
            "temperature": temperature
        ]

        let validTools = tools.filter { tool in
            guard let function = tool["function"] as? [String: Any],
                  let name = function["name"] as? String else { return false }
            return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if !validTools.isEmpty {
            body["tools"] = validTools
            body["tool_choice"] = "auto"
        }

        if let maxTokens {
            body["max_tokens"] = maxTokens
        }
        return body
    }

    /// 清理历史消息：剔除别家私有字段、空工具调用、孤立工具结果
    static func sanitizedMessages(_ messages: [[String: Any]], provider: AIProvider) -> [[String: Any]] {
        var cleaned: [[String: Any]] = []

        for message in messages {
            var clean: [String: Any] = [:]
            for (key, value) in message where allowedMessageKeys.contains(key) {
                clean[key] = value
            }

            let role = (clean["role"] as? String) ?? ""

            // 工具调用分片合并后若一个有效调用都没有，就别发这个空数组
            if var calls = clean["tool_calls"] as? [[String: Any]] {
                calls = calls.filter { call in
                    guard let function = call["function"] as? [String: Any],
                          let name = function["name"] as? String else { return false }
                    return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                if calls.isEmpty {
                    clean.removeValue(forKey: "tool_calls")
                } else {
                    clean["tool_calls"] = calls
                }
            } else if clean["tool_calls"] is NSNull {
                clean.removeValue(forKey: "tool_calls")
            }

            if role == "assistant" {
                let text = (clean["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let hasToolCalls = (clean["tool_calls"] as? [[String: Any]])?.isEmpty == false
                if text.isEmpty && !hasToolCalls {
                    // 既没正文也没工具调用的空 assistant 消息没有任何信息量
                    continue
                }
                if text.isEmpty {
                    // 智谱对 content: null 更挑剔，统一给空字符串；DeepSeek 保持旧行为
                    clean["content"] = provider == .zhipu ? "" : NSNull()
                }
            }

            if role == "tool" {
                // 工具结果必须带 tool_call_id，内容统一成字符串
                guard let callID = clean["tool_call_id"] as? String, !callID.isEmpty else { continue }
                if clean["content"] == nil || clean["content"] is NSNull {
                    clean["content"] = ""
                }
            }

            if !role.isEmpty {
                cleaned.append(clean)
            }
        }

        return cleaned
    }
}

/// 流式 SSE 累加器：把逐行 chunk 还原成完整正文 + 工具调用。
///
/// 智谱/DeepSeek 的兼容实现里这些情况都会出现，必须容错：
/// - `delta.content` 是空字符串、null，甚至是内容数组；
/// - `choices` 为空 / 缺失（例如最后一个只带 `usage` 的块）；
/// - `delta.tool_calls` 分片：可能没有 `index`、arguments 分多次到达、arguments 是对象。
struct AISSEAccumulator {
    private(set) var text = ""
    /// 推理模型的思考流；只用于折叠展示，绝不拼进正文
    private(set) var reasoning = ""
    private(set) var sawDone = false
    private var buffers: [Int: [String: String]] = [:]
    private var lastIndex: Int?

    init() {}

    /// 消费一行 SSE 文本，返回本次新增的正文（没有正文返回空串）
    @discardableResult
    mutating func consume(line: String) -> String {
        var raw = line
        if raw.hasSuffix("\r") { raw.removeLast() }
        guard raw.hasPrefix("data:") else { return "" }

        var payload = String(raw.dropFirst(5))
        if payload.hasPrefix(" ") { payload.removeFirst() }
        payload = payload.trimmingCharacters(in: .whitespaces)
        if payload.isEmpty { return "" }
        if payload == "[DONE]" {
            sawDone = true
            return ""
        }

        guard let data = payload.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ""
        }
        return consume(json: json)
    }

    /// 消费一个已经解析好的 chunk
    @discardableResult
    mutating func consume(json: [String: Any]) -> String {
        // 只带 usage 的尾块没有 choices，直接忽略
        guard let choices = json["choices"] as? [[String: Any]],
              let choice = choices.first else { return "" }

        guard let delta = (choice["delta"] as? [String: Any]) ?? (choice["message"] as? [String: Any]) else {
            return ""
        }

        var added = ""
        if let content = Self.contentString(delta["content"]), !content.isEmpty {
            text += content
            added = content
        }

        // reasoning_content 单独收着：界面上放进可折叠的「思考过程」，
        // 任何时候都不能拼进正文，也不能喂回下一轮请求。
        if let thinking = Self.contentString(delta["reasoning_content"]), !thinking.isEmpty {
            reasoning += thinking
        }

        if let calls = delta["tool_calls"] as? [[String: Any]], !calls.isEmpty {
            absorb(calls)
        }
        return added
    }

    /// 拼好的完整回复
    var reply: DeepSeekReply {
        let calls: [DeepSeekReply.ToolCall] = buffers.keys.sorted().compactMap { index in
            guard let buffer = buffers[index],
                  let name = buffer["name"],
                  !name.isEmpty else { return nil }
            let arguments = buffer["arguments"].flatMap { $0.isEmpty ? nil : $0 } ?? "{}"
            return DeepSeekReply.ToolCall(
                id: buffer["id"] ?? "call_\(index)",
                name: name,
                arguments: arguments
            )
        }
        return DeepSeekReply(
            text: text.isEmpty ? nil : text,
            toolCalls: calls,
            reasoning: reasoning.isEmpty ? nil : reasoning
        )
    }

    /// 把分片塞进对应下标的缓冲区
    private mutating func absorb(_ calls: [[String: Any]]) {
        for call in calls {
            let rawID = (call["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let function = call["function"] as? [String: Any]
            let rawName = (function?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let argumentFragment = Self.argumentsString(function?["arguments"])

            let index: Int
            if let rawIndex = call["index"] as? Int {
                index = rawIndex
            } else if !rawID.isEmpty || !rawName.isEmpty {
                // 新起的工具调用却没有 index：先看 id 是不是已出现过
                if !rawID.isEmpty, let known = buffers.first(where: { $0.value["id"] == rawID })?.key {
                    index = known
                } else {
                    index = (buffers.keys.max() ?? -1) + 1
                }
            } else {
                // 续传分片没有 index：接着上一个调用拼
                index = lastIndex ?? buffers.keys.max() ?? 0
            }
            lastIndex = index

            var buffer = buffers[index] ?? [:]
            if !rawID.isEmpty { buffer["id"] = rawID }
            if !rawName.isEmpty { buffer["name"] = rawName }
            if let argumentFragment, !argumentFragment.isEmpty {
                buffer["arguments"] = (buffer["arguments"] ?? "") + argumentFragment
            }
            buffers[index] = buffer
        }
    }

    /// content 可能是字符串，也可能是 [{type:text,text:...}] 数组
    private static func contentString(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        guard let parts = value as? [[String: Any]] else { return nil }
        let joined = parts.compactMap { $0["text"] as? String }.joined()
        return joined.isEmpty ? nil : joined
    }

    /// arguments 可能是字符串，也可能直接是对象
    private static func argumentsString(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        guard let object = value as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: object) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}