import Foundation

struct DailyQuote: Identifiable, Hashable {
    enum Category: String, CaseIterable, Identifiable {
        case classics = "经典"
        case caution = "警世"
        case statecraft = "治国"
        case cultivation = "修身"
        case world = "海外"
        /// 醍醐灌顶当前口径：中外名人名句（不是鸡汤）。
        case famousQuotes = "名句"

        var id: String { rawValue }
    }

    let text: String
    let source: String
    let category: Category

    /// 出处 + 全文。文库里有同出处、开头十二字相同的一对，只用前缀会撞 id
    var id: String { source + text }
}

/// 每日一语的文库。全部本地，不联网；每半小时换一句，按顺序轮转。
enum DailyQuotes {
    /// 每半小时换一句
    static let slotMinutes = 30
    static let slotsPerDay = 24 * 60 / slotMinutes

    private static let epoch = DateComponents(calendar: .current, year: 2026, month: 1, day: 1).date ?? Date()

    /// 从起点算起，现在是第几个半小时
    static func slotIndex(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: epoch)
        let minutes = Int(now.timeIntervalSince(start) / 60)
        return max(0, minutes / slotMinutes)
    }

    /// 当前这一档的句子：按顺序轮转，文库用尽才会回到开头
    static func quote(now: Date = Date()) -> DailyQuote {
        guard !all.isEmpty else {
            return DailyQuote(text: "千里之行，始于足下。", source: "《道德经·第六十四章》", category: .cultivation)
        }
        let index = slotIndex(now: now) % all.count
        return all[index]
    }

    /// 下一次更换的时刻：整点或半点
    static func nextChange(now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let seconds = Double(slotMinutes * 60)
        let start = calendar.startOfDay(for: epoch)
        let elapsed = now.timeIntervalSince(start)
        let next = (floor(elapsed / seconds) + 1) * seconds
        return start.addingTimeInterval(next)
    }

    // MARK: - 文库

    /// 1440 句放在 Resources/quotes.txt，每行「正文|出处|类别」。
    /// 放在资源里而不是写成上千元素的数组字面量，免得编译器去推一个大表达式。
    static let all: [DailyQuote] = loadLibrary()

    private static func loadLibrary() -> [DailyQuote] {
        let bundle = Bundle(for: BundleToken.self)
        guard let url = bundle.url(forResource: "quotes", withExtension: "txt")
                ?? Bundle.main.url(forResource: "quotes", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return fallback
        }

        let quotes: [DailyQuote] = text.split(separator: "\n").compactMap { raw in
            let parts = raw.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            return DailyQuote(
                text: String(parts[0]),
                source: String(parts[1]),
                category: DailyQuote.Category(rawValue: String(parts[2])) ?? .classics
            )
        }

        return quotes.isEmpty ? fallback : quotes
    }

    private final class BundleToken {}

    /// 资源没打进包时的兜底，保证界面和单元测试不至于空着
    private static let fallback: [DailyQuote] = [
        DailyQuote(text: "千里之行，始于足下。", source: "《道德经·第六十四章》", category: .cultivation),
        DailyQuote(text: "学而时习之，不亦说乎？", source: "《论语·学而》", category: .cultivation),
        DailyQuote(text: "上善若水，水善利万物而不争。", source: "《道德经·第八章》", category: .cultivation),
        DailyQuote(text: "天行健，君子以自强不息。", source: "《周易·乾卦》", category: .cultivation),
        DailyQuote(text: "己所不欲，勿施于人。", source: "《论语·卫灵公》", category: .cultivation),
        DailyQuote(text: "三人行，必有我师焉。", source: "《论语·述而》", category: .cultivation),
        DailyQuote(text: "知人者智，自知者明。", source: "《道德经·第三十三章》", category: .cultivation),
        DailyQuote(text: "生于忧患，死于安乐。", source: "《孟子·告子下》", category: .caution),
        DailyQuote(text: "不积跬步，无以至千里。", source: "《荀子·劝学》", category: .cultivation),
        DailyQuote(text: "纸上得来终觉浅，绝知此事要躬行。", source: "陆游《冬夜读书示子聿》", category: .cultivation),
        DailyQuote(text: "会当凌绝顶，一览众山小。", source: "杜甫《望岳》", category: .classics),
        DailyQuote(text: "但愿人长久，千里共婵娟。", source: "苏轼《水调歌头》", category: .classics),
        DailyQuote(text: "人生自古谁无死，留取丹心照汗青。", source: "文天祥《过零丁洋》", category: .statecraft),
        DailyQuote(text: "未经省察的人生不值得过。", source: "苏格拉底《申辩篇》", category: .world),
        DailyQuote(text: "我思故我在。", source: "笛卡尔《第一哲学沉思集》", category: .world),
        DailyQuote(text: "其实地上本没有路，走的人多了，也便成了路。", source: "鲁迅《故乡》", category: .famousQuotes),
        DailyQuote(text: "愿中国青年都摆脱冷气，只是向上走。", source: "鲁迅《热风》", category: .famousQuotes),
        DailyQuote(text: "人是一根能思想的苇草。", source: "帕斯卡《思想录》", category: .famousQuotes),
        DailyQuote(text: "凡是不可说的，我们必须保持沉默。", source: "维特根斯坦《逻辑哲学论》", category: .famousQuotes),
        DailyQuote(text: "一个人知道自己为什么而活，就可以忍受任何一种生活。", source: "尼采《偶像的黄昏》", category: .famousQuotes),
        DailyQuote(text: "人可以被毁灭，但不能被打败。", source: "海明威《老人与海》", category: .famousQuotes),
        DailyQuote(text: "真正重要的东西，用眼睛是看不见的。", source: "圣埃克苏佩里《小王子》", category: .famousQuotes),
        DailyQuote(text: "教育是改变世界最强大的武器。", source: "曼德拉《漫漫自由路》", category: .famousQuotes),
        DailyQuote(text: "要有勇气运用你自己的理智。", source: "康德《答复这个问题：什么是启蒙运动？》", category: .famousQuotes)
    ]
}
