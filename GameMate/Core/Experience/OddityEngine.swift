import Foundation

struct OddityCandidate: Equatable {
    var text: String
    var evidence: String
    var source: String
    var date: Date
}

/// 怪事册：从日记 / 对话里的原话提取稳定小习惯。
///
/// 三条硬规矩（对应评测 P1-17）：
/// 1. 没原话不生成；
/// 2. 关键词要过否定词与词边界，避免「今天没喝咖啡」生成「常用咖啡提神」、
///    「同步 / 步骤」被当成走路；
/// 3. 删除只按具体条目的 `stableID` 生效，不封杀整类模板，删掉的还能恢复。
enum OddityEngine {
    static let limit = 20

    private struct KeywordGroup {
        let keys: [String]
        let text: String
    }

    private static let keywordGroups: [KeywordGroup] = [
        KeywordGroup(keys: ["咖啡"], text: "你常用咖啡给自己提神"),
        KeywordGroup(keys: ["跑步"], text: "你有跑步的习惯"),
        KeywordGroup(keys: ["散步", "走路", "步数", "步"], text: "你把走路当成日常的一部分"),
        KeywordGroup(keys: ["地铁", "公交", "通勤"], text: "你的通勤时间很固定"),
        KeywordGroup(keys: ["加班"], text: "你最近常把工作带到晚上"),
        KeywordGroup(keys: ["熬夜", "晚睡"], text: "你最近睡得偏晚"),
        KeywordGroup(keys: ["早睡", "早点睡"], text: "你在试着早点睡"),
        KeywordGroup(keys: ["写日记", "日记"], text: "你会用写日记收尾一天"),
        KeywordGroup(keys: ["读书", "看书"], text: "你把读书留给了安静的时候"),
        KeywordGroup(keys: ["手机", "刷"], text: "你会留意自己刷手机的时间"),
        KeywordGroup(keys: ["早饭", "早餐"], text: "你对早餐有自己的固定安排"),
        KeywordGroup(keys: ["周末"], text: "你的周末有自己的固定节奏"),
        KeywordGroup(keys: ["每天", "总是", "一般", "通常", "经常"], text: "你有件事做得很规律")
    ]

    private static let habitHints: [String] = [
        "每天", "总是", "一般", "通常", "经常", "习惯", "都会",
        "咖啡", "跑步", "散步", "走路", "地铁", "公交", "通勤",
        "加班", "熬夜", "早睡", "日记", "读书", "手机", "早餐", "周末"
    ]

    /// 单字 / 易误判关键词的前后边界：命中位置紧挨着这些字就不算。
    /// 例：「步」在「同步」（前字同）、「步骤」（后字骤）里都不该算走路。
    private static let boundaryBlockers: [String: (before: Set<Character>, after: Set<Character>)] = [
        "步": (
            Set("同进让初退逐散跑快慢".map { $0 }),
            Set("骤伐调态".map { $0 })
        )
    ]

    /// 否定词：命中关键词前两个字里出现，就说明这句在说「没做 / 不做了」。
    private static let negationChars = Set("没不别未无戒少停拒否".map { $0 })
    private static let punctuation = Set("，。！？、；：,.!?;: \n\r\t“”\"'（）()".map { $0 })

    static func candidates(
        diary: [(date: Date, text: String)],
        chats: [(date: Date, text: String)]
    ) -> [OddityCandidate] {
        var result: [OddityCandidate] = []
        var seenTexts = Set<String>()

        let inputs = diary.map { (date: $0.date, text: $0.text, source: "日记") }
            + chats.map { (date: $0.date, text: $0.text, source: "对话") }

        for input in inputs.sorted(by: { $0.date > $1.date }) {
            for sentence in sentences(from: input.text) {
                guard let habit = habitText(for: sentence) else { continue }
                guard !seenTexts.contains(habit) else { continue }
                seenTexts.insert(habit)
                result.append(OddityCandidate(
                    text: habit,
                    evidence: sentence,
                    source: input.source,
                    date: input.date
                ))
            }
        }

        return result
    }

    static func refresh(
        existing: [Oddity],
        deletedKeys: Set<String>,
        diary: [(date: Date, text: String)],
        chats: [(date: Date, text: String)],
        now: Date = Date()
    ) -> [Oddity] {
        // 只按 stableID 判删：删掉一条不会顺带封杀整类模板。
        var kept = existing.filter { oddity in
            guard !deletedKeys.contains(oddity.id) else { return false }
            guard !oddity.evidence.isEmpty else { return false }
            return true
        }

        var existingTexts = Set(kept.map(\.text))
        for candidate in candidates(diary: diary, chats: chats) {
            let id = stableID(candidate.text)
            guard !deletedKeys.contains(id),
                  !existingTexts.contains(candidate.text) else { continue }
            existingTexts.insert(candidate.text)
            kept.append(Oddity(
                id: id,
                text: candidate.text,
                evidence: candidate.evidence,
                source: candidate.source,
                createdAt: candidate.date
            ))
        }

        return Array(kept.sorted { $0.createdAt > $1.createdAt }.prefix(limit))
    }

    static func stableID(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return "o-" + String(hash, radix: 16)
    }

    static func sentences(from text: String) -> [String] {
        let separators = CharacterSet(charactersIn: "。！？!?；;\n\r")
        return text
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "·-*•"))) }
            .filter { $0.count >= 6 && $0.count <= 80 }
    }

    static func habitText(for sentence: String) -> String? {
        guard !sentence.contains("?") && !sentence.contains("？") else { return nil }
        guard habitHints.contains(where: { sentence.contains($0) }) else { return nil }
        let chars = Array(sentence)
        for group in keywordGroups {
            for key in group.keys {
                guard let start = matchIndex(chars, key: key) else { continue }
                // 「没喝咖啡」「不想跑步」「戒了咖啡」都不算正向习惯。
                guard !isNegated(chars, at: start) else { continue }
                return group.text
            }
        }
        return nil
    }

    /// 关键词是否以合法边界出现在句子里（单测直接用它）。
    static func containsKeyword(_ sentence: String, _ key: String) -> Bool {
        matchIndex(Array(sentence), key: key) != nil
    }

    // MARK: - 匹配细节

    private static func matchIndex(_ chars: [Character], key: String) -> Int? {
        let keyChars = Array(key)
        guard !keyChars.isEmpty, chars.count >= keyChars.count else { return nil }
        let blockers = boundaryBlockers[key]
        for start in 0...(chars.count - keyChars.count) {
            guard Array(chars[start..<(start + keyChars.count)]) == keyChars else { continue }
            if let blockers {
                if start > 0, blockers.before.contains(chars[start - 1]) { continue }
                let after = start + keyChars.count
                if after < chars.count, blockers.after.contains(chars[after]) { continue }
            }
            return start
        }
        return nil
    }

    /// 命中位置前最多三个字（不跨标点）里出现否定词，算否定语境。
    /// 三个字是为了盖住「不太想跑步」「没怎么喝咖啡」这种带程度副词的否定。
    private static func isNegated(_ chars: [Character], at start: Int) -> Bool {
        var scanned = 0
        var index = start - 1
        while index >= 0, scanned < 3 {
            let char = chars[index]
            if punctuation.contains(char) { return false }
            if negationChars.contains(char) { return true }
            scanned += 1
            index -= 1
        }
        return false
    }
}
