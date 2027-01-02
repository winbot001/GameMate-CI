import Foundation

/// 火山语音合成（TTS 1.0 HTTP 接口）。
/// 凭证沿用设置页「火山实时语音」那一组（Keychain: volc.appID / volc.accessToken），
/// 不在代码、plist 或日志里出现。
enum VolcanoTTSConfig {
    static let endpoint = "https://openspeech.bytedance.com/api/v1/tts"
    static let cluster = "volcano_tts"
    /// 默认中文女声（灿灿）。要换音色只改这一处。
    static let voiceType = "BV700_streaming"
    static let testSentence = "你好，我是鲸。今天也要好好生活。"
}

enum VolcanoTTSError: LocalizedError, Equatable {
    case badURL
    case server(Int, String)
    case emptyAudio
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "火山合成地址无效"
        case .server(let code, let message):
            return message.isEmpty ? "火山合成失败（\(code)）" : "火山合成失败（\(code)）：\(message)"
        case .emptyAudio:
            return "火山没有返回音频"
        case .invalidResponse:
            return "火山合成返回格式异常"
        }
    }
}

/// 火山合成失败后短时间内不再尝试，避免每句话都先等一次超时再回退。
/// 设置页「测试火山合成」成功会立刻恢复。
enum VolcanoTTSHealth {
    private static let lock = NSLock()
    private static var blockedUntil: Date?

    static var isAvailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let blockedUntil else { return true }
        return blockedUntil <= Date()
    }

    static func noteFailure() {
        lock.lock()
        blockedUntil = Date().addingTimeInterval(300)
        lock.unlock()
    }

    static func noteSuccess() {
        lock.lock()
        blockedUntil = nil
        lock.unlock()
    }
}

enum VolcanoTTS {
    static func headers(accessToken: String) -> [String: String] {
        [
            "Authorization": "Bearer;\(accessToken)",
            "Content-Type": "application/json"
        ]
    }

    static func requestBody(
        text: String,
        appID: String,
        accessToken: String,
        voiceType: String = VolcanoTTSConfig.voiceType,
        requestID: String = UUID().uuidString
    ) -> [String: Any] {
        [
            "app": [
                "appid": appID,
                "token": accessToken,
                "cluster": VolcanoTTSConfig.cluster
            ],
            "user": ["uid": "gamemate"],
            "audio": [
                "voice_type": voiceType,
                "encoding": "mp3",
                "speed_ratio": 1.0,
                "volume_ratio": 1.0,
                "pitch_ratio": 1.0
            ],
            "request": [
                "reqid": requestID,
                "text": text,
                "text_type": "plain",
                "operation": "query"
            ]
        ]
    }

    /// 解析接口返回：code == 3000 时把 base64 音频解出来。
    static func decode(_ data: Data) throws -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else {
            throw VolcanoTTSError.invalidResponse
        }
        let code = (root["code"] as? NSNumber)?.intValue ?? -1
        let message = (root["message"] as? String) ?? ""
        guard code == 3000 else { throw VolcanoTTSError.server(code, message) }
        guard let encoded = root["data"] as? String,
              let audio = Data(base64Encoded: encoded),
              !audio.isEmpty else {
            throw VolcanoTTSError.emptyAudio
        }
        return audio
    }

    static func synthesize(_ text: String, appID: String, accessToken: String) async throws -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw VolcanoTTSError.emptyAudio }
        guard let url = URL(string: VolcanoTTSConfig.endpoint) else { throw VolcanoTTSError.badURL }

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            // 超时压短：失败时尽快交给讯飞/系统，别让用户干等。
            request.timeoutInterval = 4
            for (key, value) in headers(accessToken: accessToken) {
                request.setValue(value, forHTTPHeaderField: key)
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: requestBody(
                text: trimmed,
                appID: appID,
                accessToken: accessToken
            ))

            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw VolcanoTTSError.server(http.statusCode, "HTTP \(http.statusCode)")
            }
            let audio = try decode(data)
            VolcanoTTSHealth.noteSuccess()
            return audio
        } catch {
            // 用户中途停止播放也会取消请求，别把它当成火山故障熔断。
            if !Task.isCancelled, (error as? URLError)?.code != .cancelled {
                VolcanoTTSHealth.noteFailure()
            }
            throw error
        }
    }
}

/// 设置页用：只返回给人看的结果，不抛错，也不影响主流程。
struct VolcanoTTSProbeResult {
    let message: String
    let audio: Data?
}

extension VolcanoTTS {
    static func probe(appID: String, accessToken: String) async -> VolcanoTTSProbeResult {
        do {
            let audio = try await synthesize(
                VolcanoTTSConfig.testSentence,
                appID: appID,
                accessToken: accessToken
            )
            return VolcanoTTSProbeResult(message: "合成成功（\(audio.count) 字节）", audio: audio)
        } catch let error as VolcanoTTSError {
            return VolcanoTTSProbeResult(
                message: error.errorDescription ?? "火山合成失败",
                audio: nil
            )
        } catch {
            return VolcanoTTSProbeResult(
                message: "火山合成失败：\(error.localizedDescription)",
                audio: nil
            )
        }
    }
}