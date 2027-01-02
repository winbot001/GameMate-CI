import SwiftUI
import UIKit

struct VoiceCallView: View {
    let work: VoiceCallWork
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AssistantViewModel.self) private var model
    @State private var useLegacy = !VolcanoConfig.isConfigured

    var body: some View {
        Group {
            if useLegacy {
                LegacyVoiceCallView(work: work)
            } else {
                VolcanoCallView(work: work) { useLegacy = true }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // 应用内收起不执行这一路径。系统切后台则关闭采集，解锁后可审阅已确认的用户原话。
            if phase == .background {
                model.confirmPendingAction(false)
                work.finish()
            }
        }
    }
}

struct LegacyVoiceCallView: View {
    let work: VoiceCallWork
    @Environment(AssistantViewModel.self) private var model
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary

    @State private var recognizer = SpeechRecognizer()
    @State private var speaker = SpeechSpeaker()
    @State private var phase: Phase = .listening
    @State private var lastUser = ""
    @State private var lastReply = ""
    @State private var loop: Task<Void, Never>?
    @State private var finalize: Task<Void, Never>?
    @State private var muted = false
    @State private var aloud = true

    private enum Phase { case listening, thinking, speaking, ended }

    var body: some View {
        VoiceStage(work: work, state: statusLine, level: recognizer.level,
                   active: recognizer.isRecording || phase == .speaking, speaking: phase == .speaking,
                   bands: recognizer.bands, muted: muted, aloud: aloud,
                   user: recognizer.isRecording && !recognizer.transcript.isEmpty ? recognizer.transcript : lastUser,
                   reply: displayedReply, onWave: tapWave, onMute: toggleMute,
                   onSound: toggleSound, onEnd: hangUp) {
            if let error = recognizer.errorMessage, !muted {
                VStack(spacing: 8) {
                    Text(error).font(.subheadline).foregroundStyle(.orange)
                    if case .openSettings = recognizer.errorRecovery {
                        Button("去系统设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    } else {
                        Button("再试一次") { Task { await startListening() } }
                    }
                }
            }
        }
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            recognizer.silenceInterval = 1.4
            recognizer.waitForCallFinal = true
            await startListening()
        }
        .onChange(of: speaker.isSpeaking) { _, speaking in
            if speaking, phase == .thinking { phase = .speaking }
        }
        .onChange(of: recognizer.isRecording) { _, recording in
            guard !recording, phase == .listening, !muted else { return }
            finalize?.cancel()
            finalize = Task { @MainActor in
                let text = await recognizer.finalTranscript()
                guard !Task.isCancelled, phase == .listening, !muted else { return }
                if text.isEmpty {
                    if recognizer.errorMessage == nil {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        if phase == .listening { await startListening() }
                    }
                } else {
                    lastUser = text
                    send(text, final: recognizer.hasConfirmedFinal)
                }
            }
        }
        .onDisappear { stop() }
    }

    private var statusLine: String {
        if muted && phase == .listening { return "已静音" }
        if recognizer.errorMessage != nil && phase == .listening { return "无法聆听" }
        switch phase {
        case .listening: return "正在聆听"
        case .thinking: return "正在思考"
        case .speaking: return "鲸正在说"
        case .ended: return "通话结束"
        }
    }

    private var displayedReply: String {
        guard phase == .thinking || phase == .speaking else { return lastReply }
        let streaming = model.streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
        return streaming.isEmpty ? lastReply : streaming
    }

    private func toggleMute() {
        muted.toggle()
        if muted {
            finalize?.cancel()
            recognizer.stop()
        } else if phase == .listening { Task { await startListening() } }
    }

    private func toggleSound() {
        aloud.toggle()
        if !aloud { speaker.stop() }
    }

    private func tapWave() {
        guard !muted else { return }
        switch phase {
        case .listening:
            if recognizer.isRecording { recognizer.stop() }
            else { Task { await startListening() } }
        case .speaking, .thinking:
            model.confirmPendingAction(false)
            loop?.cancel()
            speaker.stop()
            Task { await startListening() }
        case .ended: break
        }
    }

    private func startListening() async {
        guard !Task.isCancelled, phase != .ended else { return }
        phase = .listening
        guard !muted else { return }
        await recognizer.start()
    }

    private func send(_ text: String, final: Bool) {
        phase = .thinking
        loop?.cancel()
        lastReply = ""
        let local = work.receive(text, final: final, todos: todos, diary: diary)
        loop = Task { @MainActor in
            guard !Task.isCancelled else { return }
            let response: String
            if let local {
                response = local
            } else {
                let answer = await model.send(text, settings: settings, todos: todos, diary: diary,
                                              speakReply: false, speaker: speaker, voiceCall: true,
                                              askContext: work.context)
                guard !Task.isCancelled else { return }
                response = answer ?? model.errorMessage ?? "这次没收到回答，请再试一次。"
            }
            lastReply = response
            if final { work.answer(response) }
            if aloud {
                phase = .speaking
                speaker.speak(response)
                var waited = 0
                repeat {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    waited += 1
                } while !Task.isCancelled && aloud && (speaker.isSpeaking || speaker.isPreparing) && waited < 600
                if waited == 600 { speaker.stop() }
            }
            await startListening()
        }
    }

    private func stop() {
        guard phase != .ended else { return }
        phase = .ended
        UIApplication.shared.isIdleTimerDisabled = false
        finalize?.cancel()
        loop?.cancel()
        model.confirmPendingAction(false)
        speaker.stop()
        recognizer.stop()
    }

    private func hangUp() {
        stop()
        work.finish()
    }
}
