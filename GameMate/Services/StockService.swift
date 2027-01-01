import Foundation
import CoreFoundation

enum StockError: LocalizedError {
    case badCode
    case empty
    case badResponse

    var errorDescription: String? {
        switch self {
        case .badCode: return "代码不对，填 6 位数字，比如 600519"
        case .empty: return "没有拿到行情"
        case .badResponse: return "行情接口返回异常"
        }
    }
}

/// 腾讯行情接口：一次可以问多只，返回 GBK 的 `v_sh600519="1~贵州茅台~600519~..."` 文本
enum StockService {
    static let indexCodes = ["sh000001", "sz399001", "sz399006"]

    /// 600519 → sh600519，000001 → sz000001，430047 → bj430047
    static func normalize(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.count == 8,
           trimmed.hasPrefix("sh") || trimmed.hasPrefix("sz") || trimmed.hasPrefix("bj") {
            return trimmed
        }
        guard trimmed.count == 6, trimmed.allSatisfy({ $0.isNumber }) else { return nil }
        if trimmed.hasPrefix("6") || trimmed.hasPrefix("9") { return "sh" + trimmed }
        if trimmed.hasPrefix("4") || trimmed.hasPrefix("8") { return "bj" + trimmed }
        return "sz" + trimmed
    }

    static func quotes(for codes: [String], timeout: TimeInterval = 15) async throws -> [StockQuote] {
        // 去重但保留调用方给的顺序（Array(Set(...)) 会把顺序打乱）
        var seen = Set<String>()
        let unique = codes.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !unique.isEmpty else { return [] }
        guard let url = URL(string: "https://qt.gtimg.cn/q=" + unique.joined(separator: ",")) else {
            throw StockError.badResponse
        }

        let data = try await HTTP.get(url, accept: "text/plain, */*", timeout: timeout)
        let text = decode(data)
        guard !text.isEmpty else { throw StockError.empty }

        var result: [StockQuote] = []
        for line in text.split(separator: ";") {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[line.startIndex..<equals].trimmingCharacters(in: .whitespacesAndNewlines)
            guard key.hasPrefix("v_") else { continue }
            let code = String(key.dropFirst(2))

            var payload = String(line[line.index(after: equals)...])
            payload = payload.trimmingCharacters(in: CharacterSet(charactersIn: "\"\n\r "))

            let f = payload.components(separatedBy: "~")
            guard f.count > 37, !f[1].isEmpty else { continue }

            func number(_ index: Int) -> Double {
                Double(f[index].trimmingCharacters(in: .whitespaces)) ?? 0
            }

            result.append(
                StockQuote(
                    code: code,
                    name: f[1],
                    price: number(3),
                    previousClose: number(4),
                    open: number(5),
                    high: number(33),
                    low: number(34),
                    change: number(31),
                    changePercent: number(32),
                    volume: number(36),
                    turnover: number(37),
                    time: clockText(f[30])
                )
            )
        }

        if result.isEmpty { throw StockError.empty }
        // 按请求顺序返回，方便外面一一对应
        let order = Dictionary(uniqueKeysWithValues: unique.enumerated().map { ($1, $0) })
        return result.sorted { (order[$0.code] ?? 0) < (order[$1.code] ?? 0) }
    }

    /// 最近的收盘价序列，用来画迷你走势（5 分钟一根）。
    /// 单独给一个短超时：走势是锦上添花，不能拖垮整张报价卡。
    static func trend(code: String, points: Int = 32, timeout: TimeInterval = 5) async throws -> [Double] {
        let count = max(8, min(points, 120))
        guard let url = URL(string: "https://quotes.sina.cn/cn/api/jsonp_v2.php/var%20_t=/CN_MarketDataService.getKLineData?symbol=\(code)&scale=5&ma=no&datalen=\(count)") else {
            throw StockError.badResponse
        }

        let data = try await HTTP.get(url, accept: "text/plain, */*", timeout: timeout)
        return parseTrend(decode(data))
    }

    /// jsonp 里取 close；解析不出就返回空数组，卡片自然不画线
    static func parseTrend(_ text: String) -> [Double] {
        guard let start = text.firstIndex(of: "["),
              let end = text.lastIndex(of: "]"),
              start < end else {
            return []
        }

        let json = String(text[start...end])
        guard let data = json.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        return rows.compactMap { row in
            if let text = row["close"] as? String { return Double(text) }
            if let number = row["close"] as? Double { return number }
            return nil
        }
    }

    /// 腾讯给的是 GBK，先按 UTF-8 试，失败再走 GB18030
    private static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8), !text.contains("\u{FFFD}") {
            return text
        }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: gb)) ?? ""
    }

    // MARK: - 按名字搜索

    struct SearchHit: Identifiable, Hashable {
        let code: String
        let name: String
        var id: String { code }
    }

    /// 「茅台」→ sh600519 贵州茅台
    static func search(_ keyword: String, timeout: TimeInterval = 15) async throws -> [SearchHit] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "https://smartbox.gtimg.cn/s3/?q=\(encoded)&t=all") else {
            return []
        }

        let data = try await HTTP.get(url, accept: "text/plain, */*", timeout: timeout)
        let text = decode(data)

        guard let start = text.firstIndex(of: "\""), let end = text.lastIndex(of: "\""), start < end else {
            return []
        }
        let payload = String(text[text.index(after: start)..<end])
        guard !payload.isEmpty, payload != "N" else { return [] }

        var hits: [SearchHit] = []
        for row in payload.components(separatedBy: "^") {
            let parts = row.components(separatedBy: "~")
            guard parts.count >= 5, parts[4].hasPrefix("GP") else { continue }
            let market = parts[0]
            guard market == "sh" || market == "sz" || market == "bj" else { continue }
            let code = market + parts[1]
            let name = unescape(parts[2])
            guard !name.isEmpty else { continue }
            hits.append(SearchHit(code: code, name: name))
            if hits.count >= 8 { break }
        }
        return hits
    }

    /// 接口里的中文是 \uXXXX 形式
    private static func unescape(_ text: String) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "\\",
               text.index(after: index) < text.endIndex,
               text[text.index(after: index)] == "u" {
                let hexStart = text.index(index, offsetBy: 2)
                if let hexEnd = text.index(hexStart, offsetBy: 4, limitedBy: text.endIndex),
                   let code = UInt32(text[hexStart..<hexEnd], radix: 16),
                   let scalar = Unicode.Scalar(code) {
                    result.append(Character(scalar))
                    index = hexEnd
                    continue
                }
            }
            result.append(text[index])
            index = text.index(after: index)
        }
        return result
    }

    // MARK: - 板块

    struct Sector: Identifiable, Hashable {
        let code: String
        let name: String
        let changePercent: Double
        let leaderName: String
        var id: String { code }
    }

    /// 新浪行业板块，按涨跌幅排序
    static func sectors() async throws -> [Sector] {
        guard let url = URL(string: "https://vip.stock.finance.sina.com.cn/q/view/newSinaHy.php") else {
            throw StockError.badResponse
        }
        let data = try await HTTP.get(url, accept: "text/html, */*", timeout: 20)
        let text = decode(data)

        guard let braceStart = text.firstIndex(of: "{"), let braceEnd = text.lastIndex(of: "}"), braceStart < braceEnd else {
            throw StockError.badResponse
        }
        let body = String(text[text.index(after: braceStart)..<braceEnd])

        var result: [Sector] = []
        for pair in body.components(separatedBy: "\",\"") {
            // 每段形如 "new_blhy":"new_blhy,玻璃行业,19,...,菲利华
            let cleaned = pair
                .replacingOccurrences(of: "\"", with: "")
            let fields = cleaned.components(separatedBy: ",")
            guard fields.count >= 13 else { continue }
            let code = fields[0].trimmingCharacters(in: .whitespaces)
            let name = fields[1]
            let percent = Double(fields[5]) ?? 0
            result.append(Sector(code: code, name: name, changePercent: percent, leaderName: fields[12]))
        }

        if result.isEmpty { throw StockError.badResponse }
        return result.sorted { $0.changePercent > $1.changePercent }
    }

    // MARK: - 资金流

    struct MoneyFlow {
        /// 超大单 + 大单 的净流入，单位「元」
        let mainNet: Double
        let superNet: Double
        let bigNet: Double
        let mediumNet: Double
        let smallNet: Double
    }

    /// 新浪个股资金流：r0 超大单、r1 大单、r2 中单、r3 小单
    static func moneyFlow(code: String) async throws -> MoneyFlow {
        guard let url = URL(string: "https://vip.stock.finance.sina.com.cn/quotes_service/api/json_v2.php/MoneyFlow.ssi_ssfx_flzjtj?daima=\(code)") else {
            throw StockError.badResponse
        }
        let data = try await HTTP.get(url, accept: "application/json, */*", timeout: 15)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StockError.badResponse
        }

        func value(_ key: String) -> Double {
            switch root[key] {
            case let text as String: return Double(text) ?? 0
            case let number as Double: return number
            case let number as Int: return Double(number)
            default: return 0
            }
        }

        let superNet = value("r0_in") - value("r0_out")
        let bigNet = value("r1_in") - value("r1_out")
        let mediumNet = value("r2_in") - value("r2_out")
        let smallNet = value("r3_in") - value("r3_out")

        return MoneyFlow(
            mainNet: superNet + bigNet,
            superNet: superNet,
            bigNet: bigNet,
            mediumNet: mediumNet,
            smallNet: smallNet
        )
    }

    // MARK: - 个股资料（东方财富 F10）

    /// 公司资料、主要指标、经营分析、业绩、股东、行业对比。
    /// 每个接口单独失败，能拿到多少显示多少。
    static func detail(code: String) async -> StockDetailData {
        let f10Code = code.uppercased()
        async let surveyTask = f10JSON("CompanySurvey", code: f10Code)
        async let opsTask = f10JSON("OperationsRequired", code: f10Code)
        async let bizTask = f10JSON("BusinessAnalysis", code: f10Code)
        async let holderTask = f10JSON("ShareholderResearch", code: f10Code)
        async let profitTask = f10JSON("ProfitForecast", code: f10Code)
        async let industryTask = f10JSON("IndustryAnalysis", code: f10Code)

        let survey = await surveyTask
        let ops = await opsTask
        let biz = await bizTask
        let holder = await holderTask
        let profit = await profitTask
        let industry = await industryTask

        var data = StockDetailData()
        data.company = parseCompany(survey)
        let metrics = parseMetrics(ops)
        data.metrics = metrics.items
        data.metricReport = metrics.report
        data.business = parseBusiness(biz)
        data.performance = parsePerformance(profit)
        data.events = parseEvents(ops)
        data.shareholders = parseShareholders(holder)
        data.industry = parseIndustry(industry, ops: ops, company: data.company)
        return data
    }

    private static func f10JSON(_ page: String, code: String) async -> [String: Any]? {
        guard let url = URL(string: "https://emweb.securities.eastmoney.com/PC_HSF10/\(page)/PageAjax?code=\(code)") else {
            return nil
        }
        guard let data = try? await HTTP.get(url, accept: "application/json, */*", timeout: 15) else {
            return nil
        }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func rows(_ root: [String: Any]?, _ key: String) -> [[String: Any]] {
        root?[key] as? [[String: Any]] ?? []
    }

    private static func firstRow(_ root: [String: Any]?, _ key: String) -> [String: Any]? {
        rows(root, key).first
    }

    private static func text(_ row: [String: Any]?, _ key: String) -> String {
        guard let value = row?[key] else { return "" }
        switch value {
        case let value as String:
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        case let value as NSNumber:
            return value.stringValue
        default:
            return ""
        }
    }

    private static func number(_ row: [String: Any]?, _ key: String) -> Double? {
        guard let value = row?[key] else { return nil }
        switch value {
        case let value as NSNumber:
            return value.doubleValue
        case let value as String:
            return Double(value)
        default:
            return nil
        }
    }

    private static func dateOnly(_ raw: String) -> String {
        let value = String(raw.prefix(10))
        return value.count == 10 ? value : raw
    }

    private static func shortDate(_ raw: String) -> String {
        let value = dateOnly(raw)
        return value.count == 10 ? String(value.dropFirst(5)) : value
    }

    private static func cleanProfile(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseCompany(_ survey: [String: Any]?) -> StockCompany? {
        guard let base = firstRow(survey, "jbzl") else { return nil }
        let issue = firstRow(survey, "fxxg")

        let industry = text(base, "EM2016").isEmpty ? text(base, "INDUSTRYCSRC1") : text(base, "EM2016")
        return StockCompany(
            name: text(base, "ORG_NAME"),
            industry: industry,
            chairman: text(base, "CHAIRMAN"),
            website: text(base, "ORG_WEB"),
            address: text(base, "ADDRESS"),
            profile: cleanProfile(text(base, "ORG_PROFILE")),
            businessScope: cleanProfile(text(base, "BUSINESS_SCOPE")),
            employees: Int(number(base, "EMP_NUM") ?? 0),
            founded: dateOnly(text(issue, "FOUND_DATE")),
            listed: dateOnly(text(issue, "LISTING_DATE")),
            registeredCapital: number(base, "REG_CAPITAL") ?? 0
        )
    }

    private static func parseMetrics(_ ops: [String: Any]?) -> (items: [StockMetric], report: String) {
        guard let main = firstRow(ops, "zxzb") else { return ([], "") }
        let other = firstRow(ops, "zxzbOther")

        let reportType = text(main, "REPORT_TYPE")
        let reportDate = dateOnly(text(main, "REPORT_DATE"))
        let report = [reportType, reportDate].filter { !$0.isEmpty }.joined(separator: " · ")

        var metrics: [StockMetric] = []
        func add(_ name: String, _ value: Double?, _ unit: String, change: Double? = nil) {
            guard let value else { return }
            metrics.append(StockMetric(name: name, value: metricText(value, unit: unit), change: change))
        }

        add("每股收益", number(main, "EPSJB"), "元")
        add("每股净资产", number(main, "BPS"), "元")
        add("净资产收益率", number(main, "ROEJQ"), "%")
        add("销售毛利率", number(main, "XSMLL"), "%")
        add("资产负债率", number(main, "ZCFZL"), "%")
        add("营收同比", number(main, "TOTALOPERATEREVETZ"), "%", change: number(main, "TOTALOPERATEREVETZ"))
        add("净利同比", number(main, "PARENTNETPROFITTZ"), "%", change: number(main, "PARENTNETPROFITTZ"))

        let pe = number(other, "PE_TTM") ?? number(other, "PE_DYNAMIC")
        let pb = number(other, "PB_MRQ_REALTIME") ?? number(other, "PB")
        let cap = number(other, "TOTAL_MARKET_CAP")
        add("市盈率", pe, "")
        add("市净率", pb, "")
        add("总市值", cap, "亿")

        return (metrics, report)
    }

    private static func metricText(_ value: Double, unit: String) -> String {
        switch unit {
        case "%": return String(format: "%.2f%%", value)
        case "亿": return String(format: "%.2f亿", value / 100_000_000)
        case "元": return String(format: "%.2f元", value)
        default: return String(format: "%.2f", value)
        }
    }

    private static func parseBusiness(_ biz: [String: Any]?) -> StockBusiness? {
        guard let biz else { return nil }
        let review = firstRow(biz, "jyps")
        let scope = firstRow(biz, "zyfw")
        let segments = rows(biz, "zygcfx")

        let latest = segments.compactMap { text($0, "REPORT_DATE") }.max() ?? ""
        func pick(_ type: String) -> [StockSegment] {
            segments.filter { text($0, "REPORT_DATE") == latest && text($0, "MAINOP_TYPE") == type }
                .compactMap { row in
                    guard let income = number(row, "MAIN_BUSINESS_INCOME") else { return nil }
                    let name = text(row, "ITEM_NAME")
                    guard !name.isEmpty else { return nil }
                    return StockSegment(
                        name: name,
                        income: income,
                        ratio: (number(row, "MBI_RATIO") ?? 0) * 100
                    )
                }
                .sorted { $0.income > $1.income }
                .prefix(4)
                .map { $0 }
        }

        let products = pick("2")
        let regions = pick("3")
        let reviewText = cleanProfile(text(review, "BUSINESS_REVIEW"))
        let scopeText = cleanProfile(text(scope, "BUSINESS_SCOPE"))

        guard !reviewText.isEmpty || !scopeText.isEmpty || !products.isEmpty || !regions.isEmpty else { return nil }
        return StockBusiness(
            reportDate: dateOnly(text(review, "REPORT_DATE")),
            review: reviewText,
            scope: scopeText,
            products: products,
            regions: regions
        )
    }

    private static func parsePerformance(_ profit: [String: Any]?) -> [StockYearPerformance] {
        let list = rows(profit, "yctj_list")
            .sorted { (number($0, "YEAR") ?? 0) < (number($1, "YEAR") ?? 0) }
            .suffix(5)

        return list.compactMap { row in
            guard let year = number(row, "YEAR") else { return nil }
            return StockYearPerformance(
                year: Int(year),
                isEstimate: text(row, "YEAR_MARK") == "E",
                revenue: number(row, "TOTAL_OPERATE_INCOME") ?? 0,
                profit: number(row, "PARENT_NETPROFIT") ?? 0,
                eps: number(row, "EPS") ?? 0,
                roe: number(row, "ROE") ?? 0
            )
        }
    }

    private static func parseEvents(_ ops: [String: Any]?) -> [StockEvent] {
        rows(ops, "zxgg").prefix(5).map { row in
            StockEvent(
                date: shortDate(text(row, "notice_date")),
                title: cleanNoticeTitle(text(row, "title"))
            )
        }
    }

    private static func cleanNoticeTitle(_ raw: String) -> String {
        for separator in [":", "："] {
            if let index = raw.firstIndex(of: Character(separator)) {
                let prefix = raw[..<index]
                if prefix.count <= 10 {
                    return String(raw[raw.index(after: index)...])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return raw
    }

    private static func parseShareholders(_ holder: [String: Any]?) -> StockShareholderInfo? {
        guard let holder else { return nil }
        let countRow = firstRow(holder, "gdrs")
        let controllerRow = firstRow(holder, "sjkzr")
        let structure = firstRow(holder, "ltgf")
        let top = rows(holder, "sdltgd").prefix(5).map { row in
            StockHolder(
                name: text(row, "HOLDER_NAME"),
                ratio: number(row, "FREE_HOLDNUM_RATIO") ?? 0,
                change: holderChange(row)
            )
        }

        let count = Int(number(countRow, "HOLDER_TOTAL_NUM") ?? 0)
        guard count > 0 || !top.isEmpty else { return nil }
        return StockShareholderInfo(
            count: count,
            countChange: number(countRow, "TOTAL_NUM_RATIO") ?? 0,
            focus: text(countRow, "HOLD_FOCUS"),
            controller: text(controllerRow, "HOLDER_NAME"),
            top: Array(top),
            topRatio: number(structure, "HOLD_NUM_RATIO") ?? 0,
            otherFloatRatio: number(structure, "UNLIMITED_SHARES_RATIO") ?? 0
        )
    }

    private static func holderChange(_ row: [String: Any]) -> String {
        let raw = text(row, "HOLD_NUM_CHANGE")
        if let shares = Double(raw) {
            let sign = shares > 0 ? "+" : (shares < 0 ? "-" : "")
            let magnitude = abs(shares)
            if magnitude >= 10_000 {
                return "较上期 \(sign)\(String(format: "%.2f", magnitude / 10_000))万股"
            }
            return "较上期 \(sign)\(String(format: "%.0f", magnitude))股"
        }
        if !raw.isEmpty { return raw }
        if let ratio = number(row, "CHANGE_RATIO") {
            return String(format: "%+.2f%%", ratio)
        }
        return ""
    }

    private static func parseIndustry(
        _ industry: [String: Any]?,
        ops: [String: Any]?,
        company: StockCompany?
    ) -> StockIndustryComparison? {
        guard let industry,
              let main = firstRow(ops, "zxzb"),
              let other = firstRow(ops, "zxzbOther") else {
            return nil
        }

        let averages = rows(industry, "gzbj")
        let average = averages.first {
            text($0, "SECURITY_NAME_ABBR") == "行业平均" || text($0, "SECURITY_CODE") == "行业平均"
        }
        let medians = rows(industry, "dbfxbj")
        let median = medians.first {
            text($0, "SECURITY_NAME_ABBR") == "行业中值" || text($0, "SECURITY_CODE") == "行业中值"
        }
        let scale = firstRow(industry, "gsgm")
        let peers = rows(industry, "gsgm_zsz").compactMap { row -> StockPeer? in
            let name = text(row, "CORRE_SECURITY_NAME")
            guard !name.isEmpty, name != "行业平均", name != "行业中值" else { return nil }
            return StockPeer(
                name: name,
                marketCap: number(row, "TOTAL_CAP") ?? 0,
                revenue: number(row, "TOTAL_OPERATEINCOME") ?? 0,
                profit: number(row, "NETPROFIT") ?? 0
            )
        }.prefix(5)

        let revenue = number(main, "TOTAL_OPERATEINCOME") ?? 0
        let profit = number(main, "PARENT_NETPROFIT") ?? 0
        let netMargin = revenue > 0 ? profit / revenue * 100 : 0

        return StockIndustryComparison(
            industry: company?.industry ?? "",
            pe: number(other, "PE_TTM") ?? number(other, "PE_DYNAMIC") ?? 0,
            pb: number(other, "PB_MRQ_REALTIME") ?? number(other, "PB") ?? 0,
            industryPE: number(average, "PE_TTM") ?? number(average, "PE") ?? 0,
            industryPB: number(average, "PB_MRQ") ?? number(average, "PB") ?? 0,
            roe: number(main, "ROEJQ") ?? 0,
            industryROE: number(median, "ROE_AVG") ?? 0,
            netMargin: netMargin,
            industryNetMargin: number(median, "XSJLL_AVG") ?? 0,
            capRank: Int(number(scale, "TOTAL_CAP_RANK") ?? 0),
            revenueRank: Int(number(scale, "TOTAL_OPERATEINCOME_RANK") ?? 0),
            profitRank: Int(number(scale, "NETPROFIT_RANK") ?? 0),
            peers: Array(peers)
        )
    }

    /// "20261126161427" → "16:14"
    private static func clockText(_ raw: String) -> String {
        guard raw.count >= 12 else { return "" }
        let start = raw.index(raw.startIndex, offsetBy: 8)
        let hour = raw[start..<raw.index(start, offsetBy: 2)]
        let minute = raw[raw.index(start, offsetBy: 2)..<raw.index(start, offsetBy: 4)]
        return "\(hour):\(minute)"
    }
}
