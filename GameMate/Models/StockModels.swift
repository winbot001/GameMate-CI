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
