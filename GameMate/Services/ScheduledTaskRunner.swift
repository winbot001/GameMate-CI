import Foundation
import Observation
import UIKit
import UserNotifications

/// 一次定时任务的执行结果，和聊天分开存放，避免把任务内容塞进用户当前对话。
struct ScheduledTaskRun: Identifiable, Codable, Hashable {
    var id = UUID()
    let taskID: UUID
    let prompt: String
    let createdAt: Date
    let text: String
    let failed: Bool
}

@MainActor
@Observable
final class ScheduledTaskRunStore {
    static let shared = ScheduledTaskRunStore()

    private(set) var runs: [ScheduledTaskRun] = []
    private let fileURL: URL
    private static let lastViewedKey = "gm.taskRuns.lastViewedAt"
    private var lastViewedAt: Date

    var unreadCount: Int {
        runs.filter { $0.createdAt > lastViewedAt }.count
    }

    private init() {
        lastViewedAt = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: Self.lastViewedKey))
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("scheduled_task_runs.json")
        load()
    }

    func add(_ run: ScheduledTaskRun) {
        runs.insert(run, at: 0)
        if runs.count > 50 { runs = Array(runs.prefix(50)) }
        save()
    }

    func clear() {
        runs = []
        markAllRead()
        save()
    }

    func markAllRead() {
        lastViewedAt = Date()
        UserDefaults.standard.set(lastViewedAt.timeIntervalSince1970, forKey: Self.lastViewedKey)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        runs = (try? JSONDecoder().decode([ScheduledTaskRun].self, from: data)) ?? []
    }

    private func save() {
        if let data = try? JSONEncoder().encode(runs) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// 定时任务的独立执行器：不占用聊天状态，也不往当前对话里插消息。
@MainActor
@Observable
final class ScheduledTaskRunner {
    static let shared = ScheduledTaskRunner()

    private(set) var isRunning = false
    private(set) var lastError: String?
    private var retryAfter: Date?

    /// 后台任务只允许读取和查询，不执行写操作，避免无人确认时改用户数据。
    private static let allowedTools = [
        "get_weather", "get_news", "get_rankings", "get_stock", "read_diary"
    ]

    private init() {}

    func run(
        _ task: ScheduledTask,
        settings: SettingsStore,
        todos: TodoStore,
        diary: DiaryStore
    ) async -> Bool {
        guard !isRunning else { return false }
        if let retryAfter, Date() < retryAfter { return false }

        let config = AIChatConfig.current
        guard let apiKey = config.apiKey else {
            let message = "还没有配置 \(config.provider.title) Key，定时任务暂时跑不了"
            lastError = message
            ScheduledTaskRunStore.shared.add(ScheduledTaskRun(
                taskID: task.id,
                prompt: task.prompt,
                createdAt: Date(),
                text: message,
                failed: true
            ))
            retryAfter = Date().addingTimeInterval(30 * 60)
            return false
        }

        isRunning = true
        defer { isRunning = false }

        do {
            let text = try await execute(
                task,
                config: config,
                apiKey: apiKey,
                settings: settings,
                todos: todos,
                diary: diary
            )
            lastError = nil
            retryAfter = nil
            ScheduledTaskRunStore.shared.add(ScheduledTaskRun(
                taskID: task.id,
                prompt: task.prompt,
                createdAt: Date(),
                text: text,
                failed: false
            ))
            await notifyIfNeeded(text)
            return true
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? FriendlyError.text(error)
            lastError = message
            retryAfter = Date().addingTimeInterval(10 * 60)
            ScheduledTaskRunStore.shared.add(ScheduledTaskRun(
                taskID: task.id,
                prompt: task.prompt,
                createdAt: Date(),
                text: "这次没跑成功：\(message)",
                failed: true
            ))
            return false
        }
    }

    private func execute(
        _ task: ScheduledTask,
        config: AIChatConfig,
        apiKey: String,
        settings: SettingsStore,
        todos: TodoStore,
        diary: DiaryStore
    ) async throws -> String {
        let system = """
        你是「鲸」的定时任务执行器。现在是 \(Format.zhDateTime(Date()))。
        用户委托你完成下面这件事，直接给出可以阅读的结果，用简体中文；需要实时数据时调用工具，不要编造，查不到就说哪部分没查到。不要向用户提问。
        本地状态（仅供参考）：
        \(AssistantContext.snapshot(todos: todos, diary: diary))
        """

        var messages: [[String: Any]] = [
            ["role": "system", "content": system],
            ["role": "user", "content": task.prompt]
        ]
        let specs = Self.allowedTools.compactMap { AssistantToolbox.tool(named: $0)?.spec }
        let context = ToolContext(
            settings: settings,
            todos: todos,
            diary: diary,
            lastAssistantText: "",
            suppressUI: true
        )

        for _ in 0..<4 {
            let reply = try await DeepSeekService.completeStreamed(
                apiKey: apiKey,
                messages: messages,
                tools: specs,
                config: config,
                timeout: 60,
                onDelta: { _ in }
            )

            if reply.toolCalls.isEmpty {
                let text = (reply.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw ScheduledTaskError.emptyReply }
                return text
            }

            messages.append(assistantToolMessage(reply.toolCalls))
            for call in reply.toolCalls {
                guard Self.allowedTools.contains(call.name),
                      let tool = AssistantToolbox.tool(named: call.name) else {
                    messages.append(toolMessage(
                        id: call.id,
                        content: #"{"error":"这个工具不能在定时任务里使用"}"#
                    ))
                    continue
                }
                let arguments = (try? JSONSerialization.jsonObject(
                    with: Data(call.arguments.utf8)
                )) as? [String: Any] ?? [:]
                let result = await ToolRunner.run(tool, arguments: arguments, context: context)
                messages.append(toolMessage(id: call.id, content: result))
            }
        }

        throw ScheduledTaskError.tooManySteps
    }

    private func assistantToolMessage(_ calls: [DeepSeekReply.ToolCall]) -> [String: Any] {
        let encoded: [[String: Any]] = calls.map { call in
            [
                "id": call.id,
                "type": "function",
                "function": ["name": call.name, "arguments": call.arguments]
            ]
        }
        return ["role": "assistant", "content": NSNull(), "tool_calls": encoded]
    }

    private func toolMessage(id: String, content: String) -> [String: Any] {
        ["role": "tool", "tool_call_id": id, "content": content]
    }

    private func notifyIfNeeded(_ text: String) async {
        // 用户正在用 App 时结果会进设置里的「最近结果」，不用再弹横幅打断
        guard UIApplication.shared.applicationState != .active else { return }
        // 统一静默闸门：23:00–07:00 的任务结果不弹通知，结果仍留在「最近结果」里。
        guard NotificationGate.shouldSchedule(at: Date(), channel: .taskResult) else { return }
        let content = UNMutableNotificationContent()
        content.title = "鲸 · 定时任务"
        content.body = String(text.prefix(90))
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "task-result-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }
}

enum ScheduledTaskError: LocalizedError {
    case emptyReply
    case tooManySteps

    var errorDescription: String? {
        switch self {
        case .emptyReply: return "这次没有生成内容"
        case .tooManySteps: return "查得太多步，先停一下"
        }
    }
}