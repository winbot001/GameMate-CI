import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum HTTPError: LocalizedError {
    case badStatus(code: Int, message: String?)
    case invalidURL

    var errorDescription: String? {
        switch self {
        case .badStatus(let code, let message):
            if let message, !message.isEmpty { return message }
            return "服务器返回 \(code)"
        case .invalidURL:
            return "地址无效"
        }
    }
}

/// 全站统一的网络出口：一处设置 UA、超时、错误判定和日志
enum HTTP {
    static let browserUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    static func get(
        _ url: URL,
        accept: String = "application/json, text/html, */*",
        userAgent: String = HTTP.browserUserAgent,
        headers: [String: String] = [:],
        timeout: TimeInterval = 25
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return try await send(request, retries: 1)
    }

    static func postJSON(
        _ url: URL,
        body: [String: Any],
        headers: [String: String] = [:],
        timeout: TimeInterval = 60
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    private static func send(_ request: URLRequest, retries: Int = 0) async throws -> Data {
        let url = request.url?.absoluteString ?? "-"
        var attempt = 0

        while true {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status >= 400 {
                    let message = serverMessage(from: data)
                    if attempt < retries, status == 429 || status >= 500 {
                        attempt += 1
                        try? await Task.sleep(nanoseconds: UInt64(attempt) * 400_000_000)
                        continue
                    }
                    AppLog.error("HTTP \(status) \(url)\(message.map { " · \($0)" } ?? "")")
                    throw HTTPError.badStatus(code: status, message: message)
                }
                return data
            } catch let error as HTTPError {
                throw error
            } catch {
                if attempt < retries, !(error is CancellationError) {
                    attempt += 1
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 400_000_000)
                    continue
                }
                AppLog.error("HTTP 失败 \(url)：\(error.localizedDescription)")
                throw error
            }
        }
    }

    /// 尽量从错误响应里抠出服务端给的说明，比「服务器返回 400」有用
    private static func serverMessage(from data: Data) -> String? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        if let error = root["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }
        if let error = root["error"] as? String {
            return error
        }
        return nil
    }
}