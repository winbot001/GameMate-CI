import SwiftUI

struct VolcanoCallView: View {
    let work: VoiceCallWork
    let onFallback: () -> Void
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var speaker = SpeechSpeaker()
    @State private var undo = VoiceUndo.shared
    @State private var service = VolcanoRealtimeService()

    var body: some View {
        VoiceStage(work: work, state: statusLine, level: service.activeAudioLevel,
                   active: service.isActive, speaking: service.isSpeaking,
                   bands: service.bands, muted: service.isMuted, aloud: service.readsAloud,
                   user: service.transcript, reply: service.replyText,
                   onWave: { if service.isSpeaking || service.phase == .thinking { service.interrupt() } },
                   onMute: service.toggleMute, onSound: service.toggleReadAloud, onEnd: hangUp) {
            VStack(spacing: 10) {
                if case .failed(let message) = service.phase {
                    Text(message).foregroundStyle(.orange).multilineTextAlignment(.center)
                    HStack(spacing: 22) {
                        Button("重试") { Task { await service.start() } }
                        Button("改用普通通话") { service.stop(); onFallback() }
                    }.buttonStyle(.bordered)
                }
                if service.canRetryCommand {
                    Button("没执行？交给 App 再试一次", systemImage: "arrow.clockwise") {
                        service.retryLastAsCommand()
                    }
                }
                if undo.hasPending {
                    Button("撤销上一步", systemImage: "arrow.uturn.backward") {
                        if let text = undo.undo(todos: todos, diary: diary) { service.say(text) }
                    }
                }
            }.font(.subheadline)
        }
        .task {
            service.onFinalVoiceWork = { [work, todos, diary] text in
                let reply = work.receive(text, final: true, todos: todos, diary: diary)
                if let reply { work.answer(reply) }
                return reply
            }
            service.onVoiceQuery = { [assistant, settings, todos, diary, speaker, work] text, context in
                await assistant.send(text, settings: settings, todos: todos, diary: diary,
                                     speakReply: false, speaker: speaker, voiceCall: true, voiceContext: context,
                                     askContext: work.context)
            }
            service.liveContext = VoiceLiveContext.build(
                liveSnapshot: AssistantContext.snapshot(todos: todos, diary: diary, ask: work.context),
                memory: AssistantMemory.promptContext(),
                recentTopics: assistant.recentTopics(limit: 3, workTopic: work.context.workTopic)
            )
            await service.start()
        }
        .onChange(of: service.replyText) { _, reply in
            if !service.lastUtterance.isEmpty { work.answer(reply) }
        }
        .onDisappear {
            service.stop()
            service.onFinalVoiceWork = nil
            service.onVoiceQuery = nil
        }
    }

    private func hangUp() {
        assistant.confirmPendingAction(false)
        if !service.lastUtterance.isEmpty { work.answer(service.replyText) }
        service.stop()
        work.finish()
    }

    private var statusLine: String {
        if service.isMuted, case .listening = service.phase { return "已静音" }
        switch service.phase {
        case .idle: return "准备中…"
        case .connecting: return "正在连接"
        case .listening: return "正在聆听"
        case .thinking: return "正在思考"
        case .speaking: return service.readsAloud ? "鲸正在说" : "正在回答"
        case .ended: return "通话结束"
        case .failed: return "连接失败"
        }
    }
}
