import Foundation
import AVFoundation

// MARK: - 配置

enum VolcanoASRConfig {
    static let endpoint = URL(string: "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel")!
    /// 流式识别大模型-小时版；账号开通并发版时改成 volc.bigasr.sauc.concurrent。
    static let resourceID = "volc.bigasr.sauc.duration"
    /// 16k 单声道 16-bit，3200 字节约 100ms，按文档建议的包长发送。
    static let chunkBytes = 3200

    static func headers(
        appID: String,
        accessToken: String,
        connectID: String,
        requestID: String
    ) -> [String: String] {
        [
            "X-Api-App-Key": appID,
            "X-Api-Access-Key": accessToken,
            "X-Api-Resource-Id": resourceID,
            "X-Api-Connect-Id": connectID,
            "X-Api-Request-Id": requestID
        ]
    }

    static func requestBody() -> [String: Any] {
        [
            "user": [
                "uid": "gamemate",
                "platform": "iOS"
            ],
            "audio": [
                "format": "pcm",
                "codec": "raw",
                "rate": 16000,
                "bits": 16,
                "channel": 1
            ],
            "request": [
                "model_name": "bigmodel",
                "enable_nonstream": false,
                "enable_itn": true,
                "enable_punc": true,
                "show_utterances": true,
                "result_type": "full"
            ]
        ]
    }
}

// MARK: - 二进制协议

struct VolcanoASRServerFrame {
    let messageType: UInt8
    let flags: UInt8
    let compression: UInt8
    let errorCode: UInt32?
    let payload: Data

    /// flags 0b0010 / 0b0011 表示服务端最后一包。
    var isFinal: Bool { flags & 0b0010 != 0 }
}

struct VolcanoASRResult {
    let text: String
    let isFinal: Bool
    let code: Int?
    let message: String
}

/// 火山流式识别 v3 的二进制帧。整数一律大端。
/// 请求帧按官方示例用「无 sequence、无压缩」的最简形式。
enum VolcanoASRProtocol {
    static func fullClientRequest(json: Data) -> Data {
        frame(type: 0b0001, flags: 0b0000, serialization: 0b0001, compression: 0b0000, payload: json)
    }

    static func audioFrame(_ pcm: Data, isLast: Bool) -> Data {
        frame(
            type: 0b0010,
            flags: isLast ? 0b0010 : 0b0000,
            serialization: 0b0000,
            compression: 0b0000,
            payload: pcm
        )
    }

    static func parse(_ data: Data) -> VolcanoASRServerFrame? {
        guard data.count >= 8 else { return nil }
        let headerSize = Int(data[0] & 0x0F) * 4
        guard headerSize >= 4, data.count >= headerSize + 4 else { return nil }

        let messageType = data[1] >> 4
        let flags = data[1] & 0x0F
        let compression = data[2] & 0x0F
        var index = headerSize

        // 只有 0b0001 / 0b0011 带 4 字节 sequence；0b0010 是「最后一包、无 sequence」。
        if flags & 0b0001 != 0 {
            index += 4
        }

        var errorCode: UInt32?
        if messageType == 0b1111 {
            guard data.count >= index + 4 else { return nil }
            errorCode = readUInt32(data, at: index)
            index += 4
        }

        guard data.count >= index + 4 else { return nil }
        let length = Int(readUInt32(data, at: index))
        index += 4
        guard length >= 0, data.count >= index + length else { return nil }

        return VolcanoASRServerFrame(
            messageType: messageType,
            flags: flags,
            compression: compression,
            errorCode: errorCode,
            payload: data.subdata(in: index..<index + length)
        )
    }

    static func result(from payload: Data) -> VolcanoASRResult? {
        guard let object = try? JSONSerialization.jsonObject(with: payload),
              let root = object as? [String: Any] else {
            return nil
        }
        let code = (root["code"] as? NSNumber)?.intValue
        let message = (root["message"] as? String) ?? ""

        guard let result = (root["result"] as? [String: Any])
            ?? (root["result"] as? [[String: Any]])?.first else {
            return VolcanoASRResult(text: "", isFinal: false, code: code, message: message)
        }

        var isFinal = (result["definite"] as? Bool) ?? false
        var text = (result["text"] as? String) ?? ""
        if let utterances = result["utterances"] as? [[String: Any]] {
            var joined = ""
            for utterance in utterances {
                if (utterance["definite"] as? Bool) == true { isFinal = true }
                if let piece = utterance["text"] as? String { joined += piece }
            }
            if text.isEmpty { text = joined }
        }
        return VolcanoASRResult(text: text, isFinal: isFinal, code: code, message: message)
    }

    private static func frame(
        type: UInt8,
        flags: UInt8,
        serialization: UInt8,
        compression: UInt8,
        payload: Data
    ) -> Data {
        var data = Data()
        data.append(0x11)
        data.append((type << 4) | flags)
        data.append((serialization << 4) | compression)
        data.append(0x00)
        appendUInt32(UInt32(payload.count), to: &data)
        data.append(payload)
        return data
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    private static func readUInt32(_ data: Data, at index: Int) -> UInt32 {
        (UInt32(data[index]) << 24)
            | (UInt32(data[index + 1]) << 16)
            | (UInt32(data[index + 2]) << 8)
            | UInt32(data[index + 3])
    }
}

// MARK: - 音频转换

/// 把麦克风原始格式转成火山要的 16k 单声道 16-bit PCM。
/// 只在音频 tap 线程使用，所以用锁保护内部 converter。
final class VolcanoPCM16Converter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat

    init?(inputFormat: AVAudioFormat) {
        guard inputFormat.sampleRate > 0,
              inputFormat.channelCount > 0,
              let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: 16000,
                channels: 1,
                interleaved: true
              ),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            return nil
        }
        self.converter = converter
        self.outputFormat = outputFormat
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> Data? {
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return nil
        }

        var error: NSError?
        var supplied = false
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard status == .haveData || status == .inputRanDry,
              output.frameLength > 0,
              let samples = output.int16ChannelData?[0] else {
            return nil
        }
        return Data(bytes: UnsafeRawPointer(samples), count: Int(output.frameLength) * MemoryLayout<Int16>.size)
    }
}

// MARK: - 客户端

/// 一条按住说话的火山流式识别会话。
/// 任何连接/鉴权/协议/超时失败都只回调一次 onFailure，由 SpeechRecognizer
/// 静默改用 Apple Speech，不向界面抛错误。
final class VolcanoASRClient: @unchecked Sendable {
    private enum SendItem: Sendable {
        case full(Data)
        case pcm(Data)
        case finish
    }

    private let appID: String
    private let accessToken: String
    private let requireFinalText: Bool
    private let onPartial: (@Sendable (String) -> Void)?
    private let onFailure: (@Sendable () -> Void)?

    private let lock = NSLock()
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var sendContinuation: AsyncStream<SendItem>.Continuation?
    private var receiveTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var audioBuffer = Data()
    private var waiters: [CheckedContinuation<String?, Never>] = []
    private var finalText: String?
    private var latestText = ""
    private var cancelled = false
    private var finished = false
    private var failureReported = false
    private var receivedAnything = false

    init(
        appID: String,
        accessToken: String,
        requireFinalText: Bool = false,
        onPartial: (@Sendable (String) -> Void)? = nil,
        onFailure: (@Sendable () -> Void)? = nil
    ) {
        self.appID = appID
        self.accessToken = accessToken
        self.requireFinalText = requireFinalText
        self.onPartial = onPartial
        self.onFailure = onFailure
    }

    deinit {
        cancel()
    }

    func start() {
        let connectID = UUID().uuidString
        let requestID = UUID().uuidString
        var request = URLRequest(url: VolcanoASRConfig.endpoint)
        for (key, value) in VolcanoASRConfig.headers(
            appID: appID,
            accessToken: accessToken,
            connectID: connectID,
            requestID: requestID
        ) {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration)
        let socket = session.webSocketTask(with: request)
        lock.lock()
        self.session = session
        self.socket = socket
        lock.unlock()
        socket.resume()

        let (stream, continuation) = AsyncStream<SendItem>.makeStream(bufferingPolicy: .unbounded)
        lock.lock()
        sendContinuation = continuation
        lock.unlock()

        guard let json = try? JSONSerialization.data(withJSONObject: VolcanoASRConfig.requestBody()) else {
            fail()
            return
        }
        continuation.yield(.full(VolcanoASRProtocol.fullClientRequest(json: json)))

        sendTask = Task { [weak self] in
            for await item in stream {
                guard let self, let socket = self.currentSocket() else { return }
                do {
                    switch item {
                    case .full(let data):
                        try await socket.send(.data(data))
                    case .pcm(let pcm):
                        try await self.sendAudio(pcm, socket: socket)
                    case .finish:
                        try await self.sendFinish(socket: socket)
                    }
                } catch {
                    self.fail()
                    return
                }
            }
        }

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(socket: socket)
        }

        // 握手/首包超时：4 秒还没收到任何东西就回退，不阻塞按住说话。
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if !self.didReceiveAnything() { self.fail() }
        }
    }

    /// 音频线程直接调用；内部拆成约 100ms 的包再发。
    func append(_ pcm: Data) {
        guard !pcm.isEmpty else { return }
        lock.lock()
        let active = !cancelled && !finished
        let continuation = sendContinuation
        lock.unlock()
        guard active, let continuation else { return }
        continuation.yield(.pcm(pcm))
    }

    /// 松手后调用：发末包并等最终文字。超时/失败返回 nil。
    func finish() async -> String? {
        lock.lock()
        if let finalText {
            lock.unlock()
            return finalText
        }
        if cancelled {
            lock.unlock()
            return nil
        }
        finished = true
        let continuation = sendContinuation
        lock.unlock()

        guard let continuation else { return nil }

        let text: String? = await withCheckedContinuation { continuationResult in
            lock.lock()
            if let finalText {
                lock.unlock()
                continuationResult.resume(returning: finalText)
                return
            }
            waiters.append(continuationResult)
            lock.unlock()

            continuation.yield(.finish)

            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                guard let self, !Task.isCancelled else { return }
                self.resolveWaiters(nil)
            }
        }
        cancelTransport()
        return text
    }

    func cancel() {
        resolveWaiters(nil)
        cancelTransport()
        sendTask?.cancel()
        sendTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
    }

    // MARK: - 收发

    private func receiveLoop(socket: URLSessionWebSocketTask) async {
        while !isCancelled() {
            do {
                let message = try await socket.receive()
                markReceived()

                let data: Data
                switch message {
                case .data(let value):
                    data = value
                case .string(let text):
                    data = Data(text.utf8)
                @unknown default:
                    continue
                }

                guard let frame = VolcanoASRProtocol.parse(data) else {
                    fail()
                    return
                }

                switch frame.messageType {
                case 0b1111:
                    fail()
                    return
                case 0b1001:
                    // 请求侧声明无压缩；如果服务端仍返回 gzip，直接回退更稳。
                    guard frame.compression == 0 else {
                        fail()
                        return
                    }
                    guard let result = VolcanoASRProtocol.result(from: frame.payload) else {
                        continue
                    }
                    if let code = result.code, code != 0, code != 20000000 {
                        fail()
                        return
                    }
                    let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        latestText = text
                        onPartial?(text)
                    }
                    // 只有服务端「最后一包」才收尾；中途 definite 只表示一句结束，
                    // 后面用户还可能继续说。
                    if frame.isFinal {
                        // 免提指令不能把最后一帧临时字幕当成空终包的正式结果。
                        complete(text.isEmpty && !requireFinalText ? latestText : text)
                        return
                    }
                default:
                    continue
                }
            } catch {
                if !isCancelled() { fail() }
                return
            }
        }
    }

    private func sendAudio(_ pcm: Data, socket: URLSessionWebSocketTask) async throws {
        lock.lock()
        audioBuffer.append(pcm)
        lock.unlock()

        while true {
            lock.lock()
            guard audioBuffer.count >= VolcanoASRConfig.chunkBytes else {
                lock.unlock()
                return
            }
            let chunk = audioBuffer.prefix(VolcanoASRConfig.chunkBytes)
            audioBuffer.removeFirst(VolcanoASRConfig.chunkBytes)
            lock.unlock()
            try await socket.send(.data(VolcanoASRProtocol.audioFrame(Data(chunk), isLast: false)))
        }
    }

    private func sendFinish(socket: URLSessionWebSocketTask) async throws {
        lock.lock()
        let tail = audioBuffer
        audioBuffer.removeAll()
        lock.unlock()

        if !tail.isEmpty {
            try await socket.send(.data(VolcanoASRProtocol.audioFrame(tail, isLast: false)))
        }
        try await socket.send(.data(VolcanoASRProtocol.audioFrame(Data(), isLast: true)))
    }

    // MARK: - 状态

    private func complete(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        resolveWaiters(trimmed.isEmpty ? nil : trimmed)
        cancelTransport()
    }

    private func fail() {
        lock.lock()
        if failureReported || cancelled {
            lock.unlock()
            return
        }
        failureReported = true
        lock.unlock()

        resolveWaiters(nil)
        cancelTransport()
        onFailure?()
    }

    private func resolveWaiters(_ text: String?) {
        lock.lock()
        if let text, !text.isEmpty { finalText = text }
        let waiting = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in waiting {
            waiter.resume(returning: text)
        }
    }

    private func cancelTransport() {
        lock.lock()
        cancelled = true
        let socket = self.socket
        let session = self.session
        let continuation = sendContinuation
        self.socket = nil
        self.session = nil
        sendContinuation = nil
        lock.unlock()

        continuation?.finish()
        socket?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
    }

    private func currentSocket() -> URLSessionWebSocketTask? {
        lock.lock()
        defer { lock.unlock() }
        return socket
    }

    private func isCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    private func markReceived() {
        lock.lock()
        receivedAnything = true
        lock.unlock()
    }

    private func didReceiveAnything() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return receivedAnything
    }
}

// MARK: - 结果选择

/// 火山识别失败后短时间内不再尝试：Apple Speech 已经在跑，
/// 后续按住说话直接走本机，避免每次都等一次连接/收尾超时。
enum VolcanoASRHealth {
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

/// 松手后的文字：火山最终结果优先；火山失败/空结果时用 Apple 的当场转写。
enum VoiceTranscriptResolver {
    static func resolve(volcano: String?, apple: String) -> String {
        let appleText = apple.trimmingCharacters(in: .whitespacesAndNewlines)
        let volcanoText = volcano?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return volcanoText.isEmpty ? appleText : volcanoText
    }
}
