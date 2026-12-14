import Foundation
import AVFoundation
import Observation

// MARK: - 提供方选择

enum SpeechEngine: String, Equatable, Sendable {
    case volcano
    case iflytek
    case system

    var displayName: String {
        switch self {
        case .volcano: return "火山合成"
        case .iflytek: return "讯飞合成"
        case .system: return "系统朗读"
        }
    }
}

/// 朗读提供方顺序：讯飞（有 Key）→ 火山（已配置）→ 系统。
struct SpeechEnginePlan: Equatable, Sendable {
    let engines: [SpeechEngine]

    static func resolve(volcanoConfigured: Bool, iflytekConfigured: Bool) -> SpeechEnginePlan {
        var engines: [SpeechEngine] = []
        if iflytekConfigured { engines.append(.iflytek) }
        if volcanoConfigured { engines.append(.volcano) }
        engines.append(.system)
        return SpeechEnginePlan(engines: engines)
    }

    static var current: SpeechEnginePlan {
        resolve(
            volcanoConfigured: VolcanoConfig.isConfigured && VolcanoTTSHealth.isAvailable,
            iflytekConfigured: IFlytekCredentials.load() != nil
        )
    }

    var summary: String { engines.first?.displayName ?? SpeechEngine.system.displayName }
}

protocol SpeechSynthesizing: Sendable {
    func synthesize(_ text: String) async throws -> Data
}

struct VolcanoSpeechSynthesizer: SpeechSynthesizing {
    let appID: String
    let accessToken: String

    func synthesize(_ text: String) async throws -> Data {
        try await VolcanoTTS.synthesize(text, appID: appID, accessToken: accessToken)
    }
}

struct IFlytekSpeechSynthesizer: SpeechSynthesizing {
    let credentials: IFlytekCredentials

    func synthesize(_ text: String) async throws -> Data {
        try await IFlytekTTS.synthesize(text, credentials: credentials)
    }
}

/// 按顺序尝试合成；某个引擎失败就换下一个。`.system` 表示交给系统朗读。
enum SpeechSynthesisFallback {
    static func firstWorking(
        text: String,
        engines: [SpeechEngine],
        synthesize: @Sendable (SpeechEngine, String) async throws -> Data?
    ) async -> (engine: SpeechEngine, audio: Data?)? {
        for engine in engines {
            if engine == .system { return (engine, nil) }
            do {
                if let audio = try await synthesize(engine, text), !audio.isEmpty {
                    return (engine, audio)
                }
            } catch {
                // 用户停止朗读时不要继续试下一个引擎。
                if Task.isCancelled { return nil }
                continue
            }
        }
        return nil
    }
}

/// 有讯飞凭证就优先讯飞合成（默认 x4_yezi），其次火山，最后系统朗读。
/// 长回答按句合成、边合成边播，第一句不用等整段。
@MainActor
@Observable
final class SpeechSpeaker: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var synthesis: Task<Void, Never>?
    private var pendingText = ""
    private var playbackContinuation: CheckedContinuation<Bool, Never>?

    private var streamTask: Task<Void, Never>?
    private var streamQueue: [String] = []
    private var streamBuffer = ""
    private var streamOpen = false
    private var streamUsesSystem = false
    private var streamToken = 0

    private(set) var isSpeaking = false
    /// 已请求朗读、但第一段音频还没开始
    private(set) var isPreparing = false
    private(set) var isPaused = false
    /// 当前在读的原文，用来判断长按的是不是同一条
    private(set) var currentText = ""

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// 设置页「测试火山合成」成功后直接播放已经合成好的音频。
    func playPreview(_ audio: Data) {
        guard !audio.isEmpty else { return }
        stop()
        AudioSession.activatePlayback()
        isSpeaking = true
        isPreparing = false
        isPaused = false
        synthesis = Task { [weak self] in
            guard let self else { return }
            _ = await self.playAndWait(audio)
            self.resetSpeakingState()
        }
    }

    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        stop()
        AudioSession.activatePlayback()
        pendingText = text
        currentText = text

        let plan = SpeechEnginePlan.current
        guard plan.engines.first != .system else {
            speakWithSystem(text)
            return
        }

        isSpeaking = true
        isPreparing = true
        isPaused = false
        let providers = makeProviders()
        synthesis = Task { [weak self] in
            guard let self else { return }
            let chunks = IFlytekTTS.chunks(of: text)
            var remaining = plan.engines

            for (index, chunk) in chunks.enumerated() {
                if Task.isCancelled { return }
                let outcome = await SpeechSynthesisFallback.firstWorking(
                    text: chunk,
                    engines: remaining,
                    synthesize: { engine, value in
                        guard let provider = providers[engine] else { return nil }
                        return try await provider.synthesize(value)
                    }
                )
                if Task.isCancelled { return }
                guard let outcome else {
                    self.resetSpeakingState()
                    self.speakWithSystem(chunks[index...].joined())
                    return
                }

                if let chosen = remaining.firstIndex(of: outcome.engine) {
                    remaining = Array(remaining[chosen...])
                }

                guard let audio = outcome.audio else {
                    // 前面都失败，退回系统朗读：把剩下的文字一次念完
                    self.resetSpeakingState()
                    self.speakWithSystem(chunks[index...].joined())
                    return
                }

                if Task.isCancelled { return }
                self.isPreparing = false
                let finished = await self.playAndWait(audio)
                if !finished {
                    self.resetSpeakingState()
                    return
                }
            }

            if !Task.isCancelled { self.resetSpeakingState() }
        }
    }

    // MARK: - 通话模式：边生成边按句朗读

    /// 开始接收流式文本，第一句完整后就开始合成，不用等整段回答
    func beginStream() {
        stop()
        AudioSession.activatePlayback()
        streamToken += 1
        streamQueue.removeAll()
        streamBuffer = ""
        streamOpen = true
        currentText = ""
        isSpeaking = false

        let plan = SpeechEnginePlan.current
        guard plan.engines.first != .system else {
            streamUsesSystem = true
            return
        }
        streamUsesSystem = false
        startStreamWorker(plan: plan, token: streamToken)
    }

    func feedStream(_ chunk: String) {
        guard streamOpen else { return }
        if !chunk.isEmpty { isSpeaking = true }
        currentText += chunk
        streamBuffer += chunk
        if streamUsesSystem {
            // 已经退回系统朗读：后续每凑齐一句就交给系统，通话里别静音。
            drainCompleteSentences()
            let text = streamQueue.joined()
            streamQueue.removeAll()
            if !text.isEmpty { speakWithSystem(text) }
            return
        }
        drainCompleteSentences()
    }

    func endStream() {
        guard streamOpen else { return }
        streamOpen = false

        if streamUsesSystem {
            streamTask?.cancel()
            streamTask = nil
            flushStreamToSystem()
            streamUsesSystem = false
            return
        }

        drainCompleteSentences(force: true)
        if streamQueue.isEmpty && streamTask == nil {
            isSpeaking = false
        }
    }

    private func drainCompleteSentences(force: Bool = false) {
        while let index = streamBuffer.firstIndex(where: { "。！？!?；\n".contains($0) }) {
            let end = streamBuffer.index(after: index)
            let sentence = String(streamBuffer[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            streamBuffer.removeSubrange(..<end)
            if !sentence.isEmpty { streamQueue.append(sentence) }
        }

        if force {
            let tail = streamBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            streamBuffer = ""
            if !tail.isEmpty { streamQueue.append(tail) }
        }
    }

    private func flushStreamToSystem() {
        drainCompleteSentences(force: true)
        let text = streamQueue.joined()
        streamQueue.removeAll()
        streamBuffer = ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            isSpeaking = false
        } else {
            speakWithSystem(text)
        }
    }

    private func startStreamWorker(plan: SpeechEnginePlan, token: Int) {
        streamTask?.cancel()
        let providers = makeProviders()
        streamTask = Task { [weak self] in
            guard let self else { return }
            var remaining = plan.engines

            while !Task.isCancelled {
                if self.streamQueue.isEmpty {
                    if !self.streamOpen { break }
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    continue
                }

                let sentence = self.streamQueue.removeFirst()
                let outcome = await SpeechSynthesisFallback.firstWorking(
                    text: sentence,
                    engines: remaining,
                    synthesize: { engine, value in
                        guard let provider = providers[engine] else { return nil }
                        return try await provider.synthesize(value)
                    }
                )
                if Task.isCancelled { break }
                guard let outcome else {
                    // 全部失败：剩下的交给系统朗读，别让通话没声音
                    self.streamQueue.insert(sentence, at: 0)
                    self.streamUsesSystem = true
                    self.flushStreamToSystem()
                    break
                }

                if let chosen = remaining.firstIndex(of: outcome.engine) {
                    remaining = Array(remaining[chosen...])
                }

                guard let audio = outcome.audio else {
                    self.streamQueue.insert(sentence, at: 0)
                    self.streamUsesSystem = true
                    self.flushStreamToSystem()
                    break
                }

                if Task.isCancelled { break }
                let finished = await self.playAndWait(audio)
                if !finished { break }
            }

            guard token == self.streamToken else { return }
            if !Task.isCancelled, !self.streamUsesSystem {
                self.isSpeaking = false
            }
            self.streamTask = nil
        }
    }

    private func makeProviders() -> [SpeechEngine: SpeechSynthesizing] {
        var providers: [SpeechEngine: SpeechSynthesizing] = [:]
        if VolcanoConfig.isConfigured, VolcanoTTSHealth.isAvailable,
           let appID = VolcanoConfig.appID, let accessToken = VolcanoConfig.accessToken {
            providers[.volcano] = VolcanoSpeechSynthesizer(appID: appID, accessToken: accessToken)
        }
        if let credentials = IFlytekCredentials.load() {
            providers[.iflytek] = IFlytekSpeechSynthesizer(credentials: credentials)
        }
        return providers
    }

    private func resetSpeakingState() {
        isSpeaking = false
        isPreparing = false
        isPaused = false
    }

    private func playAndWait(_ data: Data) async -> Bool {
        while isPaused {
            if Task.isCancelled { return false }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }

        do {
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            self.player = player
            guard player.play() else { return false }

            return await withCheckedContinuation { continuation in
                playbackContinuation = continuation
            }
        } catch {
            return false
        }
    }

    private func speakWithSystem(_ text: String) {
        isSpeaking = true
        isPreparing = false
        isPaused = false
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesis?.cancel()
        synthesis = nil
        streamTask?.cancel()
        streamTask = nil
        streamToken += 1
        streamQueue.removeAll()
        streamBuffer = ""
        streamOpen = false
        streamUsesSystem = false
        player?.stop()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)
        resumePlayback(finished: false)
        isSpeaking = false
        isPreparing = false
        isPaused = false
        currentText = ""
    }

    func pause() {
        guard isSpeaking, !isPaused else { return }
        isPaused = true
        player?.pause()
        synthesizer.pauseSpeaking(at: .immediate)
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        if let player {
            player.play()
        } else if synthesizer.isPaused {
            synthesizer.continueSpeaking()
        }
    }

    private func resumePlayback(finished: Bool) {
        guard let continuation = playbackContinuation else { return }
        playbackContinuation = nil
        continuation.resume(returning: finished)
    }

    // MARK: - 播完收尾

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.player = nil
            self.resumePlayback(finished: flag)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}
