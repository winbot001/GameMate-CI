import Foundation

enum DeepSeekError: LocalizedError {
    case missingKey
    case unauthorized
    case badResponse(Int, String)
    case emptyReply
    case toolLoopExceeded

    /// 面向用户的一句话 + 对应动作，统一由 `UserFacingCopy` 收口。
    /// 不再把「模型返回 400：…」这种工程话直接抛给用户。
    var userFacing: UserFacingMessage {
        switch self {
        case .missingKey: return UserFacingCopy.missingKey()
        case .unauthorized: return UserFacingCopy.ai(status: 401)
        case .badResponse(let code, _): return UserFacingCopy.ai(status: code)
        case .emptyReply: return UserFacingCopy.emptyReply()
        case .toolLoopExceeded: return UserFacingCopy.tooManySteps()
        }
    }

    var recovery: UserFacingRecovery { userFacing.recovery }

    var errorDescription: String? {
        userFacing.text
    }
}

struct DeepSeekReply {
    struct ToolCall {
        let id: String
        let name: String
        let arguments: String
    }

    let text: String?
    let toolCalls: [ToolCall]
    /// 推理模型（如 DeepSeek 推理档）单独返回的思考流；只进可折叠的「思考过程」，绝不混进正文
    var reasoning: String? = nil
}

/// 设置页「测试连接」的探测结果
struct AIProbeResult {
    let latency: TimeInterval
    let reply: String
}

/// OpenAI 兼容的对话客户端：同一套流式/非流式逻辑服务 DeepSeek 与智谱 BigModel。
/// 提供商、Base URL、模型、Keychain 槽位全部来自 `AIChatConfig`。
enum DeepSeekService {
    /// 兼容旧代码保留；新代码用 `AIProvider.deepseek.defaultModel`
    static let modelName = AIProvider.deepseek.defaultModel

    static func complete(
        apiKey: String,
        messages: [[String: Any]],
        tools: [[String: Any]],
        config: AIChatConfig = .current,
        temperature: Double = 0.7,
        timeout: TimeInterval = 60
    ) async throws -> DeepSeekReply {
        guard !apiKey.isEmpty else { throw DeepSeekError.missingKey }
        guard let url = config.url else {
            throw DeepSeekError.badResponse(0, "接口地址无效")
        }

        let body = AIRequestBuilder.body(
            config: config,
            messages: messages,
            tools: tools,
            stream: false,
            temperature: temperature
        )

        let data: Data
        do {
            data = try await HTTP.postJSON(
                url,
                body: body,
                headers: ["Authorization": "Bearer \(apiKey)"],
                timeout: timeout
            )
        } catch let error as HTTPError {
            if case .badStatus(let code, _) = error, code == 401 || code == 403 {
                throw DeepSeekError.unauthorized
            }
            throw error
        }

        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              !choices.isEmpty,
              let message = choices.first?["message"] as? [String: Any] else {
            throw DeepSeekError.emptyReply
        }

        let rawText = (message["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (rawText?.isEmpty == false) ? rawText : nil
        let calls = toolCalls(from: message["tool_calls"])

        // 推理内容单独采集：它属于「思考过程」，不是给用户看的正文
        let rawReasoning = (message["reasoning_content"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let reasoning = (rawReasoning?.isEmpty == false) ? rawReasoning : nil

        return DeepSeekReply(text: text, toolCalls: calls, reasoning: reasoning)
    }

    /// 流式版本：每收到一段文字回调一次，结束时返回完整回复（含工具调用）。
    /// 这样长回答不用等十几秒才出现第一个字。
    @MainActor
    static func completeStreamed(
        apiKey: String,
        messages: [[String: Any]],
        tools: [[String: Any]],
        config: AIChatConfig = .current,
        temperature: Double = 0.7,
        timeout: TimeInterval = 90,
        onDelta: @MainActor (String) -> Void
    ) async throws -> DeepSeekReply {
        guard !apiKey.isEmpty else { throw DeepSeekError.missingKey }
        guard let url = config.url else {
            throw DeepSeekError.badResponse(0, "接口地址无效")
        }

        let body = AIRequestBuilder.body(
            config: config,
            messages: messages,
            tools: tools,
            stream: true,
            temperature: temperature
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw DeepSeekError.unauthorized }
        if status >= 400 {
            // 尽量把响应体读出来：智谱 400 会直接点名字段，比「流式请求失败」好查得多
            var buffer = Data()
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count >= 4096 { break }
            }
            let message = serverMessage(from: buffer) ?? "流式请求失败"
            AppLog.error("\(config.provider.title) 流式 \(status)：\(message)")
            throw DeepSeekError.badResponse(status, message)
        }

        var accumulator = AISSEAccumulator()
        for try await line in bytes.lines {
            let delta = accumulator.consume(line: line)
            if !delta.isEmpty { onDelta(delta) }
            if accumulator.sawDone { break }
        }
        return accumulator.reply
    }

    /// 设置页的「测试连接」：极简 `max_tokens: 8` 探测，返回延迟与回复
    static func probe(
        provider: AIProvider,
        model: String?,
        apiKey: String,
        timeout: TimeInterval = 20
    ) async throws -> AIProbeResult {
        guard !apiKey.isEmpty else { throw DeepSeekError.missingKey }
        let config = AIChatConfig(provider: provider, model: model)
        guard let url = config.url else {
            throw DeepSeekError.badResponse(0, "接口地址无效")
        }

        let body = AIRequestBuilder.body(
            config: config,
            messages: [["role": "user", "content": "只回复两个字：可用"]],
            tools: [],
            stream: false,
            temperature: 0.1,
            maxTokens: 8
        )

        let startedAt = Date()
        let data: Data
        do {
            data = try await HTTP.postJSON(
                url,
                body: body,
                headers: ["Authorization": "Bearer \(apiKey)"],
                timeout: timeout
            )
        } catch let error as HTTPError {
            if case .badStatus(let code, _) = error, code == 401 || code == 403 {
                throw DeepSeekError.unauthorized
            }
            throw error
        }
        let latency = Date().timeIntervalSince(startedAt)

        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw DeepSeekError.emptyReply
        }
        let reply = (message["content"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AIProbeResult(latency: latency, reply: reply.isEmpty ? "已连接" : reply)
    }

    /// 设置页「测试连接」的友好报错
    static func friendlyMessage(for error: Error, provider: AIProvider, model: String? = nil) -> String {
        if let deepSeek = error as? DeepSeekError {
            switch deepSeek {
            case .missingKey:
                return "还没有配置 \(provider.title) API Key"
            case .unauthorized:
                return "\(provider.title) API Key 无效或已过期，去控制台确认后重填"
            case .badResponse(let code, let message):
                return friendlyMessage(provider: provider, status: code, message: message, model: model)
            case .emptyReply:
                return "\(provider.title) 没有返回内容，确认模型名 \(model ?? "") 后重试"
            case .toolLoopExceeded:
                return deepSeek.errorDescription ?? "工具调用次数过多"
            }
        }
        if let http = error as? HTTPError, case .badStatus(let code, let message) = http {
            return friendlyMessage(provider: provider, status: code, message: message, model: model)
        }
        return FriendlyError.text(error)
    }

    private static func friendlyMessage(
        provider: AIProvider,
        status: Int,
        message: String?,
        model: String?
    ) -> String {
        switch status {
        case 400:
            return "请求参数被拒绝：\(message ?? "检查模型名与参数")"
        case 401, 403:
            return "\(provider.title) API Key 无效或已过期，去控制台确认后重填"
        case 402:
            return "\(provider.title) 账户余额/额度不足，免费额度可能已用完"
        case 404:
            let name = (model ?? "").isEmpty ? "该模型" : model!
            return "模型名不存在：\(name)，换个模型 ID 再试"
        case 429:
            return "\(provider.title) 额度或频率受限，稍后再试"
        default:
            if status >= 500 {
                return "\(provider.title) 服务暂时不可用（\(status)），稍后再试"
            }
            if let message, !message.isEmpty {
                return "\(provider.title) 返回 \(status)：\(message)"
            }
            return "\(provider.title) 请求失败（\(status)），稍后再试"
        }
    }

    private static func toolCalls(from raw: Any?) -> [DeepSeekReply.ToolCall] {
        guard let rawCalls = raw as? [[String: Any]] else { return [] }
        return rawCalls.compactMap { call in
            guard let function = call["function"] as? [String: Any],
                  let name = function["name"] as? String,
                  !name.isEmpty else { return nil }
            let arguments: String
            if let string = function["arguments"] as? String {
                arguments = string.isEmpty ? "{}" : string
            } else if let object = function["arguments"] as? [String: Any],
                      let data = try? JSONSerialization.data(withJSONObject: object),
                      let encoded = String(data: data, encoding: .utf8) {
                arguments = encoded
            } else {
                arguments = "{}"
            }
            let id = (call["id"] as? String) ?? "call_\(name)"
            return DeepSeekReply.ToolCall(id: id, name: name, arguments: arguments)
        }
    }

    /// 从错误响应体里抠出服务端说明
    private static func serverMessage(from data: Data) -> String? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        if let error = root["error"] as? [String: Any] {
            if let message = error["message"] as? String { return message }
            if let code = error["code"] as? String { return code }
        }
        if let error = root["error"] as? String { return error }
        if let message = root["message"] as? String { return message }
        return nil
    }
}
