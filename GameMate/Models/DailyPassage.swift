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

    static var sourceTitle: String { DailyPassageSource.current.rawValue }

    /// 每天两段：0–12 点第一段，12–24 点第二段
    static func index(now: Date = Date(), calendar: Calendar = .current) -> Int {
        index(now: now, count: all.count, calendar: calendar)
    }

    static func famousIndex(now: Date = Date(), calendar: Calendar = .current) -> Int {
        index(now: now, count: famous.count, calendar: calendar)
    }

    static func passage(
        now: Date = Date(),
        source: DailyPassageSource = .current,
        calendar: Calendar = .current
    ) -> DailyPassage {
        switch source {
        case .famousQuotes:
            guard !famous.isEmpty else { return classicalPassage(now: now, calendar: calendar) }
            return famous[index(now: now, count: famous.count, calendar: calendar)]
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

    private static func index(now: Date, count: Int, calendar: Calendar) -> Int {
        guard count > 0 else { return 0 }
        let start = calendar.startOfDay(for: epoch)
        let days = calendar.dateComponents(
            [.day],
            from: start,
            to: calendar.startOfDay(for: now)
        ).day ?? 0
        let slot = calendar.component(.hour, from: now) < 12 ? 0 : 1
        let raw = days * perDay + slot
        return ((raw % count) + count) % count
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