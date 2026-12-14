import ActivityKit
import Foundation

/// 「今天一件事 / 专注伴随」实时活动的共享描述。
/// 主 App 负责发起与结束，Widget Extension 负责灵动岛 / 锁屏横幅的渲染。
struct GameMateFocusAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 当前事项标题（今天一件事或专注事项）
        var title: String
        /// 一句克制的鲸陪伴话术
        var presenceLine: String
        /// 从这一刻开始计时；灵动岛用 `Text(timerInterval:)` 自走
        var startedAt: Date
        /// 是否已经完成（完成后活动会立刻收掉，这里作为兜底文案）
        var isCompleted: Bool
        /// `oneThing` / `focus`
        var kind: String

        init(
            title: String,
            presenceLine: String,
            startedAt: Date,
            isCompleted: Bool = false,
            kind: String = "oneThing"
        ) {
            self.title = title
            self.presenceLine = presenceLine
            self.startedAt = startedAt
            self.isCompleted = isCompleted
            self.kind = kind
        }
    }

    /// 发起时的活动标题，决定「今天一件事」或「专注伴随」
    var sessionTitle: String
    var createdAt: Date
    /// 完成 / 收起按钮的深链；widget 侧只读，不解析。
    var completionURLString: String
    var dismissURLString: String

    init(
        sessionTitle: String,
        createdAt: Date = Date(),
        completionURLString: String = "gamemate://complete-one-thing",
        dismissURLString: String = "gamemate://end-focus"
    ) {
        self.sessionTitle = sessionTitle
        self.createdAt = createdAt
        self.completionURLString = completionURLString
        self.dismissURLString = dismissURLString
    }
}