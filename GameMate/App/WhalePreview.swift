#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// 只在新建的模拟器内启用。仍使用 App 本身的路由、数据库、撤销、日记和待办存储。
struct WhalePreview: View {
    static var enabled: Bool {
        let process = ProcessInfo.processInfo
        return process.arguments.contains("-whalePreview")
            && process.arguments.contains("-seedDiscoverDemo")
            && process.arguments.contains("-mockWeather")
            && process.environment["WHALE_PREVIEW_DEVICE"] != nil
            && process.environment["WHALE_PREVIEW_DEVICE"] == process.environment["SIMULATOR_UDID"]
    }

    // 只统计从足迹实际呈现的设置页。每次截图启动一个全新进程。
    @MainActor static var settingsAppearances = 0

    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(AppRouter.self) private var router
    @State private var ready = false
    @State private var call: VoiceCallWork?
    @State private var review: WorkDraft?
    @State private var detail: WorkTopic?
    @State private var showLibrary = false
    private let page = ProcessInfo.processInfo.environment["WHALE_PAGE"] ?? ""
    private let title = "风格化海面，如何做出光的层次？"
    private let question = "海面的层次从哪里开始？"
    private let answer = "远景留天光，中景表现风向，近景才加浪花。先手绘泡沫确认高光能读出波形，再用三张固定机位截图检查层次。"

    var body: some View {
        ZStack {
            if let call {
                // 使用通话页共用的视图，保持麦克风和联网引擎关闭。
                VoiceStage(work: call, state: "鲸在说话", level: 0.5, active: true, speaking: true,
                           bands: [0.3, 0.55, 0.9, 0.71, 0.53, 0.33, 0.24, 0.12],
                           muted: false, aloud: true, user: question, reply: answer,
                           onWave: {}, onMute: {}, onSound: {}, onEnd: {}) { EmptyView() }
            } else if ready {
                RootView()
            } else {
                ProgressView()
            }
        }
        .preferredColorScheme(AppearanceOverride.forced)
        .sheet(item: $review) { draft in WorkComposer(draft) }
        .sheet(item: $detail) { topic in WorkDetailView(topic: topic) }
        .sheet(isPresented: $showLibrary) { KnowledgeBaseView() }
        .task {
            guard !ready else { return }
            do {
                try await prepare()
                ready = true
                if page == "library" {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    showLibrary = true
                }
                let originalTasks = todos.items
                let originalEntries = diary.entries
                // 等待首页撤销条和进场动画结束。每张图使用独立标记，失败绝不截启动屏。
                try await Task.sleep(nanoseconds: page == "home" ? 5_000_000_000 : 3_000_000_000)
                guard let target = AppTab.launchTab(in: ProcessInfo.processInfo.arguments),
                      router.activeTab == target,
                      todos.items == originalTasks, diary.entries == originalEntries else { throw WorkError.changed }
                if page == "settings" {
                    for _ in 0..<40 {
                        if Self.settingsAppearances >= 2 { break }
                        try await Task.sleep(nanoseconds: 200_000_000)
                    }
                    guard Self.settingsAppearances == 2 else { throw WorkError.empty }
                    try await Task.sleep(nanoseconds: 900_000_000)
                }
                if page == "report", router.voiceReport?.drafts.isEmpty != false { throw WorkError.empty }
                if page == "confirm", review == nil { throw WorkError.empty }
                let url = marker("ready")
                try Data("ready".utf8).write(to: url, options: .atomic)
            } catch {
                try? Data(error.localizedDescription.utf8).write(to: marker("error"), options: .atomic)
            }
        }
    }

    private func marker(_ suffix: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("whale-\(page).\(suffix)")
    }

    private func prepare() async throws {
        settings.place = Place(name: "杭州", latitude: 30.27, longitude: 120.15)
        let library = KnowledgeLibrary.shared
        await library.reload()
        let key = "whale.preview.thread"
        if UserDefaults.standard.string(forKey: key) == nil {
            guard todos.items.isEmpty, diary.entries.isEmpty, library.isEmpty,
                  assistant.conversations.metas.count == 1, assistant.messages.isEmpty else { throw WorkError.changed }
            let topic = WorkTopic(title: "海面光影研究")
            guard let saved = await library.importChatAnswer(answer: answer, question: question) else {
                throw WorkError.unreadable
            }
            let source = WorkSource(topic: topic, title: title, documentID: saved.document.id, storyID: 0)
            let thread = assistant.conversations.newConversation(workTopic: topic)
            let user = ChatMessage(role: .user, parts: [.text(question)], workSource: source)
            let reply = ChatMessage(role: .assistant, parts: [.text(answer)], workSource: source)
            assistant.conversations.save([user, reply], into: thread)
            let batch = WorkBatch(topic: topic, source: source,
                                  message: WorkMessageRef(conversationID: thread, messageID: reply.id),
                                  titles: ["确定海面色调", "检查浪花和倒影的层次"],
                                  due: Calendar.current.date(bySettingHour: 10, minute: 30, second: 0, of: Date()),
                                  journal: "一张海边的草图\n清晨的海是很淡的蓝，我画到第三遍，才发现浪花之间留一点空白，水面反而有了起伏。")
            try WorkCoordinator.commit(batch, todos: todos, diary: diary)
            guard let first = todos.items.first else { throw WorkError.empty }
            todos.toggle(first)
            if var pending = todos.active.first {
                pending.isFlagged = true
                todos.update(pending)
            }
            todos.add(TodoItem(title: "和团队过一遍场景方案", notes: "带上白天和夜晚两组灯光对照图",
                               dueDate: Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: Date())))
            UserDefaults.standard.set(thread.uuidString, forKey: key)
        }
        guard let entry = diary.entries.first, let link = entry.workLink, let topic = link.topic,
              let reference = link.message, reference.conversationID.uuidString == UserDefaults.standard.string(forKey: key),
              todos.completed.contains(where: { $0.workLink?.topic?.id == topic.id }),
              todos.active.contains(where: { $0.workLink?.topic?.id == topic.id }),
              library.documents.contains(where: { $0.id == link.source?.documentID }),
              assistant.conversations.messages(for: reference.conversationID).contains(where: { $0.id == reference.messageID })
        else { throw WorkError.changed }

        let context = AskContext(tab: "探索", itemTitle: title, itemURL: link.source?.url, workTopic: topic,
                                 itemDocumentID: link.source?.documentID, itemStoryID: 0)
        switch page {
        case "chat", "chat-dark", "confirm":
            assistant.switchTo(reference.conversationID)
            router.openAsk(seed: AskSeed(prompt: nil, context: context, conversationID: reference.conversationID))
            if page == "confirm" {
                guard let intent = WorkIntentParser.command(WhaleReplyInteraction.example),
                      !intent.task.isEmpty, !intent.journal.isEmpty else { throw WorkError.empty }
                review = WorkDraft(intent: intent, source: context.workSource,
                                   reference: WorkMessageRef(conversationID: reference.conversationID, messageID: UUID()))
            }
        case "work":
            detail = topic
        case "diary":
            router.pendingDiaryEntryID = entry.id
        case "voice":
            call = VoiceCallWork(context: context)
        case "report":
            // 在挂载根视图之前结束，不会创建音频引擎；使用通话的真实暂存、去重和归档逻辑。
            let session = VoiceCallWork(context: context)
            let before = todos.items
            let journals = diary.entries
            router.voiceSession = session
            _ = session.receive(question, final: true, todos: todos, diary: diary)
            session.answer(answer)
            guard let response = session.receive(WhaleReplyInteraction.example, final: true, todos: todos, diary: diary)
            else { throw WorkError.empty }
            session.answer(response)
            session.finish()
            guard router.voiceSession == nil, router.voiceReport?.id == session.id,
                  todos.items == before, diary.entries == journals else { throw WorkError.changed }
        default: break
        }
    }
}
#endif
