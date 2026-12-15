import Foundation
import CryptoKit

/// 讯飞在线语音合成。密钥不放代码里：构建时由 CI 写进 IFlytekConfig.plist，
/// 或者本地在设置里存进 Keychain（优先）。
struct IFlytekCredentials {
    let appID: String
    let apiKey: String
    let apiSecret: String
    var voice: String = "x4_yezi"

    static func load() -> IFlytekCredentials? {
        let appID = KeychainStore.read("iflytek.appid") ?? bundleValue("appid")
        let apiKey = KeychainStore.read("iflytek.apikey") ?? bundleValue("apikey")
        let apiSecret = KeychainStore.read("iflytek.apisecret") ?? bundleValue("apisecret")
        guard let appID, let apiKey, let apiSecret,
              !appID.isEmpty, !apiKey.isEmpty, !apiSecret.isEmpty else {
            return nil
        }
        let voice = KeychainStore.read("iflytek.voice") ?? bundleValue("voice") ?? "x4_yezi"
        return IFlytekCredentials(appID: appID, apiKey: apiKey, apiSecret: apiSecret, voice: voice)
    }

    private static func bundleValue(_ key: String) -> String? {
        guard let url = Bundle.main.url(forResource: "IFlytekConfig", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = plist as? [String: String] else {
            return nil
        }
        let value = dict[key]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty ?? true) ? nil : value
    }
}

enum IFlytekTTSError: LocalizedError {
    case badURL
    case server(Int, String)
    case emptyAudio

    var errorDescription: String? {
        switch self {
        case .badURL: return "讯飞地址无效"
        case .server(let code, let message): return "讯飞合成失败（\(code)）\(message)"
        case .emptyAudio: return "讯飞没有返回音频"
        }
    }
}

/// 把文字合成为 MP3 数据。长回答按句切开逐段合成，再把 MP3 帧接起来。
enum IFlytekTTS {
    private static let host = "tts-api.xfyun.cn"
    private static let path = "/v2/tts"

    static func synthesize(_ text: String, credentials: IFlytekCredentials) async throws -> Data {
        var audio = Data()
        for chunk in chunks(of: text) {
            audio.append(try await request(chunk, credentials: credentials))
        }
        guard !audio.isEmpty else { throw IFlytekTTSError.emptyAudio }
        return audio
    }

    private static func request(_ text: String, credentials: IFlytekCredentials) async throws -> Data {
        guard let url = signedURL(credentials) else { throw IFlytekTTSError.badURL }
        let task = URLSession.shared.webSocketTask(with: url)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }

        let payload: [String: Any] = [
            "common": ["app_id": credentials.appID],
            "business": [
                "aue": "lame",
                "vcn": credentials.voice,
                "tte": "UTF8",
                "speed": 50,
                "volume": 50,
                "pitch": 50
            ],
            "data": [
                "status": 2,
                "text": Data(text.utf8).base64EncodedString()
            ]
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        try await task.send(.string(String(decoding: body, as: UTF8.self)))

        var audio = Data()
        while true {
            let message = try await receive(task, timeout: 20)
            let data: Data
            switch message {
            case .string(let text): data = Data(text.utf8)
            case .data(let raw): data = raw
            @unknown default: continue
            }

            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let code = root["code"] as? Int, code != 0 {
                throw IFlytekTTSError.server(code, root["message"] as? String ?? "")
            }
            guard let frame = root["data"] as? [String: Any] else { continue }
            if let encoded = frame["audio"] as? String, let chunk = Data(base64Encoded: encoded) {
                audio.append(chunk)
            }
            if (frame["status"] as? Int) == 2 { break }
        }
        return audio
    }

    private static func receive(_ task: URLSessionWebSocketTask, timeout: TimeInterval) async throws -> URLSessionWebSocketTask.Message {
        try await withThrowingTaskGroup(of: URLSessionWebSocketTask.Message.self) { group in
            group.addTask { try await task.receive() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw IFlytekTTSError.server(-1, "合成超时")
            }
            guard let first = try await group.next() else {
                throw IFlytekTTSError.server(-1, "合成中断")
            }
            group.cancelAll()
            return first
        }
    }

    /// host + date + GET 三行做 HMAC-SHA256，再拼进 WebSocket 的鉴权参数
    private static func signedURL(_ credentials: IFlytekCredentials) -> URL? {
        let date = httpDate()
        let origin = "host: \(host)\ndate: \(date)\nGET \(path) HTTP/1.1"
        let key = SymmetricKey(data: Data(credentials.apiSecret.utf8))
        let signature = HMAC<SHA256>.authenticationCode(for: Data(origin.utf8), using: key)
        let signatureText = Data(signature).base64EncodedString()

        let authOrigin = "api_key=\"\(credentials.apiKey)\", algorithm=\"hmac-sha256\", "
            + "headers=\"host date request-line\", signature=\"\(signatureText)\""
        let authorization = Data(authOrigin.utf8).base64EncodedString()

        var components = URLComponents()
        components.scheme = "wss"
        components.host = host
        components.path = path
        components.queryItems = [
            URLQueryItem(name: "authorization", value: authorization),
            URLQueryItem(name: "date", value: date),
            URLQueryItem(name: "host", value: host)
        ]
        return components.url
    }

    private static func httpDate() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: Date())
    }

    /// 单次请求别太长：按句子切开，每段不超过 300 字。
    /// 保留原来的标点，不要把「？」改成「。」。
    static func chunks(of text: String, limit: Int = 300) -> [String] {
        var sentences: [String] = []
        var buffer = ""
        for character in text {
            buffer.append(character)
            if "。！？\n".contains(character) {
                let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { sentences.append(trimmed) }
                buffer = ""
            }
        }
        let tail = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { sentences.append(tail) }
        if sentences.isEmpty { sentences = [text] }

        var result: [String] = []
        var current = ""
        for sentence in sentences {
            var piece = sentence
            while piece.count > limit {
                result.append(String(piece.prefix(limit)))
                piece = String(piece.dropFirst(limit))
            }
            if current.count + piece.count > limit {
                if !current.isEmpty { result.append(current) }
                current = piece
            } else {
                current += piece
            }
        }
        if !current.isEmpty { result.append(current) }

        // 第一段先切短，长文朗读时能更快听到声音
        if let first = result.first, first.count > 80 {
            result.removeFirst()
            result.insert(String(first.dropFirst(80)), at: 0)
            result.insert(String(first.prefix(80)), at: 0)
        }
        return result.isEmpty ? [text] : result
    }
}
