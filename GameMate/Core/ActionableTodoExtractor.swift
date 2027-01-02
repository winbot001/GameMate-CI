import Foundation

/// 一条从 AI 回复里抽出来的可执行待办。
struct ActionableTodo: Identifiable, Equatable, Hashable {
    /// 稳定 id：同一段文字抽两次得到同一条，界面上勾选状态不会因为重排丢掉
    let id: String
    let title: String
    /// AI 自己已经勾掉的（`- [x]`）：默认不重复入库
    let isAlreadyChecked: Bool

    init(title: String, isAlreadyChecked: Bool = false) {
        self.title = title
        self.isAlreadyChecked = isAlreadyChecked
        self.id = ActionableTodoExtractor.stableID(for: title)
    }
}

/// 从 AI 回复里抽「行动清单 / 待办」。
///
/// 触发条件（任一）：
/// - 出现了 `- [ ] 内容` / `- [x] 内容` 这种复选框；
/// - 回复里有「待办 / 行动清单 / 下一步 / TODO」这类小标题，其下的列表条目都算待办。
///
/// 刻意**不在正文里做任何改写**：这个解析只用于气泡底部那张可折叠卡片，
/// 原文一个字都不动，用户不勾选就什么都不会发生。
enum ActionableTodoExtractor {
    /// 触发「接下来这些行都算待办」的小标题关键词
    static let sectionKeywords = [
        "待办", "行动清单", "待办清单", "行动项", "下一步", "todo", "to-do", "to do"
    ]

    /// 抽不到就返回空数组，界面上那张卡片根本不出现
    static func items(in text: String) -> [ActionableTodo] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var result: [ActionableTodo] = []
        var seen = Set<String>()
        var inCodeFence = false
        var inTodoSection = false

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                inCodeFence.toggle()
                continue
            }
            if inCodeFence { continue }

            if let heading = sectionHeading(line) {
                // 新标题：只有待办类标题才让后面的列表变成待办
                inTodoSection = heading
                continue
            }

            if let checkbox = checkboxItem(line) {
                append(checkbox.title, checked: checkbox.checked, into: &result, seen: &seen)
                continue
            }

            guard inTodoSection else { continue }

            if let bullet = bulletItem(line) {
                append(bullet, checked: false, into: &result, seen: &seen)
                continue
            }
            if let numbered = numberedItem(line) {
                append(numbered, checked: false, into: &result, seen: &seen)
                continue
            }
        }

        return result
    }

    /// 只算「明确未完成的」条目：AI 已经勾掉的默认不进库，避免重复添加
    static func pendingItems(in text: String) -> [ActionableTodo] {
        items(in: text).filter { !$0.isAlreadyChecked }
    }

    // MARK: - 行级解析

    /// `- [ ] 写完周报` / `* [x] 打完副本`
    static func checkboxItem(_ line: String) -> (title: String, checked: Bool)? {
        guard let bracket = line.firstIndex(of: "[") else { return nil }
        let marker = String(line[line.startIndex..<bracket])
            .trimmingCharacters(in: .whitespaces)
        // 只接受列表符号前缀：`- [ ]` / `* [ ]` / `+ [ ]`
        guard marker.isEmpty || ["-", "*", "+"].contains(marker) else { return nil }

        let after = line.index(after: bracket)
        guard after < line.endIndex else { return nil }
        let rest = String(line[after...])
        guard let close = rest.firstIndex(of: "]") else { return nil }

        let state = String(rest[rest.startIndex..<close]).trimmingCharacters(in: .whitespaces)
        let body = String(rest[rest.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return nil }

        switch state.lowercased() {
        case "", "-", " ": return (body, false)
        case "x": return (body, true)
        default: return nil
        }
    }

    /// 小标题：`## 待办` / `**行动清单**` / `行动清单：`
    /// 返回 nil = 这一行不是标题（不改动当前所在小节的状态）
    static func sectionHeading(_ line: String) -> Bool? {
        guard !line.isEmpty else { return nil }

        // 列表条目 / 分隔线不是标题，别把它们当成小节
        for marker in ["- ", "* ", "+ ", "• ", "· "] where line.hasPrefix(marker) {
            return nil
        }
        if numberedItem(line) != nil { return nil }
        if line.filter({ $0 == "-" }).count == line.count { return nil }

        var text = line
        if text.hasPrefix("#") {
            text = String(text.drop(while: { $0 == "#" }))
        }
        text = text.trimmingCharacters(in: .whitespaces)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "*_`：:。 "))

        let lowered = text.lowercased()
        guard !lowered.isEmpty, lowered.count <= 24 else { return nil }
        return sectionKeywords.contains { lowered.contains($0) }
    }

    /// `- 内容` / `• 内容`
    static func bulletItem(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ ", "• ", "· "] where line.hasPrefix(marker) {
            let body = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : body
        }
        return nil
    }

    /// `1. 内容` / `1、内容` / `1) 内容`
    static func numberedItem(_ line: String) -> String? {
        let characters = Array(line)
        var digitEnd = 0
        while digitEnd < characters.count, digitEnd < 3, characters[digitEnd].isNumber {
            digitEnd += 1
        }
        guard digitEnd > 0, digitEnd < characters.count else { return nil }
        let separator = characters[digitEnd]
        guard separator == "." || separator == "、" || separator == ")" else { return nil }
        let after = digitEnd + 1
        guard after < characters.count else { return nil }
        if separator == ".", characters[after].isNumber { return nil }
        let body = String(characters[after...]).trimmingCharacters(in: .whitespaces)
        return body.isEmpty ? nil : body
    }

    // MARK: - 内部

    private static func append(
        _ title: String,
        checked: Bool,
        into result: inout [ActionableTodo],
        seen: inout Set<String>
    ) {
        let key = stableID(for: title)
        guard !key.isEmpty, !seen.contains(key) else { return }
        seen.insert(key)
        result.append(ActionableTodo(title: title, isAlreadyChecked: checked))
    }

    /// 稳定 id：去掉所有空白并小写，内容一样就是同一条
    static func stableID(for title: String) -> String {
        title
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .lowercased()
    }

    /// 待办标题：太长的清单条目截到 60 字，别让一条把待办列表撑爆
    static func todoTitle(for item: ActionableTodo, limit: Int = 60) -> String {
        let trimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit)) + "…"
    }
}