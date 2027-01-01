import Foundation
import Speech
import AVFoundation
import Observation

@MainActor
@Observable
final class SpeechRecognizer {
    var isRecording = false
    var transcript = ""
    var errorMessage: String?
    /// 错误对应的下一步动作：权限 → 去设置 / 网络 → 重试 / 服务端 → 稍后再试。
    var errorRecovery: UserFacingRecovery = .none
    /// 0…1 的实时输入电平（低通平滑），波形靠它起伏
    var level: Double = 0
    /// -60…0 的实时 dB
    var inputDB: Double = -60
    /// 0…1 的主导声调（过零率估算），环形波形靠它在对应弧段拉长高光
    var pitch: Double = 0.5
    /// 12 路频带能量，0…1
    var bands: [Double] = []
    /// 波形专用：与 level 同义，语义更明确
    var inputLevel: Double { level }

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let audioEngine = AVAudioEngine()

    /// 识别请求会在中途换新（说一句话停顿久了，Apple 会返回 isFinal），
    /// 音频线程和主线程都要碰它，所以用锁包起来
    private final class RequestBox: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?

        func set(_ newValue: SFSpeechAudioBufferRecognitionRequest?) {
            lock.lock()
            request = newValue
            lock.unlock()
        }

        func append(_ buffer: AVAudioPCMBuffer) {
            lock.lock()
            request?.append(buffer)
            lock.unlock()
        }

        func end() {
            lock.lock()
            request?.endAudio()
            lock.unlock()
        }
    }

    private let box = RequestBox()
    private var task: SFSpeechRecognitionTask?
    private var taskToken = 0
    /// 授权是异步的：按住说话可能在权限弹框还没回来时就松手了。
    /// stop() 递增它，让那次迟到的 start() 直接放弃，避免松手后麦克风还开着。
    private var startToken = 0
    private var tapInstalled = false
    private var sessionActive = false
    /// 音频 tap 的频谱节流（~15Hz），避免每帧全量 Goertzel
    private let spectrumGate = SpectrumThrottleGate()

    /// 火山流式识别：配置了凭证就并行跑，Apple Speech 始终保留作兜底。
    private var volcanoClient: VolcanoASRClient?
    private var volcanoFinalTask: Task<String?, Never>?
    private var finalizeTask: Task<String, Never>?
    private var finalizeGeneration = 0
    private var pcmConverter: VolcanoPCM16Converter?
    private var volcanoPartial = ""
    /// 松手后正在等火山最终结果；界面可显示「正在整理文字…」
    private(set) var isFinalizing = false
    /// 火山不可用时只提示一次，不进入 errorMessage、不阻塞按住说话。
    private(set) var notice: String?
    private static var didShowVolcanoNotice = false

    private var startedAt = Date()
    private var lastVoiceAt = Date()
    private var silenceTask: Task<Void, Never>?
    /// 已经说完、被 Apple 判为 final 的部分，后面再说的接在它后面
    private var committed = ""
    /// 当前这一段识别任务的最后一条 partial，用来判断 Apple 是否偷偷开了新一段
    private var lastPartial = ""
    private var lastPartialAt = Date.distantPast
    /// 仅免提通话开启。普通按住说话、速记等继续使用原来的即时兜底。
    var waitForCallFinal = false
    private(set) var hasConfirmedFinal = false
    private var waitingForApple = false
    private var joinedPartial = false

    /// 说完这么久没人说话才收尾。太短会出现「话还没说完就发出去了」
    var silenceInterval: TimeInterval = 2.5
    /// 一直没开口的话最多等这么久
    private let emptyTimeout: TimeInterval = 12

    func start() async {
        guard !isRecording else { return }

        startToken += 1
        let token = startToken

        let authorized = await requestAuthorization()
        // 等待授权期间用户已经松手 / 关掉页面：这次启动作废
        guard token == startToken else { return }
        guard authorized else {
            setError(UserFacingCopy.speechPermission())
            return
        }
        let appleAvailable = recognizer?.isAvailable ?? false
        // Apple 识别不可用时，只要配了火山凭证也继续：文字由火山在松手后给。
        guard appleAvailable || VolcanoConfig.isConfigured else {
            setError(UserFacingCopy.speechUnavailable())
            return
        }

        stop()
        finalizeGeneration += 1
        finalizeTask?.cancel()
        finalizeTask = nil
        volcanoFinalTask?.cancel()
        volcanoFinalTask = nil
        volcanoClient?.cancel()
        volcanoClient = nil
        volcanoPartial = ""
        transcript = ""
        committed = ""
        lastPartial = ""
        hasConfirmedFinal = false
        joinedPartial = false
        waitingForApple = false
        lastPartialAt = Date.distantPast
        errorMessage = nil
        errorRecovery = .none

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            sessionActive = true

            beginTask()

            let input = audioEngine.inputNode
            let format = input.inputFormat(forBus: 0)
            // 火山和 Apple 并行：Apple 负责录音时的实时文字与兜底，
            // 火山负责松手后更准的最终结果。任何一个失败都不影响按住说话。
            let volcano = makeVolcanoClient()
            pcmConverter = volcano == nil ? nil : VolcanoPCM16Converter(inputFormat: format)
            let converter = pcmConverter
            // 音频线程只按 ~15Hz 做一次频谱分析，其余 tap 回调直接返回：
            // 64 根波形柱不需要 47Hz 的原始帧率，省下的 CPU 全用来降温。
            let gate = spectrumGate
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                guard let self else { return }
                self.box.append(buffer)
                if let converter, let volcano, let pcm = converter.convert(buffer) {
                    volcano.append(pcm)
                }

                guard gate.allow(at: ProcessInfo.processInfo.systemUptime) else { return }
                guard let channel = buffer.floatChannelData?[0] else { return }
                let frames = Int(buffer.frameLength)
                guard frames > 0 else { return }

                // 步长降采样到 256 点再算音高 + 12 路 Goertzel，结果再回主线程
                let raw = Array(UnsafeBufferPointer(start: channel, count: frames))
                let samples = AudioSpectrum.downsample(raw)
                let frame = AudioSpectrum.analyze(
                    samples: samples,
                    sampleRate: buffer.format.sampleRate
                )
                Task { @MainActor in
                    self.applySpectrum(frame)
                }
            }
            tapInstalled = true
            spectrumGate.reset()

            audioEngine.prepare()
            try audioEngine.start()

            startedAt = Date()
            lastVoiceAt = Date()
            isRecording = true
            startSilenceMonitor()
        } catch {
            // 录音起不来是系统/音频层的临时问题：给人话 + 「再试一次」，不直出错误原文。
            setError(UserFacingCopy.speechFailure(error))
            finishRecording()
        }
    }

    private func setError(_ message: UserFacingMessage) {
        errorMessage = message.text
        errorRecovery = message.recovery
    }

    /// 火山已配置才建连接；凭证复用设置页「火山实时语音」那一组。
    private func makeVolcanoClient() -> VolcanoASRClient? {
        guard VolcanoConfig.isConfigured,
              VolcanoASRHealth.isAvailable,
              let appID = VolcanoConfig.appID,
              let accessToken = VolcanoConfig.accessToken else {
            return nil
        }
        let client = VolcanoASRClient(
            appID: appID,
            accessToken: accessToken,
            requireFinalText: waitForCallFinal,
            onPartial: { [weak self] text in
                Task { @MainActor in self?.volcanoPartial = text }
            },
            onFailure: { [weak self] in
                Task { @MainActor in self?.handleVolcanoFailure() }
            }
        )
        client.start()
        return client
    }

    /// 静默回退：Apple Speech 一直在跑，这里只记一次轻提示。
    private func handleVolcanoFailure() {
        volcanoClient = nil
        VolcanoASRHealth.noteFailure()
        guard !Self.didShowVolcanoNotice else { return }
        Self.didShowVolcanoNotice = true
        notice = "火山语音不可用，已用本机识别"
    }

    func consumeNotice() -> String? {
        defer { notice = nil }
        return notice
    }

    /// 新建一个识别任务，音频流不断，文字接着上一段
    private func beginTask() {
        guard let recognizer else { return }

        taskToken += 1
        let token = taskToken

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        box.set(request)

        task?.cancel()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, token == self.taskToken else { return }
                if !self.isRecording {
                    guard self.waitingForApple else { return }
                    // endAudio 后的最终结果可以修正停录前那一帧临时字幕。
                    if let result, result.isFinal {
                        let last = result.bestTranscription.formattedString
                        self.transcript = self.committed + last
                        self.hasConfirmedFinal = !self.joinedPartial && !last.isEmpty
                        self.waitingForApple = false
                    } else if error != nil {
                        self.waitingForApple = false
                    }
                    return
                }

                if let result {
                    self.hasConfirmedFinal = false
                    let partial = result.bestTranscription.formattedString
                    let now = Date()
                    let gap = now.timeIntervalSince(self.lastPartialAt)

                    // 有时 Apple 停顿后不返回 final，而是直接从新一段开始给 partial。
                    // 这时如果不把上一段并进 committed，之前说的话就会被新 partial 整段替换。
                    let extendsPrevious = self.isSameSegment(self.lastPartial, partial)
                    if !self.lastPartial.isEmpty, !extendsPrevious, gap > 0.6 {
                        if !self.committed.hasSuffix(self.lastPartial) {
                            self.committed += self.lastPartial
                            self.joinedPartial = true
                        }
                        self.lastPartial = ""
                    }

                    let full = self.committed + partial
                    self.lastPartial = partial
                    self.lastPartialAt = now

                    if full != self.transcript {
                        self.transcript = full
                        self.lastVoiceAt = Date()
                    }

                    if result.isFinal {
                        self.hasConfirmedFinal = !self.joinedPartial && !partial.isEmpty
                        // Apple 以为说完了：把这段存下来，接着听下一段
                        self.committed = full
                        self.lastPartial = ""
                        self.lastPartialAt = now
                        self.transcript = full
                        self.lastVoiceAt = Date()
                        self.beginTask()
                        return
                    }
                }

                if error != nil {
                    // Apple 中途失败时，只要火山还活着就继续录：让火山在松手后给文字，
                    // 别提前把录音收掉。
                    if self.volcanoClient == nil {
                        self.finishRecording()
                    }
                }
            }
        }
    }

    /// 停止录音并返回当前识别结果
    @discardableResult
    func stop() -> String {
        // 让还在等权限的 start() 作废
        startToken += 1
        finishRecording()
        return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 松手后的最终文字：火山成功用火山，失败/超时用 Apple 当场结果。
    /// 火山客户端自己有 1.4 秒上限，所以这里不会长时间阻塞。
    @discardableResult
    func stopAndFinalize() async -> String {
        stop()
        return await finalTranscript()
    }

    func finalTranscript() async -> String {
        // onChange 和「说完了」可能同时触发：共用一个收尾任务，避免 Apple 结果抢先。
        if let finalizeTask {
            return await finalizeTask.value
        }
        finalizeGeneration += 1
        let generation = finalizeGeneration
        let task = Task { [weak self] in
            guard let self else { return "" }
            return await self.performFinalTranscript()
        }
        finalizeTask = task
        let text = await task.value
        if finalizeGeneration == generation {
            finalizeTask = nil
        }
        return text
    }

    private func performFinalTranscript() async -> String {
        if waitForCallFinal && waitingForApple {
            let token = taskToken
            // Apple 可能在 endAudio 后才给 isFinal。短暂等待，超时保留聊天兜底但不允许建草稿。
            for _ in 0..<10 {
                guard waitingForApple, token == taskToken, !Task.isCancelled else { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            guard token == taskToken, !Task.isCancelled else { return "" }
            waitingForApple = false
            taskToken += 1
            task?.cancel()
            task = nil
        }
        let apple = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let task = volcanoFinalTask else { return apple }
        volcanoFinalTask = nil
        isFinalizing = true
        defer { isFinalizing = false }

        let volcanoText = await task.value
        guard !Task.isCancelled else { return apple }
        let volcanoTrimmed = volcanoText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolved = VoiceTranscriptResolver.resolve(volcano: volcanoText, apple: apple)
        if !volcanoTrimmed.isEmpty {
            VolcanoASRHealth.noteSuccess()
            hasConfirmedFinal = true
        }
        if !resolved.isEmpty { transcript = resolved }
        return resolved
    }

    private func finishRecording() {
        // 先把火山会话交出去收尾：末包 + 等 final，松手后由 finalTranscript() 取。
        if let client = volcanoClient {
            volcanoClient = nil
            volcanoFinalTask = Task { await client.finish() }
        }
        pcmConverter = nil

        silenceTask?.cancel()
        silenceTask = nil
        spectrumGate.reset()
        level = 0
        inputDB = -60
        pitch = 0.5
        bands = []

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        // 不论引擎是否跑起来过，只要装过 tap 就必须摘掉，
        // 否则下一次 installTap 会抛 ObjC 异常直接崩溃
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }

        waitingForApple = waitForCallFinal && isRecording && task != nil && !hasConfirmedFinal
        box.end()
        box.set(nil)
        if !waitingForApple {
            taskToken += 1
            task?.cancel()
            task = nil
        }
        isRecording = false

        // 只有真正启动过录音会话才去停它；否则会把正在播的音乐一起掐掉
        if sessionActive {
            sessionActive = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// 判断两条 partial 是否还是同一段话：忽略标点和空白后，看是否有足够长的公共前缀。
    /// 用前缀判断是为了避免 Apple 在句子里补标点时，被误判成新的一段而重复拼接。
    private func isSameSegment(_ old: String, _ new: String) -> Bool {
        func normalized(_ text: String) -> [Unicode.Scalar] {
            text.unicodeScalars.filter { scalar in
                !CharacterSet.whitespacesAndNewlines.contains(scalar)
                    && !CharacterSet.punctuationCharacters.contains(scalar)
            }
        }

        let lhs = normalized(old)
        let rhs = normalized(new)
        guard !lhs.isEmpty, !rhs.isEmpty else { return true }

        let shared = min(lhs.count, rhs.count)
        if lhs.prefix(shared).elementsEqual(rhs.prefix(shared)) { return true }

        var common = 0
        while common < shared, lhs[common] == rhs[common] {
            common += 1
        }
        return common >= max(2, shared / 2)
    }

    private func applySpectrum(_ frame: AudioSpectrumFrame) {
        // 上升快、回落慢：峰值能立刻顶上去，安静时平滑衰减，波形不会抖
        let smoothing = frame.level > level ? 0.65 : 0.12
        level += (frame.level - level) * smoothing
        inputDB += (frame.db - inputDB) * smoothing
        pitch += (frame.pitch - pitch) * 0.35
        bands = AudioSpectrum.smooth(previous: bands, next: frame.bands, attack: 0.5, release: 0.16)
        if frame.level > 0.06 { lastVoiceAt = Date() }
    }

    /// 说完了就自动收尾：有内容且安静足够久，或者开了口一直没人说话
    private func startSilenceMonitor() {
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let self, self.isRecording else { return }

                let quiet = Date().timeIntervalSince(self.lastVoiceAt)
                let elapsed = Date().timeIntervalSince(self.startedAt)
                let spokeSomething = !self.transcript.isEmpty || !self.volcanoPartial.isEmpty

                if spokeSomething && quiet > self.silenceInterval {
                    self.finishRecording()
                    return
                }
                if !spokeSomething && elapsed > self.emptyTimeout {
                    self.finishRecording()
                    return
                }
            }
        }
    }

    private func requestAuthorization() async -> Bool {
        let speechStatus = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}
