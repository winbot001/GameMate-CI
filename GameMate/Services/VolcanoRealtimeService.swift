import Foundation
import AVFoundation
import Observation
import UIKit

// MARK: - 凭证

enum VolcanoConfig {
    static let appIDKey = "volc.appID"
    static let accessTokenKey = "volc.accessToken"

    /// 用户自己填的优先；没填过才用包里预置的。
    static var appID: String? {
        normalized(KeychainStore.read(appIDKey)) ?? normalized(bundled?["appid"])
    }

    static var accessToken: String? {
        normalized(KeychainStore.read(accessTokenKey)) ?? normalized(bundled?["accessToken"])
    }

    /// 是否在设置里手动填过（区别于内置兜底）。
    static var hasManualCredentials: Bool {
        normalized(KeychainStore.read(appIDKey)) != nil
    }

    /// 当前凭证来自哪里，设置页用来提示。
    static var sourceDescription: String {
        if normalized(KeychainStore.read(appIDKey)) != nil { return "手动填写" }
        if normalized(bundled?["appid"]) != nil { return "App 内置" }
        return "未配置"
    }

    private static func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static var bundled: [String: String]? {
        guard let url = Bundle.main.url(forResource: "VolcanoConfig", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ) as? [String: String] else {
            return nil
        }
        return plist
    }

    static var isConfigured: Bool {
        guard let appID, let token = accessToken else { return false }
        return !appID.isEmpty && !token.isEmpty
    }

    static func save(appID: String, accessToken: String) -> Bool {
        let id = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !token.isEmpty else { return false }
        return KeychainStore.save(id, for: appIDKey)
            && KeychainStore.save(token, for: accessTokenKey)
    }

    static func clear() {
        KeychainStore.delete(appIDKey)
        KeychainStore.delete(accessTokenKey)
    }
}

// MARK: - 服务

@MainActor
@Observable
final class VolcanoRealtimeService {
    enum Phase: Equatable {
        case idle
        case connecting
        case listening
        case thinking
        case speaking
        case ended
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var transcript = ""
    private(set) var replyText = ""
    /// 0…1 的麦克风输入电平（采样帧 RMS，低通平滑）
    private(set) var inputLevel: Double = 0
    /// 0…1 的 AI 语音输出电平（播放 PCM 帧 RMS）
    private(set) var outputLevel: Double = 0
    /// 输入/输出合成后的实时电平：波形与 Dock 都读它
    private(set) var activeAudioLevel: Double = 0
    /// -60…0 的实时 dB
    private(set) var db: Double = -60
    /// 兼容旧字段：等同 activeAudioLevel
    private(set) var level: Double = 0
    /// 0…1 的音调位置：低音偏左、高音偏右
    private(set) var pitch: Double = 0.5
    /// 12 路频带能量（0…1），环形放射声波的长度与高光靠它
    private(set) var bands: [Double] = []
    private(set) var isMuted = false
    private(set) var readsAloud = true
    private(set) var errorMessage: String?
    /// 最近一句被识别出来的用户原话，供「没执行？重试」使用
    private(set) var lastUtterance = ""
    /// 这句是否已经交给本地工具链处理过
    private(set) var lastWasCommand = false
    /// 最近几轮已完成的语音对话，供本地工具链理解「刚才」「这段」
    private(set) var recentTurns: [VoiceTurn] = []
    private var pendingTurnUser = ""

    var voiceContext: VoiceContext {
        VoiceContext(
            turns: recentTurns,
            lastAssistantReply: recentTurns.last?.assistant ?? ""
        )
    }

    var canRetryCommand: Bool {
        guard !lastUtterance.isEmpty, !lastWasCommand else { return false }
        switch phase {
        case .listening, .speaking: return true
        default: return false
        }
    }

    /// 语音里下的指令交给本地工具链处理，返回要念给用户的回答
    var onVoiceQuery: (@MainActor (String, VoiceContext) async -> String?)?
    /// 在自动工具之前同步处理用户的最终原话，避免同一指令被写入两次。
    var onFinalVoiceWork: (@MainActor (String) -> String?)?
    private var callASR = VoiceCallASR()

    /// 建立会话时动态注入的上下文：实时状态 + 三层记忆 + 性格 + 最近文字话题。
    /// 由调用页在 start() 之前写入，sendStartSession 时拼进 system_role。
    var liveContext: String = ""

    private let audio = VolcanoAudioIO()
    private var socket: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var receiveTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var sendContinuation: AsyncStream<Data>.Continuation?
    private var connectTimeout: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var commandTask: Task<Void, Never>?
    /// 用户主动打断后，先压住服务端这一轮剩下的 TTS
    private var userInterrupted = false
    private var interruptTimeout: Task<Void, Never>?

    private var sessionID = UUID().uuidString
    private var sessionStarted = false
    private var suppressAudio = false
    private var sentenceAudio = Data()
    /// 这句指令已经交给本地工具链，火山自己生成的那段回答不要播、也不要点字幕
    private var commandMode = false
    /// 本地回答已经发出去，等它的第一句 TTS 开始再放声音
    private var awaitingSayHello = false
    private var sayHelloTimeout: Task<Void, Never>?
    private var audioObservers: [NSObjectProtocol] = []

    var isSpeaking: Bool { phase == .speaking }
    var isActive: Bool {
        switch phase {
        case .connecting, .listening, .thinking, .speaking: return true
        default: return false
        }
    }

    /// 设置页用：只握手，不开会话，验证 APP ID / Access Token
    static func testConnection(appID: String, accessToken: String) async -> String {
        let appID = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appID.isEmpty, !token.isEmpty else { return "请先填写 APP ID 和 Access Token" }
        guard let url = URL(string: "wss://openspeech.bytedance.com/api/v3/realtime/dialogue") else {
            return "地址无效"
        }

        var request = URLRequest(url: url)
        request.setValue(appID, forHTTPHeaderField: "X-Api-App-ID")
        request.setValue(token, forHTTPHeaderField: "X-Api-Access-Key")
        request.setValue("volc.speech.dialog", forHTTPHeaderField: "X-Api-Resource-Id")
        request.setValue("PlgvMymc7f3tQnJ6", forHTTPHeaderField: "X-Api-App-Key")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Connect-Id")

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration)
        let socket = session.webSocketTask(with: request)
        socket.resume()
        defer {
            socket.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }

        do {
            try await socket.send(.data(VolcanoProtocol.encode(event: 1)))
            let message = try await withThrowingTaskGroup(of: URLSessionWebSocketTask.Message.self) { group in
                group.addTask { try await socket.receive() }
                group.addTask {
                    try await Task.sleep(nanoseconds: 10_000_000_000)
                    throw VolcanoTestError.timeout
                }
                guard let first = try await group.next() else {
                    throw VolcanoTestError.timeout
                }
                group.cancelAll()
                return first
            }

            let data: Data
            switch message {
            case .data(let value): data = value
            case .string(let text): data = Data(text.utf8)
            @unknown default: return "返回格式异常"
            }
            guard let frame = VolcanoProtocol.parse(data), frame.event == 50 else {
                return "握手返回异常"
            }
            return "连接成功"
        } catch {
            return describe(error, prefix: "连接失败")
        }
    }

    private static func describe(_ error: Error, prefix: String) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .badServerResponse, .userAuthenticationRequired, .userCancelledAuthentication:
                return "\(prefix)：火山鉴权失败，检查 APP ID / Access Token"
            default:
                break
            }
        }
        return "\(prefix)：\(FriendlyError.text(error))"
    }

    func start() async {
        guard VolcanoConfig.isConfigured,
              let appID = VolcanoConfig.appID,
              let token = VolcanoConfig.accessToken else {
            fail("还没有配置火山实时语音的 APP ID 和 Access Token")
            return
        }
        guard let url = URL(string: "wss://openspeech.bytedance.com/api/v3/realtime/dialogue") else {
            fail("实时语音地址无效")
            return
        }

        reset()
        startAudioObservers()
        phase = .connecting
        UIApplication.shared.isIdleTimerDisabled = true

        guard await requestMicrophone() else {
            fail("没有麦克风权限，请到系统设置里开启")
            return
        }
        guard !Task.isCancelled, phase == .connecting else { return }

        do {
            try audio.prepare()
        } catch {
            fail("音频初始化失败：\(FriendlyError.text(error))")
            return
        }

        audio.onChunk = { [weak self] data in
            Task { @MainActor in self?.sendAudio(data) }
        }
        audio.onLevel = { [weak self] value in
            Task { @MainActor in
                // 原始电平每 50ms 跳一次，直接喂给动画会一顿一顿；上升快、回落慢
                guard let self else { return }
                let smoothing = value > self.inputLevel ? 0.62 : 0.10
                self.inputLevel += (value - self.inputLevel) * smoothing
                let db = max(-60, min(0, 20 * log10(max(value, 0.000_001))))
                self.db += (db - self.db) * smoothing
                self.recomputeAudioLevel()
            }
        }
        audio.onOutputLevel = { [weak self] value in
            Task { @MainActor in
                guard let self else { return }
                let smoothing = value > self.outputLevel ? 0.70 : 0.12
                self.outputLevel += (value - self.outputLevel) * smoothing
                self.recomputeAudioLevel()
            }
        }
        audio.onPitch = { [weak self] value in
            Task { @MainActor in
                guard let self else { return }
                self.pitch += (value - self.pitch) * 0.30
            }
        }
        audio.onBands = { [weak self] value in
            Task { @MainActor in
                guard let self else { return }
                self.bands = AudioSpectrum.smooth(previous: self.bands, next: value, attack: 0.5, release: 0.16)
            }
        }
        audio.onPlaybackIdle = { [weak self] in
            self?.handlePlaybackIdle()
        }

        var request = URLRequest(url: url)
        request.setValue(appID, forHTTPHeaderField: "X-Api-App-ID")
        request.setValue(token, forHTTPHeaderField: "X-Api-Access-Key")
        request.setValue("volc.speech.dialog", forHTTPHeaderField: "X-Api-Resource-Id")
        request.setValue("PlgvMymc7f3tQnJ6", forHTTPHeaderField: "X-Api-App-Key")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Connect-Id")

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration)
        let task = session.webSocketTask(with: request)
        urlSession = session
        socket = task
        task.resume()

        startSendLoop()
        startReceiveLoop()
        enqueue(VolcanoProtocol.encode(event: 1))

        connectTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if case .connecting = self.phase {
                self.fail("连接火山实时语音超时")
            }
        }
    }

    func toggleMute() {
        isMuted.toggle()
        if isMuted {
            inputLevel = 0
            activeAudioLevel = 0
            level = 0
            db = -60
            bands = []
        }
    }

    func toggleReadAloud() {
        readsAloud.toggle()
        if !readsAloud {
            audio.stopPlayback()
            sentenceAudio.removeAll()
        }
    }

    func interrupt() {
        // 服务端不会因为本地停止播放就停止生成；在它这一轮结束前
        // 持续压住 550/350/352，否则打断后 TTS 马上又会续上。
        userInterrupted = true
        commandTask?.cancel()
        commandTask = nil
        commandMode = false
        awaitingSayHello = false
        sayHelloTimeout?.cancel()
        sayHelloTimeout = nil
        suppressAudio = true
        sentenceAudio.removeAll()
        audio.stopPlayback()
        if phase == .speaking || phase == .thinking {
            phase = .listening
        }

        interruptTimeout?.cancel()
        interruptTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.userInterrupted = false
        }
    }

    func stop() {
        UIApplication.shared.isIdleTimerDisabled = false
        sessionStarted = false
        callASR = VoiceCallASR()
        stopAudioObservers()
        commandTask?.cancel()
        commandTask = nil
        commandMode = false
        awaitingSayHello = false
        userInterrupted = false
        interruptTimeout?.cancel()
        interruptTimeout = nil
        sayHelloTimeout?.cancel()
        sayHelloTimeout = nil
        connectTimeout?.cancel()
        connectTimeout = nil
        idleTask?.cancel()
        idleTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        sendContinuation?.finish()
        sendContinuation = nil
        sendTask?.cancel()
        sendTask = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        audio.stop()
        phase = .ended
    }

    // MARK: - 系统音频中断与路由

    private func startAudioObservers() {
        guard audioObservers.isEmpty else { return }
        let center = NotificationCenter.default
        audioObservers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in self?.handleInterruption(note) }
        })
        audioObservers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in self?.handleRouteChange(note) }
        })
    }

    private func stopAudioObservers() {
        let center = NotificationCenter.default
        for token in audioObservers {
            center.removeObserver(token)
        }
        audioObservers.removeAll()
    }

    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else {
            return
        }

        switch type {
        case .began:
            audio.stopPlayback()
            audio.suspendCapture()
            if phase == .speaking || phase == .thinking {
                phase = .listening
            }
        case .ended:
            let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            guard options.contains(.shouldResume), isActive else { return }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let self, self.isActive else { return }
                try? self.audio.prepare()
                await self.startCaptureWithRetry()
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ note: Notification) {
        guard isActive,
              let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else {
            return
        }

        switch reason {
        case .oldDeviceUnavailable:
            // 蓝牙或耳机断开：切回扬声器，重新拿一次输入格式
            try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
            audio.stopPlayback()
            audio.suspendCapture()
            restartCaptureSoon()
        case .newDeviceAvailable:
            audio.suspendCapture()
            restartCaptureSoon()
        default:
            break
        }
    }

    private func restartCaptureSoon() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, self.isActive else { return }
            try? self.audio.prepare()
            await self.startCaptureWithRetry()
        }
    }

    // MARK: - 收发

    private func startSendLoop() {
        let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .unbounded)
        sendContinuation = continuation
        sendTask = Task { [weak self] in
            for await data in stream {
                guard let self, let socket = self.socket else { break }
                do {
                    try await socket.send(.data(data))
                } catch {
                    if Task.isCancelled { break }
                    self.fail(Self.describe(error, prefix: "发送失败"))
                    break
                }
            }
        }
    }

    private func startReceiveLoop() {
        guard let socket = socket else { return }
        // 收包和拆帧放到后台，避免实时语音的二进制帧在主线程排队卡界面
        receiveTask = Task.detached(priority: .userInitiated) { [weak self, socket] in
            while !Task.isCancelled {
                do {
                    let message = try await socket.receive()
                    let data: Data?
                    switch message {
                    case .data(let value):
                        data = value
                    case .string(let text):
                        data = text.data(using: .utf8)
                    @unknown default:
                        data = nil
                    }
                    guard let data, let frame = VolcanoProtocol.parse(data) else { continue }
                    await self?.handle(frame)
                } catch {
                    if !Task.isCancelled {
                        await self?.handleReceiveFailure(error)
                    }
                    break
                }
            }
        }
    }

    private func handleReceiveFailure(_ error: Error) {
        fail(Self.describe(error, prefix: "连接断开"))
    }

    private func enqueue(_ data: Data) {
        sendContinuation?.yield(data)
    }

    /// 输入与输出取较大值：用户说话时波动，AI 说话时也波动，静音时衰减
    private func recomputeAudioLevel() {
        let combined = max(inputLevel, outputLevel)
        activeAudioLevel += (combined - activeAudioLevel) * 0.45
        level = activeAudioLevel
        if combined < 0.02 {
            // 静音时慢慢落回安静基线
            activeAudioLevel *= 0.985
            level = activeAudioLevel
        }
    }

    private func sendAudio(_ data: Data) {
        guard sessionStarted, !data.isEmpty else { return }

        // 半双工：它说话时不要把麦克风送上去，否则扬声器的声音会被
        // 服务端 ASR 当成用户插话，导致自己的回答被切断后重新生成。
        let payload: Data
        if isMuted || phase == .speaking {
            payload = Data(repeating: 0, count: data.count)
        } else {
            payload = data
        }
        enqueue(VolcanoProtocol.audio(payload, sessionID: sessionID))
    }

    private func handle(_ frame: VolcanoFrame) {
        if frame.messageType == 0b1111 {
            let message = VolcanoProtocol.json(frame.payload)
                .flatMap { $0["error"] as? String }
                ?? String(data: frame.payload, encoding: .utf8)
                ?? "实时语音返回错误"
            fail(message)
            return
        }

        guard let event = frame.event else { return }

        switch event {
        case 50: // ConnectionStarted
            sendStartSession()

        case 150: // SessionStarted
            sessionStarted = true
            connectTimeout?.cancel()
            connectTimeout = nil
            phase = .listening
            Task { [weak self] in
                await self?.startCaptureWithRetry()
            }

        case 450: // 用户开口，先停掉本地播报
            guard sessionStarted, isActive else { return }
            commitVoiceTurn()
            callASR = VoiceCallASR()
            lastUtterance = ""
            pendingTurnUser = ""
            commandTask?.cancel()
            commandTask = nil
            commandMode = false
            awaitingSayHello = false
            userInterrupted = false
            interruptTimeout?.cancel()
            interruptTimeout = nil
            sayHelloTimeout?.cancel()
            sayHelloTimeout = nil
            suppressAudio = true
            sentenceAudio.removeAll()
            audio.stopPlayback()
            transcript = ""
            replyText = ""
            phase = .listening

        case 451: // ASRResponse
            guard sessionStarted, isActive else { return }
            let object = VolcanoProtocol.json(frame.payload)
            let results = object?["results"] as? [[String: Any]]
            let result = results?.first ?? [:]
            callASR.update(result)
            if let text = result["text"] as? String, !text.isEmpty {
                transcript = text
                phase = .listening
            }

        case 459: // ASREnded
            guard let text = callASR.end(), sessionStarted, isActive, !userInterrupted else { return }
            lastUtterance = text
            if let local = onFinalVoiceWork?(text) {
                lastWasCommand = true
                // 本地草稿不进入后续工具的语音上下文，也不开放「重试执行」。
                pendingTurnUser = ""
                speak(local)
                return
            }
            lastWasCommand = false
            pendingTurnUser = text
            if onVoiceQuery != nil, VoiceCommandRouter.shouldRoute(text) {
                runVoiceCommand(text)
            } else if replyText.isEmpty {
                phase = .thinking
            }

        case 553: // 文本问题确认
            replyText = ""
            phase = .thinking

        case 559: // 这一轮对话文本结束，先把上下文收好
            commitVoiceTurn()

        case 550: // 回复文本
            guard !commandMode, !userInterrupted else { return }
            if let object = VolcanoProtocol.json(frame.payload),
               let text = object["content"] as? String {
                suppressAudio = false
                replyText += text
                phase = .speaking
            }

        case 350: // 一句 TTS 开始
            guard !userInterrupted else { return }
            if awaitingSayHello {
                awaitingSayHello = false
                sayHelloTimeout?.cancel()
                sayHelloTimeout = nil
                commandMode = false
                suppressAudio = false
                sentenceAudio.removeAll()
            }
            guard !commandMode else { return }
            suppressAudio = false
            sentenceAudio.removeAll()
            phase = .speaking

        case 352: // TTS 音频
            if !suppressAudio, !commandMode, !userInterrupted, !frame.payload.isEmpty {
                sentenceAudio.append(frame.payload)
                phase = .speaking
            }

        case 351: // 一句 TTS 结束，整句交给播放器，避免 20ms 一断
            if !commandMode, !userInterrupted { flushSentenceAudio() }

        case 359: // 这一轮结束
            commitVoiceTurn()
            userInterrupted = false
            interruptTimeout?.cancel()
            interruptTimeout = nil
            guard !commandMode else { return }
            suppressAudio = false
            flushSentenceAudio()
            if audio.isPlaying {
                phase = .speaking
            } else {
                phase = .listening
            }

        case 153, 599: // SessionFailed / DialogCommonError
            let message = VolcanoProtocol.json(frame.payload)
                .flatMap { $0["message"] as? String }
                ?? "实时语音会话失败"
            fail(message)

        case 51, 52:
            fail("实时语音连接已断开")

        default:
            break
        }
    }

    private func commitVoiceTurn() {
        let user = pendingTurnUser.trimmingCharacters(in: .whitespacesAndNewlines)
        let assistant = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !assistant.isEmpty else { return }

        let turn = VoiceTurn(user: user, assistant: assistant)
        if recentTurns.last != turn {
            recentTurns.append(turn)
            if recentTurns.count > 3 {
                recentTurns.removeFirst(recentTurns.count - 3)
            }
        }
        pendingTurnUser = ""
    }

    /// 用户发现刚才那句其实是要 App 做事时，手动再走一次本地工具链
    func retryLastAsCommand() {
        let text = lastUtterance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canRetryCommand else { return }
        runVoiceCommand(text)
    }

    /// 这句是 App 指令：让服务端别自己答，交给本地工具链执行后再用同一套音色念出来
    private func runVoiceCommand(_ text: String) {
        lastWasCommand = true
        lastUtterance = text
        commandMode = true
        suppressAudio = true
        sentenceAudio.removeAll()
        audio.stopPlayback()
        replyText = ""
        phase = .thinking

        commandTask?.cancel()
        commandTask = Task { [weak self] in
            guard let self else { return }
            let answer = await self.onVoiceQuery?(text, self.voiceContext)
            guard !Task.isCancelled, self.isActive else { return }
            let trimmed = answer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                // 处理失败时让「重试」入口重新出现
                self.lastWasCommand = false
            }
            let reply = trimmed.isEmpty ? "这个我没处理成功，可以点上面的按钮再试一次。" : trimmed
            self.speak(reply)
        }
    }

    /// 界面按钮触发的短播报
    func say(_ text: String) {
        speak(text)
    }

    /// 用火山自己的 TTS 念本地生成的回答
    private func speak(_ text: String) {
        guard sessionStarted, !text.isEmpty else { return }
        // 服务端可能还在念它自己那版回答；先压住声音，等我们这句的 TTS 开始
        commandMode = true
        awaitingSayHello = true
        suppressAudio = true
        sentenceAudio.removeAll()
        replyText = text
        phase = .thinking

        // 事件 300（SayHello）可以带任意文本，让服务端用同一个音色念出来，
        // 并且会打断它正在念的那一段；事件 500 在会话空闲时实测不会触发 TTS。
        let payload: [String: Any] = ["content": text]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            enqueue(VolcanoProtocol.encode(event: 300, payload: data, sessionID: sessionID))
        }

        sayHelloTimeout?.cancel()
        sayHelloTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, !Task.isCancelled, self.awaitingSayHello else { return }
            self.awaitingSayHello = false
            self.commandMode = false
            self.suppressAudio = false
            if self.phase == .thinking { self.phase = .listening }
        }
    }

    private func sendStartSession() {
        // 语音专用 system prompt：只说你是什么、工具怎么走，不注入性格/句数/话术
        var voiceRole = """
        你是「鲸」，中文语音助手。用口语回答，内容按需要讲清楚，适合被念出来即可；不要念 Markdown、编号或来源列表。
        遇到要查实时事实（天气 / 股价 / 资讯 / 榜单 / 开源项目 / GitHub / 活动步数）或要操作 App（待办、日记、提醒、日程）的口语请求时，App 会自动把这句话交给带工具的本地助手执行，结果再由你用同样的音色念出来；你不需要假装已经完成，也不要编造数据。普通聊天直接回答。
        """

        let dynamicContext = liveContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dynamicContext.isEmpty {
            voiceRole += "\n\n" + dynamicContext
        }

        let config: [String: Any] = [
            "asr": [
                "audio_info": [
                    "format": "pcm",
                    "sample_rate": 16000,
                    "channel": 1
                ],
                "extra": [
                    "end_smooth_window_ms": 1500,
                    "enable_custom_vad": false,
                    "enable_asr_twopass": false
                ]
            ],
            "dialog": [
                "bot_name": "鲸",
                "system_role": voiceRole,
                "speaking_style": "自然、口语化",
                "dialog_id": "",
                "extra": [
                    "model": "1.2.1.1",
                    "input_mod": "keep_alive",
                    "enable_volc_websearch": false,
                    "enable_music": false,
                    "enable_loudness_norm": false,
                    "enable_conversation_truncate": false,
                    "enable_user_query_exit": false
                ]
            ],
            "tts": [
                "speaker": "zh_female_vv_jupiter_bigtts",
                "audio_config": [
                    "channel": 1,
                    "format": "pcm_s16le",
                    "sample_rate": 24000
                ],
                "extra": [
                    "tts_2.0_model": ""
                ]
            ]
        ]

        guard let payload = try? JSONSerialization.data(withJSONObject: config) else {
            fail("实时语音配置生成失败")
            return
        }
        enqueue(VolcanoProtocol.encode(event: 100, payload: payload, sessionID: sessionID))
    }

    private func flushSentenceAudio() {
        guard !sentenceAudio.isEmpty else { return }
        if readsAloud { audio.enqueue(sentenceAudio) }
        sentenceAudio.removeAll(keepingCapacity: true)
    }

    private func handlePlaybackIdle() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled, !self.audio.isPlaying else { return }
            if case .speaking = self.phase {
                self.phase = .listening
            }
        }
    }

    private func reset() {
        UIApplication.shared.isIdleTimerDisabled = true
        callASR = VoiceCallASR()
        commandTask?.cancel()
        commandTask = nil
        commandMode = false
        awaitingSayHello = false
        userInterrupted = false
        lastUtterance = ""
        lastWasCommand = false
        recentTurns.removeAll()
        pendingTurnUser = ""
        interruptTimeout?.cancel()
        interruptTimeout = nil
        sayHelloTimeout?.cancel()
        sayHelloTimeout = nil
        sessionID = UUID().uuidString
        sessionStarted = false
        suppressAudio = false
        sentenceAudio.removeAll()
        transcript = ""
        replyText = ""
        errorMessage = nil
        level = 0
        inputLevel = 0
        outputLevel = 0
        activeAudioLevel = 0
        db = -60
        pitch = 0.5
        bands = []
        isMuted = false
    }

    private func requestMicrophone() async -> Bool {
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        default:
            return await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    private func startCaptureWithRetry() async {
        switch phase {
        case .ended, .failed:
            return
        default:
            break
        }

        do {
            try audio.startCapture()
            return
        } catch {
            // 路由/蓝牙刚切换时输入格式可能还没稳定，250ms 后再试一次
            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        switch phase {
        case .ended, .failed:
            return
        default:
            break
        }

        do {
            try audio.startCapture()
        } catch {
            fail("麦克风启动失败：\(FriendlyError.text(error))")
        }
    }

    private func fail(_ message: String) {
        UIApplication.shared.isIdleTimerDisabled = false
        stopAudioObservers()
        commandTask?.cancel()
        commandTask = nil
        commandMode = false
        awaitingSayHello = false
        userInterrupted = false
        interruptTimeout?.cancel()
        interruptTimeout = nil
        sayHelloTimeout?.cancel()
        sayHelloTimeout = nil
        errorMessage = message
        phase = .failed(message)
        connectTimeout?.cancel()
        connectTimeout = nil
        receiveTask?.cancel()
        receiveTask = nil
        idleTask?.cancel()
        idleTask = nil
        sentenceAudio.removeAll()
        sendContinuation?.finish()
        sendContinuation = nil
        sendTask?.cancel()
        sendTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        audio.stop()
    }
}

// MARK: - 音频

@MainActor
private final class VolcanoAudioIO {
    private let engine = AVAudioEngine()
    private let pcmPlayer = VolcanoPCMPlayer()
    private var capture: VolcanoAudioCapture?
    private var prepared = false
    private var capturing = false

    var onChunk: ((Data) -> Void)?
    var onLevel: ((Double) -> Void)?
    var onOutputLevel: ((Double) -> Void)?
    var onPitch: ((Double) -> Void)?
    var onBands: (([Double]) -> Void)?
    var onPlaybackIdle: (() -> Void)?

    var isPlaying: Bool { pcmPlayer.isPlaying }

    func prepare() throws {
        guard !prepared else { return }
        pcmPlayer.onIdle = { [weak self] in self?.onPlaybackIdle?() }
        pcmPlayer.onLevel = { [weak self] value in self?.onOutputLevel?(value) }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, .allowBluetooth]
        )
        try session.setActive(true)
        if session.currentRoute.outputs.contains(where: { $0.portType == .builtInReceiver }) {
            try? session.overrideOutputAudioPort(.speaker)
        }
        prepared = true
    }

    func startCapture() throws {
        guard prepared, !capturing else { return }
        let input = engine.inputNode
        var inputFormat = input.inputFormat(forBus: 0)

        if inputFormat.sampleRate <= 0 || inputFormat.channelCount == 0 {
            // 不要用猜的格式去 installTap：格式和硬件不一致会抛 ObjC 异常。
            // 先重新激活一次会话再查，仍无效就交给上层延迟重试/报错。
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false)
            try? session.setActive(true)
            inputFormat = input.inputFormat(forBus: 0)
        }

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw VolcanoAudioError.badInputFormat
        }

        let outputFormat = AVAudioFormat(
            standardFormatWithSampleRate: 16000,
            channels: 1
        )!
        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw VolcanoAudioError.converterUnavailable
        }

        let capture = VolcanoAudioCapture(
            converter: converter,
            outputFormat: outputFormat,
            onChunk: { [weak self] data in
                Task { @MainActor in self?.onChunk?(data) }
            },
            onLevel: { [weak self] value in
                Task { @MainActor in self?.onLevel?(value) }
            },
            onPitch: { [weak self] value in
                Task { @MainActor in self?.onPitch?(value) }
            },
            onBands: { [weak self] value in
                Task { @MainActor in self?.onBands?(value) }
            }
        )
        self.capture = capture

        if engine.isRunning {
            engine.stop()
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            capture.process(buffer)
        }

        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            self.capture = nil
            throw error
        }
        capturing = true
    }

    func enqueue(_ pcm: Data) {
        pcmPlayer.enqueue(pcm)
    }

    func stopPlayback() {
        pcmPlayer.stop()
    }

    func suspendCapture() {
        if capturing {
            engine.inputNode.removeTap(onBus: 0)
            capturing = false
        }
        capture = nil
        if engine.isRunning {
            engine.stop()
        }
        // 中断结束后需要重新 setCategory / setActive，prepare() 会重新走一遍
        prepared = false
    }

    func stop() {
        suspendCapture()
        pcmPlayer.stop()
        prepared = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// 把服务端 24k s16le PCM 加上 WAV 头，用 AVAudioPlayer 顺序播放。
@MainActor
private final class VolcanoPCMPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var queue: [Data] = []
    var onIdle: (() -> Void)?
    /// 每段 PCM 的 RMS 归一化电平（0…1）
    var onLevel: ((Double) -> Void)?

    var isPlaying: Bool { player != nil || !queue.isEmpty }

    func enqueue(_ pcm: Data) {
        guard !pcm.isEmpty else { return }
        queue.append(pcm)
        emitLevel(for: pcm)
        playNextIfIdle()
    }

    func stop() {
        queue.removeAll()
        player?.stop()
        player = nil
        onLevel?(0)
    }

    /// 16-bit 小端单声道 PCM → RMS → 0…1
    private func emitLevel(for pcm: Data) {
        let sampleCount = pcm.count / 2
        guard sampleCount > 0 else { return }
        var sum: Double = 0
        pcm.withUnsafeBytes { raw in
            for index in 0..<sampleCount {
                let sample = raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)
                let value = Double(sample) / 32768
                sum += value * value
            }
        }
        let rms = sqrt(sum / Double(sampleCount))
        onLevel?(min(1, rms * 7))
    }

    private func playNextIfIdle() {
        guard player == nil, !queue.isEmpty else { return }
        let pcm = queue.removeFirst()
        guard let wav = Self.wavData(pcm),
              let player = try? AVAudioPlayer(data: wav) else {
            playNextIfIdle()
            return
        }
        player.delegate = self
        player.volume = 1.0
        self.player = player
        player.play()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.player = nil
            self.playNextIfIdle()
            if self.player == nil && self.queue.isEmpty {
                self.onIdle?()
            }
        }
    }

    private static func wavData(_ pcm: Data) -> Data? {
        guard pcm.count >= 2 else { return nil }
        let sampleRate: UInt32 = 24000
        let channels: UInt16 = 1
        let bits: UInt16 = 16
        let dataSize = UInt32(pcm.count)
        let byteRate = sampleRate * UInt32(channels) * UInt32(bits / 8)
        let blockAlign = channels * (bits / 8)

        var data = Data()
        data.append(contentsOf: Array("RIFF".utf8))
        appendLE(36 + dataSize, to: &data)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendLE(UInt32(16), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(channels, to: &data)
        appendLE(sampleRate, to: &data)
        appendLE(byteRate, to: &data)
        appendLE(blockAlign, to: &data)
        appendLE(bits, to: &data)
        data.append(contentsOf: Array("data".utf8))
        appendLE(dataSize, to: &data)
        data.append(pcm)
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
}

private enum VolcanoAudioError: LocalizedError {
    case badInputFormat
    case converterUnavailable

    var errorDescription: String? {
        switch self {
        case .badInputFormat: return "麦克风输入格式不可用"
        case .converterUnavailable: return "音频转换器初始化失败"
        }
    }
}

private enum VolcanoTestError: LocalizedError {
    case timeout

    var errorDescription: String? { "连接超时" }
}

/// 输入 tap 在音频线程回调，只做格式转换和切片；
/// 切片通过闭包交给主线程发 WebSocket。
private final class VolcanoAudioCapture: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let onChunk: (Data) -> Void
    private let onLevel: (Double) -> Void
    private let onPitch: (Double) -> Void
    private let onBands: ([Double]) -> Void

    private var remainder = Data()
    /// 频谱分析节流（~15Hz）+ 降采样，避免音频线程每帧全量跑 12 路 Goertzel
    private let spectrumGate = SpectrumThrottleGate()
    private var smoothedPitch: Double = 0.5

    init(
        converter: AVAudioConverter,
        outputFormat: AVAudioFormat,
        onChunk: @escaping (Data) -> Void,
        onLevel: @escaping (Double) -> Void,
        onPitch: @escaping (Double) -> Void,
        onBands: @escaping ([Double]) -> Void
    ) {
        self.converter = converter
        self.outputFormat = outputFormat
        self.onChunk = onChunk
        self.onLevel = onLevel
        self.onPitch = onPitch
        self.onBands = onBands
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return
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

        let produced: Bool
        switch status {
        case .haveData, .inputRanDry:
            produced = true
        default:
            produced = false
        }

        if produced,
           output.frameLength > 0,
           let channel = output.floatChannelData?[0] {
            let frames = Int(output.frameLength)
            var samples = [Int16](repeating: 0, count: frames)
            for index in 0..<frames {
                let value = max(-1, min(1, channel[index]))
                samples[index] = Int16(value * 32_767)
            }
            samples.withUnsafeBufferPointer { buffer in
                remainder.append(Data(buffer: buffer))
            }
            while remainder.count >= 640 {
                onChunk(Data(remainder.prefix(640)))
                remainder.removeFirst(640)
            }
        }

        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        // 音频线程只在节流放行时才算频谱：步长降采样到 256 点、系数查预计算表
        guard spectrumGate.allow(at: ProcessInfo.processInfo.systemUptime) else { return }
        let raw = Array(UnsafeBufferPointer(start: channel, count: count))
        let frame = AudioSpectrum.analyze(
            samples: AudioSpectrum.downsample(raw),
            sampleRate: buffer.format.sampleRate
        )

        onLevel(frame.level)
        onBands(frame.bands)
        smoothedPitch += (frame.pitch - smoothedPitch) * 0.22
        onPitch(smoothedPitch)
    }
}
