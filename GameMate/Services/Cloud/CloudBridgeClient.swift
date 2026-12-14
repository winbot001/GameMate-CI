import Foundation

/// 云端网关的 HTTP 客户端。
///
/// 三条硬约束：
/// * **只走 Pinning 过的 `URLSession`**：每条连接都由 `PinnedHTTPSessionDelegate` 把关，
///   证书指纹或 host 对不上直接拒绝，不降级、不重试明文；
/// * **Token 只出现在请求头里**：不进 URL（会被日志/代理记下来）、不进错误文案；
/// * **失败一律翻成人话**：`CloudBridgeError.userFacingMessage`，界面层不自己拼错误串。
final class CloudBridgeClient: @unchecked Sendable {
    let endpoint: CloudBridgeEndpoint

    private let session: URLSession
    private let pinningDelegate: PinnedHTTPSessionDelegate
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    /// 单个请求的默认超时（健康检查、任务轮询都是短请求）
    static let requestTimeout: TimeInterval = 30
    /// 对话 / 备份这类长请求的资源上限
    static let resourceTimeout: TimeInterval = 200

    init(endpoint: CloudBridgeEndpoint, configuration: URLSessionConfiguration = .ephemeral) {
        self.endpoint = endpoint
        self.pinningDelegate = PinnedHTTPSessionDelegate(
            expectedHost: endpoint.host,
            expectedSHA256: endpoint.certificateSHA256
        )
        let config = configuration
        config.timeoutIntervalForRequest = Self.requestTimeout
        config.timeoutIntervalForResource = Self.resourceTimeout
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        self.session = URLSession(configuration: config, delegate: pinningDelegate, delegateQueue: nil)
        self.decoder = CloudCoding.makeDecoder()
        self.encoder = CloudCoding.makeEncoder()
    }

    deinit {
        session.invalidateAndCancel()
    }

    // MARK: - 接口

    /// `GET /v1/health`：连上了还要知道多快、后端是哪条路。
    func probeHealth() async throws -> CloudHealthProbe {
        let started = Date()
        let request = try makeRequest("GET", "/v1/health")
        let (data, response) = try await perform(request)
        let elapsed = Int((Date().timeIntervalSince(started) * 1000).rounded())
        try Self.validateStatus(response, data: data)
        let health = try decode(CloudHealth.self, from: data)
        if health.service.isEmpty && health.version.isEmpty {
            throw CloudBridgeError.malformedReply
        }
        return CloudHealthProbe(health: health, latencyMilliseconds: max(0, elapsed))
    }

    /// `POST /v1/chat`（非流式）：一次拿完整回复。
    func chat(_ messages: [CloudChatMessage]) async throws -> String {
        let payload: [String: Any] = ["messages": try encodeMessages(messages), "stream": false]
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        var request = try makeRequest("POST", "/v1/chat", body: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await perform(request)
        try Self.validateStatus(response, data: data)
        let reply = try decode(CloudChatReply.self, from: data)
        let text = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw CloudBridgeError.malformedReply }
        return text
    }

    /// `POST /v1/chat`（SSE 流式）：逐块回调，块与块之间不做任何截断或改写。
    func streamChat(
        _ messages: [CloudChatMessage],
        onDelta: (String) -> Void
    ) async throws {
        let payload: [String: Any] = ["messages": try encodeMessages(messages), "stream": true]
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        var request = try makeRequest("POST", "/v1/chat", body: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw CloudBridgeError.malformedReply
            }
            if !(200..<300).contains(http.statusCode) {
                throw Self.mapStatus(http, data: Data())
            }
            var finished = false
            for try await line in bytes.lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("data:") else { continue }
                let payloadText = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payloadText == "[DONE]" {
                    finished = true
                    break
                }
                guard let chunkData = payloadText.data(using: .utf8) else { continue }
                if let failure = Self.backendError(in: chunkData) {
                    throw failure
                }
                if let delta = Self.deltaText(in: chunkData), !delta.isEmpty {
                    onDelta(delta)
                }
            }
            if !finished {
                // 连接被对端提前关掉时也当作结束，不抛错——已经收到的内容对用户是有价值的
                return
            }
        } catch let error as CloudBridgeError {
            throw error
        } catch {
            throw mapTransportError(error)
        }
    }

    // MARK: - 任务

    func submitTask(goal: String) async throws -> CloudTaskSnapshot {
        let body = try JSONSerialization.data(withJSONObject: ["goal": goal], options: [])
        var request = try makeRequest("POST", "/v1/tasks", body: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await perform(request)
        try Self.validateStatus(response, data: data)
        return try decode(CloudTaskSnapshot.self, from: data)
    }

    func task(id: String) async throws -> CloudTaskSnapshot {
        let request = try makeRequest("GET", "/v1/tasks/" + Self.pathSafe(id))
        let (data, response) = try await perform(request)
        try Self.validateStatus(response, data: data)
        return try decode(CloudTaskSnapshot.self, from: data)
    }

    func tasks() async throws -> [CloudTaskSnapshot] {
        let request = try makeRequest("GET", "/v1/tasks")
        let (data, response) = try await perform(request)
        try Self.validateStatus(response, data: data)
        return try decode(CloudTaskListPage.self, from: data).tasks
    }

    func cancelTask(id: String) async throws -> CloudTaskSnapshot {
        let request = try makeRequest("POST", "/v1/tasks/" + Self.pathSafe(id) + "/cancel", body: Data("{}".utf8))
        let (data, response) = try await perform(request)
        try Self.validateStatus(response, data: data)
        return try decode(CloudTaskSnapshot.self, from: data)
    }

    // MARK: - 简报

    func briefings(since: Date? = nil) async throws -> [CloudBriefing] {
        var query: [URLQueryItem] = []
        if let since {
            query.append(URLQueryItem(name: "since", value: CloudCoding.string(from: since)))
        }
        let request = try makeRequest("GET", "/v1/briefings", query: query)
        let (data, response) = try await perform(request)
        try Self.validateStatus(response, data: data)
        return try decode(CloudBriefingPage.self, from: data).items
    }

    func triggerBriefing(topic: String? = nil) async throws {
        let payload: [String: Any] = topic.map { ["topic": $0] } ?? [:]
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        var request = try makeRequest("POST", "/v1/briefings/trigger", body: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await perform(request)
        try Self.validateStatus(response, data: data)
    }

    // MARK: - 备份

    /// `PUT /v1/backup`：把已经编码好的载荷原样上传，并核对服务端回写的校验和。
    func uploadBackup(_ payload: Data) async throws -> CloudBackupReceipt {
        guard !payload.isEmpty else { throw CloudBridgeError.malformedReply }
        var request = try makeRequest("PUT", "/v1/backup", body: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await perform(request)
        try Self.validateStatus(response, data: data)
        let receipt = try decode(CloudBackupReceipt.self, from: data)
        // 传输层校验和必须和我们发出去的字节一致，否则说明中间被动过
        let localDigest = PinnedHTTPSessionDelegate.sha256Hex(of: payload)
        if !receipt.sha256.isEmpty, receipt.sha256 != localDigest {
            throw CloudBridgeError.malformedReply
        }
        return receipt
    }

    /// `GET /v1/backup/latest`
    func latestBackup() async throws -> CloudBackupEnvelope {
        let request = try makeRequest("GET", "/v1/backup/latest")
        let (data, response) = try await perform(request)
        try Self.validateStatus(response, data: data)
        return try decode(CloudBackupEnvelope.self, from: data)
    }

    // MARK: - 请求构造

    private func makeRequest(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil
    ) throws -> URLRequest {
        guard let base = endpoint.baseURL?.absoluteString else {
            throw CloudBridgeError.notConfigured
        }
        guard var components = URLComponents(string: base + path) else {
            throw CloudBridgeError.notConfigured
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw CloudBridgeError.notConfigured }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer " + endpoint.bearerToken, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("GameMate-iOS", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw CloudBridgeError.malformedReply
            }
            return (data, http)
        } catch let error as CloudBridgeError {
            throw error
        } catch {
            throw mapTransportError(error)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw CloudBridgeError.malformedReply
        }
    }

    private func encodeMessages(_ messages: [CloudChatMessage]) throws -> [[String: String]] {
        messages.map { ["role": $0.role, "content": $0.content] }
    }

    // MARK: - 错误归一化

    /// 把 `URLSession` 的底层错误翻成能说给人听的类型。
    /// 先看 Pinning 有没有拒绝过——那是最需要说清楚的一种。
    func mapTransportError(_ error: Error) -> CloudBridgeError {
        if pinningDelegate.takeRejection() {
            return .certificateMismatch
        }
        if let cloudError = error as? CloudBridgeError { return cloudError }
        if error is CancellationError { return .cancelled }
        guard let urlError = error as? URLError else { return .malformedReply }
        switch urlError.code {
        case .timedOut:
            return .timeout
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff:
            return .offline
        case .cancelled:
            return .cancelled
        case .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .secureConnectionFailed, .clientCertificateRejected, .clientCertificateRequired:
            return .certificateMismatch
        default:
            return .malformedReply
        }
    }

    /// HTTP 状态码 → 明确错误。`error.code` 是服务端给的稳定串，比状态码更准。
    static func validateStatus(_ response: HTTPURLResponse, data: Data) throws {
        guard !(200..<300).contains(response.statusCode) else { return }
        throw mapStatus(response, data: data)
    }

    static func mapStatus(_ response: HTTPURLResponse, data: Data) -> CloudBridgeError {
        let code = errorCode(in: data)
        let retryAfter = Int(response.value(forHTTPHeaderField: "Retry-After") ?? "")
        switch response.statusCode {
        case 401, 403:
            return .unauthorized
        case 404:
            return .requestRejected(status: 404)
        case 413:
            return .payloadTooLarge
        case 429:
            return code == "ip_locked" ? .locked(retryAfter: retryAfter) : .rateLimited(retryAfter: retryAfter)
        case 500...599:
            return .serverUnavailable
        default:
            return .requestRejected(status: response.statusCode)
        }
    }

    /// 从 `{"error":{"code":"..."}}` 里抠出 code；抠不出返回 nil。
    static func errorCode(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let error = dictionary["error"] as? [String: Any],
              let code = error["code"] as? String else {
            return nil
        }
        return code
    }

    /// 服务端在 SSE 里塞的 `{"error":{...}}`
    static func backendError(in data: Data) -> CloudBridgeError? {
        guard let code = errorCode(in: data) else { return nil }
        return code == "backend_unavailable" ? .serverUnavailable : .requestRejected(status: 400)
    }

    /// `{"delta":"..."}` 里的增量文本
    static func deltaText(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            return nil
        }
        return dictionary["delta"] as? String
    }

    /// 任务 id 只允许安全字符，避免把路径拼歪
    static func pathSafe(_ id: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let filtered = String(id.filter { allowed.contains($0) })
        return filtered.isEmpty ? "unknown" : filtered
    }
}