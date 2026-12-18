import Foundation

/// 给古文里的生僻字标拼音：「常用字」按文库自身的高频字判断，
/// 其余汉字转成带声调的拉丁字母。
enum PinyinAnnotator {
    private static let common: Set<Character> = {
        var counts: [Character: Int] = [:]
        for quote in DailyQuotes.all {
            for character in quote.text where isCJK(character) {
                counts[character, default: 0] += 1
            }
        }
        return Set(counts.sorted { $0.value > $1.value }.prefix(600).map(\.key))
    }()

    /// 返回「愠 yùn · 惮 dàn」这样的短行；没有生僻字就返回空串
    static func annotation(for text: String, limit: Int = 8) -> String {
        var seen = Set<Character>()
        var parts: [String] = []

        for character in text where isCJK(character) {
            guard !common.contains(character), !seen.contains(character) else { continue }
            seen.insert(character)
            if let pinyin = pinyin(of: character) {
                parts.append("\(character) \(pinyin)")
            }
            if parts.count >= limit { break }
        }
        return parts.joined(separator: " · ")
    }

    private static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func pinyin(of character: Character) -> String? {
        let original = String(character)
        guard let latin = original.applyingTransform(.toLatin, reverse: false) else { return nil }
        let cleaned = latin.replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != original else { return nil }
        return cleaned
    }
}
