import Foundation

/// 醍醐灌顶的一条：一天两段，中午和午夜各换一次。
/// `attribution` 为空时沿用古文文库的「作者《篇名》」；名人名句直接用原出处。
struct DailyPassage: Identifiable, Codable, Hashable {
    var title: String
    var author: String
    var text: String
    /// 名人名句的出处（例如「鲁迅《热风》」）；古文为 nil。
    var attribution: String?

    var id: String { (attribution ?? author + title) + text }

    var source: String {
        if let attribution, !attribution.isEmpty { return attribution }
        return "\(author)《\(title)》"
    }

    /// 名人名句不再标生僻字拼音，也不摆「经典」标签。
    var isFamousQuote: Bool { attribution != nil }

    init(title: String, author: String, text: String, attribution: String? = nil) {
        self.title = title
        self.author = author
        self.text = text
        self.attribution = attribution
    }

    private enum CodingKeys: String, CodingKey {
        case title, author, text, attribution
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try container.decodeIfPresent(String.self, forKey: .author) ?? ""
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        attribution = try container.decodeIfPresent(String.self, forKey: .attribution)
    }
}

/// 醍醐灌顶的内容来源。默认名人名句；想切回古文只改 `current` 一行。
enum DailyPassageSource: String, CaseIterable {
    case famousQuotes = "名人名句"
    case classicProse = "古文经典"

    /// 主人当前要的口径。
    static let current: DailyPassageSource = .famousQuotes
}

enum DailyPassages {
    static let perDay = 2

    private static let epoch = DateComponents(calendar: .current, year: 2026, month: 1, day: 1).date ?? Date()

    /// 原有古文文库（730 篇）保持不动，方便随时切回。
    static let all: [DailyPassage] = load()

    /// 文库里的名人名句：从 `quotes.txt` 的「名句」分类取，作者/出处在卡片上原样展示。
    static let famous: [DailyPassage] = {
        let quotes = DailyQuotes.all.filter { $0.category == .famousQuotes }
        return quotes.map { quote in
            DailyPassage(
                title: quote.source,
                author: "",
                text: quote.text,
                attribution: quote.source
            )
        }
    }()

    /// 洗牌时用来错开相邻同一作者：名句从出处里取作者，古文先用作者字段。
    private static let famousAuthors: [String] = famous.map { authorKey($0) }
    private static let classicalAuthors: [String] = all.map { authorKey($0) }

    static var sourceTitle: String { DailyPassageSource.current.rawValue }

    /// 每天两段：0–12 点第一段，12–24 点第二段；返回该段在池里的下标（洗牌袋后的位置）。
    static func index(now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard !all.isEmpty else { return 0 }
        return DailyPassageShuffle.index(
            forSlot: rawSlot(now: now, calendar: calendar),
            count: all.count,
            authorKeys: classicalAuthors
        )
    }

    static func famousIndex(now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard !famous.isEmpty else { return 0 }
        return DailyPassageShuffle.index(
            forSlot: rawSlot(now: now, calendar: calendar),
            count: famous.count,
            authorKeys: famousAuthors
        )
    }

    static func passage(
        now: Date = Date(),
        source: DailyPassageSource = .current,
        calendar: Calendar = .current
    ) -> DailyPassage {
        switch source {
        case .famousQuotes:
            guard !famous.isEmpty else { return classicalPassage(now: now, calendar: calendar) }
            return famous[famousIndex(now: now, calendar: calendar)]
        case .classicProse:
            return classicalPassage(now: now, calendar: calendar)
        }
    }

    static func nextChange(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: now)
        let noon = calendar.date(byAdding: .hour, value: 12, to: start) ?? now
        if now < noon { return noon }
        return calendar.date(byAdding: .day, value: 1, to: start) ?? now
    }

    private static func classicalPassage(now: Date, calendar: Calendar) -> DailyPassage {
        all.isEmpty ? fallback : all[index(now: now, calendar: calendar)]
    }

    /// 从起点起的段号：每天 `perDay` 段，0–12 点为第 0 段，12–24 点为第 1 段。
    static func rawSlot(now: Date, calendar: Calendar) -> Int {
        let start = calendar.startOfDay(for: epoch)
        let days = calendar.dateComponents(
            [.day],
            from: start,
            to: calendar.startOfDay(for: now)
        ).day ?? 0
        let slot = calendar.component(.hour, from: now) < 12 ? 0 : 1
        return days * perDay + slot
    }

    private static func authorKey(_ passage: DailyPassage) -> String {
        if let attribution = passage.attribution, !attribution.isEmpty {
            if let mark = attribution.range(of: "《") {
                let name = String(attribution[..<mark.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { return name }
            }
            return attribution
        }
        return passage.author
    }

    private static let fallback = DailyPassage(
        title: "道德经",
        author: "老子",
        text: "千里之行，始于足下。"
    )

    private static func load() -> [DailyPassage] {
        let bundle = Bundle(for: BundleToken.self)
        guard let url = bundle.url(forResource: "passages", withExtension: "json")
                ?? Bundle.main.url(forResource: "passages", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([DailyPassage].self, from: data),
              !list.isEmpty else {
            return [fallback]
        }
        return list
    }

    private final class BundleToken {}
}

/// 每日名句的「随机洗牌袋」：一个周期（走完整个名句池）打乱成固定顺序，
/// 周期内每条只出现一次；新周期用新的周期号重新洗牌。
///
/// 顺序只由周期号决定，不依赖系统随机源或内存缓存：
/// 同一时间点多次调用、重启或重绘结果一致，不会抖动；不同周期顺序不同。
enum DailyPassageShuffle {
    /// `raw` 是自起点起的段号（每天 `perDay` 段）；返回该段在池里的下标。
    static func index(forSlot raw: Int, count: Int, authorKeys: [String] = []) -> Int {
        guard count > 1 else { return 0 }
        let (cycle, position) = cycleAndPosition(forSlot: raw, count: count)
        return permutation(cycle: cycle, count: count, authorKeys: authorKeys)[position]
    }

    /// 第 `cycle` 个周期的完整顺序（池下标数组）。
    static func permutation(cycle: Int, count: Int, authorKeys: [String] = []) -> [Int] {
        guard count > 1 else { return count == 1 ? [0] : [] }

        var order = shuffled(cycle: cycle, count: count)

        // 跨周期边界：新周期第一条不能和上一周期最后一条相同。
        // 只交换首位与中间位置，保证「每个周期最后一条 = 未修正洗牌的最后一条」，
        // 这样上一周期末条可直接算出，不需要缓存或递归。
        if count >= 3 {
            let previousLast = shuffled(cycle: cycle - 1, count: count)[count - 1]
            if order[0] == previousLast {
                for j in 1..<(count - 1) where order[j] != previousLast {
                    order.swapAt(0, j)
                    break
                }
            }
        }

        // 尽量错开相邻两条的同作者：只做中间位置的局部交换，不动首尾。
        if authorKeys.count == count, count >= 4 {
            var i = 1
            while i < count - 1 {
                guard authorKeys[order[i]] == authorKeys[order[i - 1]] else {
                    i += 1
                    continue
                }
                var swapped = false
                var j = i + 1
                while j < count - 1 {
                    if authorKeys[order[j]] != authorKeys[order[i - 1]] {
                        order.swapAt(i, j)
                        swapped = true
                        break
                    }
                    j += 1
                }
                if !swapped { i += 1 }
            }
        }
        return order
    }

    private static func cycleAndPosition(forSlot raw: Int, count: Int) -> (cycle: Int, position: Int) {
        let quotient = raw / count
        let remainder = raw % count
        if remainder < 0 { return (quotient - 1, remainder + count) }
        return (quotient, remainder)
    }

    /// 确定性 Fisher–Yates：同一周期号永远洗出同一顺序。
    private static func shuffled(cycle: Int, count: Int) -> [Int] {
        var rng = SplitMix64(seed: seed(cycle: cycle, count: count))
        var order = Array(0..<count)
        guard count > 1 else { return order }
        for i in stride(from: count - 1, through: 1, by: -1) {
            let j = rng.nextInt(upperBound: i + 1)
            if i != j { order.swapAt(i, j) }
        }
        return order
    }

    private static func seed(cycle: Int, count: Int) -> UInt64 {
        let mixedCycle = UInt64(bitPattern: Int64(cycle)) &* 0x9E3779B97F4A7C15
        return mixedCycle ^ (UInt64(count) << 32) ^ 0xD1B54A32D192ED03
    }
}

/// 小而确定的伪随机数发生器（SplitMix64），
/// 避免用系统随机源导致每次启动洗牌结果不同。
struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func nextInt(upperBound: Int) -> Int {
        precondition(upperBound > 0)
        return Int(next() % UInt64(upperBound))
    }
}