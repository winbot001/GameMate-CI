import Foundation

struct StockQuote: Identifiable, Hashable {
    /// sh600519 / sz000001 / sh000001
    let code: String
    let name: String
    let price: Double
    let previousClose: Double
    let open: Double
    let high: Double
    let low: Double
    let change: Double
    let changePercent: Double
    /// 成交量，单位「手」
    let volume: Double
    /// 成交额，单位「万元」
    let turnover: Double
    /// 行情时间，已整理成 HH:mm
    let time: String

    var id: String { code }

    var isUp: Bool { change > 0 }
    var isDown: Bool { change < 0 }

    var changeText: String {
        let sign = change > 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", change))"
    }

    var percentText: String {
        let sign = changePercent > 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", changePercent))%"
    }

    var priceText: String { String(format: "%.2f", price) }
}

struct StockMetric: Identifiable, Hashable {
    let name: String
    let value: String
    /// 同比类指标用来决定红绿，其他传 nil
    let change: Double?

    var id: String { name }
}

struct StockCompany: Hashable {
    let name: String
    let industry: String
    let chairman: String
    let website: String
    let address: String
    let profile: String
    let businessScope: String
    let employees: Int
    let founded: String
    let listed: String
    let registeredCapital: Double
}

struct StockSegment: Identifiable, Hashable {
    let name: String
    let income: Double
    let ratio: Double

    var id: String { name }
}

struct StockBusiness: Hashable {
    let reportDate: String
    let review: String
    let scope: String
    let products: [StockSegment]
    let regions: [StockSegment]
}

struct StockYearPerformance: Identifiable, Hashable {
    let year: Int
    let isEstimate: Bool
    let revenue: Double
    let profit: Double
    let eps: Double
    let roe: Double

    var id: Int { year }
}

struct StockEvent: Identifiable, Hashable {
    let date: String
    let title: String

    var id: String { date + title }
}

struct StockHolder: Identifiable, Hashable {
    let name: String
    let ratio: Double
    let change: String

    var id: String { name }
}

struct StockShareholderInfo: Hashable {
    let count: Int
    let countChange: Double
    let focus: String
    let controller: String
    let top: [StockHolder]
    /// 前十大股东合计持股比例
    let topRatio: Double
    /// 其他无限售流通股比例
    let otherFloatRatio: Double
}

struct StockPeer: Identifiable, Hashable {
    let name: String
    let marketCap: Double
    let revenue: Double
    let profit: Double

    var id: String { name }
}

struct StockIndustryComparison: Hashable {
    let industry: String
    let pe: Double
    let pb: Double
    let industryPE: Double
    let industryPB: Double
    let roe: Double
    let industryROE: Double
    let netMargin: Double
    let industryNetMargin: Double
    let capRank: Int
    let revenueRank: Int
    let profitRank: Int
    let peers: [StockPeer]
}

struct StockDetailData: Hashable {
    var company: StockCompany? = nil
    var metrics: [StockMetric] = []
    var metricReport: String = ""
    var business: StockBusiness? = nil
    var performance: [StockYearPerformance] = []
    var events: [StockEvent] = []
    var shareholders: StockShareholderInfo? = nil
    var industry: StockIndustryComparison? = nil
}

// MARK: - 今天页自选异动

/// 今天页「自选异动」一行：严格按 `StockStore.codes` 顺序，和行情按 code 一一对应。
struct WatchlistQuoteRow: Identifiable, Equatable {
    enum State: Equatable {
        case quote(StockQuote)
        case loading
        case unavailable
    }

    let code: String
    /// 行情里的名称；缺行情时退回上次记住的名称，再没有就用代码占位。
    let name: String?
    let state: State

    var id: String { code }

    var quote: StockQuote? {
        if case .quote(let quote) = state { return quote }
        return nil
    }

    var displayName: String {
        if let name, !name.isEmpty { return name }
        return code
    }
}

enum WatchlistQuoteMapping {
    /// 按自选顺序逐只映射：某只缺行情只影响自己那一行（加载中 / 暂无报价），
    /// 其它股票和整张卡照常展示；返回顺序始终与 `codes` 一致。
    static func rows(
        codes: [String],
        quotes: [StockQuote],
        isLoading: Bool,
        knownNames: [String: String] = [:]
    ) -> [WatchlistQuoteRow] {
        var seen = Set<String>()
        let uniqueCodes = codes.filter { !$0.isEmpty && seen.insert($0).inserted }
        var byCode: [String: StockQuote] = [:]
        for quote in quotes where byCode[quote.code] == nil {
            byCode[quote.code] = quote
        }
        return uniqueCodes.map { code in
            if let quote = byCode[code] {
                return WatchlistQuoteRow(code: code, name: quote.name, state: .quote(quote))
            }
            let state: WatchlistQuoteRow.State = isLoading ? .loading : .unavailable
            return WatchlistQuoteRow(code: code, name: knownNames[code], state: state)
        }
    }
}

/// 今天页自选行情轮询策略：只有「今天页可见 + 未打开鲸全屏 + App 在前台」时才定时刷新。
enum WatchlistRefreshPolicy {
    /// 每 20 秒刷新一次（在 15–30 秒区间内，兼顾实时感与行情接口频控）。
    static let interval: TimeInterval = 20

    static func shouldPoll(tab: AppTab, askPresented: Bool, isForeground: Bool) -> Bool {
        tab == .home && !askPresented && isForeground
    }
}
