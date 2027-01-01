import AppIntents
import Foundation
import Observation

/// 从快捷指令、聚焦搜索或 Siri 递进来的一条指令。
/// 意图只负责把它放进桥里，App 打开后由界面消费——这样写入走的是同一个 store。
enum PendingCommand: Equatable {
    case ask(String)
    case addTodo(title: String, due: String?)
    case addDiary(String)
    /// 只打开对话页并把光标放进输入框（意图没带问题时）
    case focusInput
}

@MainActor
@Observable
final class CommandBridge {
    static let shared = CommandBridge()

    var pending: PendingCommand?

    private init() {}
}

// MARK: - 意图（Siri 仅保留 4 个：问鲸、记一句、记日记、记一条待办）

/// 「问鲸」：把问题放进桥里，点开 App 就接着聊。
struct AskWhaleIntent: AppIntent {
    static let title: LocalizedStringResource = "问鲸"
    static let description: IntentDescription? = IntentDescription("打开鲸并带上你的问题，继续在 App 内聊。")
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "问题", description: "想问什么")
    var question: String?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let trimmed = (question ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        CommandBridge.shared.pending = trimmed.isEmpty ? .focusInput : .ask(trimmed)
        return .result()
    }
}

/// 「用鲸记一句」：写进轻记录 / 微日记，并同步刷新小组件快照。
struct QuickCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "用鲸记一句"
    static let description: IntentDescription? = IntentDescription("把一句话记进今天的轻记录，小组件立刻同步。")
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "内容", description: "想记下的一句话")
    var text: String

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let result = ActionDispatcher.dispatch(
            id: ActionRegistry.ID.captureEntry,
            parameters: ActionParameters(["text": text]),
            context: ActionContext(origin: .siri)
        )
        switch result {
        case .completed(let confirmation):
            return .result(dialog: "\(confirmation ?? "记下了。")")
        case .failed(let reason):
            return .result(dialog: "\(reason)")
        default:
            return .result(dialog: "这句是空的，我没记。")
        }
    }
}

struct AddTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "记一条待办"
    static let description: IntentDescription? = IntentDescription("把一句话记进鲸的待办，可以带时间。")
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "内容")
    var title: String

    @Parameter(title: "时间", description: "可以写「明天下午三点」，留空表示不限时间")
    var due: String?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        CommandBridge.shared.pending = .addTodo(title: title, due: due)
        return .result()
    }
}

struct AddDiaryIntent: AppIntent {
    static let title: LocalizedStringResource = "记一则日记"
    static let description: IntentDescription? = IntentDescription("把一段话记成今天的日记。")
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "内容")
    var text: String

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            CommandBridge.shared.pending = .addDiary(trimmed)
        }
        return .result()
    }
}

// MARK: - 快捷指令
//
// AppShortcuts 静态检查要求：每一条短语都必须包含 `\(.applicationName)`。

struct GameMateShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskWhaleIntent(),
            phrases: [
                "问\(.applicationName)",
                "问问\(.applicationName)"
            ],
            shortTitle: "问鲸",
            systemImageName: "bubble.left.and.bubble.right.fill"
        )

        AppShortcut(
            intent: QuickCaptureIntent(),
            phrases: [
                "用\(.applicationName)记一句",
                "让\(.applicationName)记一句话"
            ],
            shortTitle: "记一句",
            systemImageName: "square.and.pencil"
        )

        AppShortcut(
            intent: AddDiaryIntent(),
            phrases: [
                "用\(.applicationName)记日记",
                "让\(.applicationName)记一则日记"
            ],
            shortTitle: "记日记",
            systemImageName: "book.closed.fill"
        )

        AppShortcut(
            intent: AddTodoIntent(),
            phrases: [
                "用\(.applicationName)记一条待办",
                "让\(.applicationName)记一条待办"
            ],
            shortTitle: "记一条待办",
            systemImageName: "checklist"
        )
    }
}
