import Foundation

/// 中文文案的排版收口：半角省略号、引号闭合、中英/中文与数字间距。
/// 所有拼接出来的用户可见文案（收据条、刷新求真句、简报、夜间草稿）都走这里，
/// 避免「已收藏「《空洞骑士：丝之...」缺一个收尾引号」这类模板痕迹。
enum ChineseTypography {
    /// 成对符号：开幕 → 闭幕
    static let openingMarks: [Character: Character] = [
        "「": "」", "『": "』", "“": "”", "‘": "’",
        "（": "）", "(": ")", "《": "》", "【": "】"
    ]

    static let closingMarks: Set<Character> = Set(openingMarks.values)

    /// 数字后面直接跟这些汉字时是「数量 + 单位」，不插空格：12月16日、3 条、4210 步。
    static let unitCharacters: Set<Character> = [
        "月", "日", "号", "年", "点", "时", "分", "秒",
        "次", "条", "步", "天", "周", "岁", "件", "个",
        "人", "元", "米", "斤", "度", "倍", "成", "张",
        "篇", "页", "块", "杯", "顿", "楼", "层", "位", "只", "本"
    ]

    // MARK: - 省略号

    /// 半角 `...` → 全角 `…`；顺手把「……。」这种双省略号再补句号收掉。
    static func normalize(_ text: String) -> String {
        guard !text.isEmpty else { return text }

        var output = String()
        output.reserveCapacity(text.count)
        var dotRun = 0
        for character in text {
            if character == "." {
                dotRun += 1
                continue
            }
            if dotRun > 0 {
                output.append(dotRun >= 2 ? "…" : ".")
                dotRun = 0
            }
            output.append(character)
        }
        if dotRun > 0 {
            output.append(dotRun >= 2 ? "…" : ".")
        }

        // 「……。」「…。」都收成「……」「…」，绝不出现省略号后面再补句号。
        while output.contains("…。") {
            output = output.replacingOccurrences(of: "…。", with: "…")
        }
        return output
    }

    // MARK: - 中英 / 中文与数字间距

    /// 中文与英文、中文与数字之间补一个空格；单位、标点旁边不补。
    static func spacing(_ text: String) -> String {
        let characters = Array(text)
        guard characters.count > 1 else { return text }

        var output = String()
        output.reserveCapacity(text.count + 8)
        for index in 0..<characters.count {
            let current = characters[index]
            output.append(current)
            guard index + 1 < characters.count else { continue }
            let next = characters[index + 1]
            if needsSpace(left: current, right: next, characters: characters, leftIndex: index) {
                output.append(" ")
            }
        }
        return output
    }

    /// 统一出口：先收省略号，再补间距。
    static func finish(_ text: String) -> String {
        spacing(normalize(text))
    }

    // MARK: - 截断 + 闭合

    /// 安全截断：截断时保留已打开引号/书名号，并在末尾补上闭合符号。
    /// 例：`《空洞骑士：丝之歌》新实机预告` + limit 8 → `《空洞骑士：丝之…》`
    static func truncate(_ text: String, limit: Int, ellipsis: String = "…") -> String {
        let value = normalize(text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard limit > 0, value.count > limit else { return value }

        var stack: [Character] = []
        var kept = String()
        kept.reserveCapacity(limit + 1)
        var count = 0
        for character in value {
            if count >= limit { break }
            kept.append(character)
            count += 1
            if let close = openingMarks[character] {
                stack.append(close)
            } else if closingMarks.contains(character),
                      let expected = stack.last,
                      expected == character {
                stack.removeLast()
            }
        }

        // 末尾悬挂的逗号/顿号先去掉，再补省略号与闭合符号。
        while let last = kept.last,
              "，,、；;：:—-".contains(last) {
            kept.removeLast()
        }
        kept = kept.trimmingCharacters(in: .whitespacesAndNewlines)

        var result = kept
        if !result.hasSuffix("…") { result += ellipsis }
        for close in stack.reversed() {
            result.append(close)
        }
        return result
    }

    /// 用引号包住一段标题，内容先安全截断再闭合：`已收藏「《…》」`。
    static func quoted(_ inner: String, limit: Int) -> String {
        "「" + truncate(inner, limit: limit) + "」"
    }

    // MARK: - 内部

    private static func needsSpace(
        left: Character,
        right: Character,
        characters: [Character],
        leftIndex: Int
    ) -> Bool {
        if left.isWhitespace || right.isWhitespace { return false }

        if isCJK(left), isASCIIWord(right) {
            // 「共3条」：数字后面紧跟单位，不插空格。
            if isASCIIDigit(right), isDigitRunFollowedByUnit(startingAt: leftIndex + 1, in: characters) {
                return false
            }
            return true
        }

        if isASCIIWord(left), isCJK(right) {
            // 「4210步」「10股」：单位前不插空格。
            return !isUnit(right)
        }
        return false
    }

    private static func isDigitRunFollowedByUnit(startingAt index: Int, in characters: [Character]) -> Bool {
        var cursor = index
        var sawDigit = false
        while cursor < characters.count, isASCIIWord(characters[cursor]) {
            if isASCIIDigit(characters[cursor]) {
                sawDigit = true
            } else {
                return false
            }
            cursor += 1
        }
        guard sawDigit, cursor < characters.count else { return false }
        return isUnit(characters[cursor])
    }

    private static func isUnit(_ character: Character) -> Bool {
        unitCharacters.contains(character)
    }

    private static func isASCIIWord(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1,
              let scalar = character.unicodeScalars.first,
              scalar.isASCII else {
            return false
        }
        let value = scalar.value
        let isDigit = value >= 48 && value <= 57
        let isUppercase = value >= 65 && value <= 90
        let isLowercase = value >= 97 && value <= 122
        return isDigit || isUppercase || isLowercase
    }

    private static func isASCIIDigit(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1,
              let scalar = character.unicodeScalars.first,
              scalar.isASCII else {
            return false
        }
        return scalar.value >= 48 && scalar.value <= 57
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first,
              character.unicodeScalars.count == 1 else {
            return false
        }
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF,
             0x3040...0x30FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }
}