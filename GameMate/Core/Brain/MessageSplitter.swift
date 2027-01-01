import Foundation

/// 句子级切分：只给「取一句话做话题键 / 摘一句待办」这类内部逻辑用。
///
/// 注意：**聊天回复不再走这里拆分**。以前 `split` 会把一条回答切成 1–4 条短消息
/// 逐条弹给用户，真机上出现「……项目名，」这种逗号结尾的碎气泡，信息全被切散。
/// 现在一条回复就是一个气泡（见 `ChatBubblePresentation`）。
enum MessageSplitter {
    /// 句子级切分：保留标点，遇到引号/括号内部不切。
    static func sentences(_ text: String) -> [String] {
        chunks(in: text, marks: sentenceMarks)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // MARK: - 内部

    private static let sentenceMarks: Set<Character> = ["。", "！", "？", "!", "?", "；", ";", "…", "\n"]
    private static let closingMarks: Set<Character> = ["」", "』", "”", "’", "）", ")", "》", "】", "\""]
    private static let openingMarks: [Character: Character] = [
        "「": "」", "『": "』", "“": "”", "‘": "’",
        "（": "）", "(": ")", "《": "》", "【": "】"
    ]

    private static func chunks(in text: String, marks: Set<Character>) -> [String] {
        var result: [String] = []
        var current = ""
        var stack: [Character] = []
        var asciiQuoteOpen = false

        for character in text {
            current.append(character)

            if let close = openingMarks[character] {
                stack.append(close)
                continue
            }
            if closingMarks.contains(character) {
                // ASCII 双引号单独开关，不混进中文引号栈
                if character == "\"" {
                    asciiQuoteOpen.toggle()
                } else if let expected = stack.last, expected == character {
                    stack.removeLast()
                }
                continue
            }

            let depth = stack.count + (asciiQuoteOpen ? 1 : 0)
            if depth == 0, marks.contains(character) {
                result.append(current)
                current = ""
            }
        }

        if !current.isEmpty {
            result.append(current)
        }
        return result
    }
}