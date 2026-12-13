import Foundation

// MARK: - Phase 3.5 · 深度任务数据模型
//
// 这一层只有值类型，不碰 UI、不碰网络：状态机、质检、HTML 拼装、单测读的都是同一份模型。
// 所有结构体都手写 `init(from:)`，逐字段 `decodeIfPresent`——后续版本加字段，
// 旧任务文件仍然能读出来继续断点续跑（和 ChatMessage / ChatSourceLink 的做法一致）。

/// 宽容的文本解码器：模型经常把同一件事写成字符串 / 数字 / 布尔 / null，
/// 逐字段硬解会让整份计划或报告凭空消失，这里统一转成人类读得懂的字符串。
struct DeepTaskText: Decodable, Hashable {
    let value: String

    init(value: String) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        guard let single = try? decoder.singleValueContainer() else {
            value = ""
            return
        }
        if single.decodeNil() {
            value = ""
            return
        }
        if let text = try? single.decode(String.self) {
            value = text
            return
        }
        if let flag = try? single.decode(Bool.self) {
            value = flag ? "是" : "否"
            return
        }
        if let number = try? single.decode(Int.self) {
            value = String(number)
            return
        }
        if let number = try? single.decode(Double.self) {
            value = DeepTaskText.format(number)
            return
        }
        // 嵌套对象 / 数组：这一格没有可展示的标量，留空但绝不抛
        value = ""
    }

    static func format(_ number: Double) -> String {
        guard number.isFinite else { return "" }
        if number == number.rounded(), abs(number) < 1e15 {
            return String(Int(number))
        }
        return String(format: "%.2f", number)
    }
}

extension KeyedDecodingContainer {
    /// 取一个可能是字符串 / 数字 / 布尔 / null 的字段
    func deepTaskText(_ key: Key) -> String? {
        guard let raw = try? decodeIfPresent(DeepTaskText.self, forKey: key) else { return nil }
        return raw.value
    }

    func deepTaskTexts(_ key: Key) -> [String]? {
        guard let raw = try? decodeIfPresent([DeepTaskText].self, forKey: key) else { return nil }
        return raw.map(\.value)
    }

    func deepTaskTextMap(_ key: Key) -> [String: String]? {
        guard let raw = try? decodeIfPresent([String: DeepTaskText].self, forKey: key) else { return nil }
        return raw.mapValues(\.value)
    }

    func deepTaskRows(_ key: Key) -> [[String]]? {
        guard let raw = try? decodeIfPresent([[DeepTaskText]].self, forKey: key) else { return nil }
        return raw.map { $0.map(\.value) }
    }
}

/// 一个深度任务的生命周期状态。
///
/// `planning` → `awaitingApproval` →（用户点「开始执行」）→ `running`
/// `running` ⇄ `paused`，随时可 `canceled`；全部步骤收口后进入 `verifying`，
/// 最终落到 `completed` / `failed`。
enum DeepTaskStatus: String, Codable, CaseIterable, Hashable {
    case planning
    case awaitingApproval
    case running
    case paused
    case verifying
    case completed
    case failed
    case canceled

    var title: String {
        switch self {
        case .planning: return "正在拆解"
        case .awaitingApproval: return "待确认计划"
        case .running: return "执行中"
        case .paused: return "已暂停"
        case .verifying: return "正在自检"
        case .completed: return "已完成"
        case .failed: return "没跑完"
        case .canceled: return "已取消"
        }
    }

    /// 还在流程里（可以继续/暂停/取消）
    var isActive: Bool {
        switch self {
        case .planning, .awaitingApproval, .running, .paused, .verifying: return true
        case .completed, .failed, .canceled: return false
        }
    }

    var isFinished: Bool { !isActive }

    /// 中断（App 重启 / 切后台被杀）后可以「继续执行」的状态
    var canResume: Bool {
        self == .running || self == .paused || self == .awaitingApproval
    }
}

/// 单个步骤的状态。
enum DeepTaskStepStatus: String, Codable, CaseIterable, Hashable {
    case pending
    case running
    case retrying
    case done
    case degraded
    case skipped

    var title: String {
        switch self {
        case .pending: return "待执行"
        case .running: return "进行中"
        case .retrying: return "改写重试"
        case .done: return "完成"
        case .degraded: return "降级"
        case .skipped: return "跳过"
        }
    }

    var symbol: String {
        switch self {
        case .pending: return "circle.dotted"
        case .running: return "arrow.triangle.2.circlepath"
        case .retrying: return "arrow.clockwise"
        case .done: return "checkmark.circle.fill"
        case .degraded: return "exclamationmark.triangle.fill"
        case .skipped: return "minus.circle"
        }
    }

    /// 有结果（断点续跑时直接跳过）
    var isTerminal: Bool {
        switch self {
        case .done, .degraded, .skipped: return true
        case .pending, .running, .retrying: return false
        }
    }
}

/// 一步该用哪个真实工具。`synthesis` 表示不查外部数据、只做归纳。
enum DeepTaskToolKind: String, Codable, CaseIterable, Hashable, Identifiable {
    case webSearch
    case githubRepo
    case knowledgeBase
    case stock
    case discover
    case synthesis

    var id: String { rawValue }

    var title: String {
        switch self {
        case .webSearch: return "联网核实"
        case .githubRepo: return "读 GitHub 仓库"
        case .knowledgeBase: return "查本机资料库"
        case .stock: return "查行情"
        case .discover: return "查今日资讯"
        case .synthesis: return "归纳汇总"
        }
    }

    var symbol: String {
        switch self {
        case .webSearch: return "globe"
        case .githubRepo: return "chevron.left.forwardslash.chevron.right"
        case .knowledgeBase: return "books.vertical"
        case .stock: return "chart.line.uptrend.xyaxis"
        case .discover: return "newspaper"
        case .synthesis: return "square.stack.3d.up"
        }
    }

    /// 真正去查外部数据的步骤（自检「覆盖」只看这些）
    var isResearch: Bool { self != .synthesis }

    /// 模型可能给出别的词：能认的尽量认，认不出退回联网核实
    static func parsed(_ raw: String) -> DeepTaskToolKind {
        let compact = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")

        // 先按 rawValue 忽略大小写精确匹配（webSearch / websearch / Web_Search 都能认）
        if let exact = DeepTaskToolKind.allCases.first(where: { $0.rawValue.lowercased() == compact }) {
            return exact
        }
        if compact.contains("github") || compact.contains("repo") { return .githubRepo }
        if compact.contains("knowledge") || compact.contains("library") || raw.contains("资料") {
            return .knowledgeBase
        }
        if compact.contains("stock") || compact.contains("quote") || raw.contains("行情") {
            return .stock
        }
        if compact.contains("discover") || compact.contains("news") || raw.contains("资讯") {
            return .discover
        }
        if compact.contains("synth") || raw.contains("归纳") || raw.contains("总结") {
            return .synthesis
        }
        if compact.contains("web") || compact.contains("search") || raw.contains("联网") {
            return .webSearch
        }
        return .webSearch
    }
}

/// 计划里的一步。
struct DeepTaskStep: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var query: String
    var toolHint: DeepTaskToolKind
    var expectedOutput: String
    /// 只允许依赖**排在前面**的步骤；normalize 会把非法依赖剔掉，保证 DAG 一定收敛
    var dependsOn: [String]
    var status: DeepTaskStepStatus
    var retryCount: Int
    var errorNote: String?

    init(
        id: String = UUID().uuidString,
        title: String,
        query: String,
        toolHint: DeepTaskToolKind = .webSearch,
        expectedOutput: String = "",
        dependsOn: [String] = [],
        status: DeepTaskStepStatus = .pending,
        retryCount: Int = 0,
        errorNote: String? = nil
    ) {
        self.id = id
        self.title = title
        self.query = query
        self.toolHint = toolHint
        self.expectedOutput = expectedOutput
        self.dependsOn = dependsOn
        self.status = status
        self.retryCount = retryCount
        self.errorNote = errorNote
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, query, toolHint, expectedOutput, dependsOn, status, retryCount, errorNote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.deepTaskText(.id) ?? UUID().uuidString
        title = container.deepTaskText(.title) ?? ""
        query = container.deepTaskText(.query) ?? ""
        expectedOutput = container.deepTaskText(.expectedOutput) ?? ""
        dependsOn = container.deepTaskTexts(.dependsOn) ?? []
        status = (try? container.decodeIfPresent(DeepTaskStepStatus.self, forKey: .status)) ?? .pending
        retryCount = max(0, (try? container.decodeIfPresent(Int.self, forKey: .retryCount)) ?? 0)
        errorNote = container.deepTaskText(.errorNote)

        // toolHint 可能是拼错的字符串或直接是函数对象，认不出就退回联网核实，不让整份计划消失
        if let raw = container.deepTaskText(.toolHint) {
            toolHint = DeepTaskToolKind.parsed(raw)
        } else {
            toolHint = .webSearch
        }

        if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            id = UUID().uuidString
        }
    }

    /// 「第 4 步 · 查 GitHub 星数」
    var displayTitle: String {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty { return cleaned }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? toolHint.title : query
    }
}

/// 一份计划：先给用户看、允许改，再开跑。
struct DeepTaskPlan: Codable, Hashable {
    var summary: String
    var steps: [DeepTaskStep]

    init(summary: String = "", steps: [DeepTaskStep] = []) {
        self.summary = summary
        self.steps = steps
    }

    private enum CodingKeys: String, CodingKey {
        case summary, steps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        summary = container.deepTaskText(.summary) ?? ""
        steps = (try? container.decodeIfPresent([DeepTaskStep].self, forKey: .steps)) ?? []
    }

    var isEmpty: Bool { steps.isEmpty }

    var pendingSteps: [DeepTaskStep] {
        steps.filter { !$0.status.isTerminal }
    }

    func step(id: String) -> DeepTaskStep? {
        steps.first { $0.id == id }
    }

    var doneCount: Int {
        steps.filter { $0.status == .done }.count
    }

    var terminalCount: Int {
        steps.filter { $0.status.isTerminal }.count
    }

    /// 真正去查外部数据、且没被降级/跳过的步骤
    var satisfiedResearchSteps: [DeepTaskStep] {
        steps.filter { $0.toolHint.isResearch && $0.status == .done }
    }

    var researchStepCount: Int {
        steps.filter { $0.toolHint.isResearch }.count
    }

    /// 去重 id、剔掉非法依赖、限制步数上限，保证调度一定能收敛。
    ///
    /// 依赖只允许指向**排在它前面**的步骤：这样天然无环，
    /// 波次调度永远有「可执行的一批」，不会出现互相等待的死锁。
    @discardableResult
    mutating func normalize(goal: String = "", maxSteps: Int = DeepTaskBudget.standard.maxSteps) -> DeepTaskPlan {
        let limit = max(1, maxSteps)

        var cleanedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanedSummary.isEmpty {
            let trimmedGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
            cleanedSummary = trimmedGoal.isEmpty
                ? "把目标拆成几步，先查实据再给结论"
                : "围绕「\(trimmedGoal)」拆成可执行的调研步骤"
        }
        summary = cleanedSummary

        if steps.isEmpty {
            self = DeepTaskPlanParser.fallback(goal: goal, maxSteps: limit)
            return self
        }

        var seenIDs = Set<String>()
        var normalized: [DeepTaskStep] = []

        for var step in steps {
            var title = step.title.trimmingCharacters(in: .whitespacesAndNewlines)
            var query = step.query.trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty { title = query }
            if query.isEmpty { query = title }
            if title.isEmpty { continue }

            step.title = title
            step.query = query
            step.expectedOutput = step.expectedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            step.retryCount = max(0, step.retryCount)
            if step.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                step.id = "step-\(normalized.count + 1)"
            }
            if seenIDs.contains(step.id) {
                step.id = "\(step.id)-\(normalized.count + 1)"
            }
            if seenIDs.contains(step.id) {
                step.id = "step-\(UUID().uuidString)"
            }
            seenIDs.insert(step.id)

            // 只保留指向已收下的前序步骤的依赖
            let validIDs = Set(normalized.map(\.id))
            var dedupedDependencies: [String] = []
            for dependency in step.dependsOn where dependency != step.id {
                guard validIDs.contains(dependency) else { continue }
                if !dedupedDependencies.contains(dependency) {
                    dedupedDependencies.append(dependency)
                }
            }
            step.dependsOn = dedupedDependencies

            normalized.append(step)
            if normalized.count >= limit { break }
        }

        if normalized.isEmpty {
            self = DeepTaskPlanParser.fallback(goal: goal, maxSteps: limit)
            return self
        }

        steps = normalized
        return self
    }
}

/// 一步跑完提炼出来的「精简笔记」。子步骤之间只传这个，主上下文永远不会被原始网页撑爆。
struct DeepTaskStepNote: Identifiable, Codable, Hashable {
    var stepId: String
    var title: String
    var keyFacts: [String]
    var metrics: [String: String]
    var sources: [ChatSourceLink]
    var isDegraded: Bool
    var completedAt: Date
    var durationMs: Int
    var errorNote: String?

    var id: String { stepId }

    init(
        stepId: String,
        title: String,
        keyFacts: [String] = [],
        metrics: [String: String] = [:],
        sources: [ChatSourceLink] = [],
        isDegraded: Bool = false,
        completedAt: Date = Date(),
        durationMs: Int = 0,
        errorNote: String? = nil
    ) {
        self.stepId = stepId
        self.title = title
        self.keyFacts = keyFacts
        self.metrics = metrics
        self.sources = sources
        self.isDegraded = isDegraded
        self.completedAt = completedAt
        self.durationMs = max(0, durationMs)
        self.errorNote = errorNote
    }

    private enum CodingKeys: String, CodingKey {
        case stepId, title, keyFacts, metrics, sources, isDegraded, completedAt, durationMs, errorNote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stepId = container.deepTaskText(.stepId) ?? ""
        title = container.deepTaskText(.title) ?? ""
        keyFacts = container.deepTaskTexts(.keyFacts) ?? []
        metrics = container.deepTaskTextMap(.metrics) ?? [:]
        sources = (try? container.decodeIfPresent([ChatSourceLink].self, forKey: .sources)) ?? []
        isDegraded = (try? container.decodeIfPresent(Bool.self, forKey: .isDegraded)) ?? false
        completedAt = (try? container.decodeIfPresent(Date.self, forKey: .completedAt)) ?? Date()
        durationMs = max(0, (try? container.decodeIfPresent(Int.self, forKey: .durationMs)) ?? 0)
        errorNote = container.deepTaskText(.errorNote)
    }

    /// 「9 条事实 · 3 个来源 · 2.4s」
    var metaLine: String {
        var pieces: [String] = []
        if !keyFacts.isEmpty { pieces.append("\(keyFacts.count) 条事实") }
        if !metrics.isEmpty { pieces.append("\(metrics.count) 项指标") }
        if !sources.isEmpty { pieces.append("\(sources.count) 个来源") }
        if durationMs > 0 {
            pieces.append(durationMs < 1000
                ? "\(durationMs)ms"
                : String(format: "%.1fs", Double(durationMs) / 1000))
        }
        if isDegraded { pieces.append("降级") }
        return pieces.joined(separator: " · ")
    }
}

/// 柱状图里的一根柱子。
struct DeepTaskChartBar: Identifiable, Codable, Hashable {
    var label: String
    var value: Double
    var note: String

    var id: String { label + "|" + note + "|" + DeepTaskText.format(value) }

    init(label: String, value: Double, note: String = "") {
        self.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        // 无穷 / NaN 一律收成 0：图表和 HTML 里都不该出现 NaN
        self.value = value.isFinite ? value : 0
        self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case label, value, note
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        label = container.deepTaskText(.label) ?? ""
        note = container.deepTaskText(.note) ?? ""
        // 模型经常把数值写成字符串（"12.5%" / "12,480"）
        let raw = container.deepTaskText(.value) ?? ""
        let cleaned = raw
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "，", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = Double(cleaned) ?? 0
        value = parsed.isFinite ? parsed : 0
    }
}

/// 一组对比柱：一个标题、一个单位、若干根柱。
struct DeepTaskChartSeries: Identifiable, Codable, Hashable {
    var title: String
    var unit: String
    var bars: [DeepTaskChartBar]

    var id: String {
        title + "|" + bars.map(\.id).joined(separator: ",")
    }

    init(title: String, unit: String = "", bars: [DeepTaskChartBar] = []) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.unit = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bars = bars
    }

    private enum CodingKeys: String, CodingKey {
        case title, unit, bars
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = container.deepTaskText(.title) ?? ""
        unit = container.deepTaskText(.unit) ?? ""
        bars = (try? container.decodeIfPresent([DeepTaskChartBar].self, forKey: .bars)) ?? []
    }

    var isDrawable: Bool { !bars.isEmpty }

    /// 归一化后的最大绝对值：全 0 / 空柱时给 1，避免除以 0 出现 NaN
    var scaleReference: Double {
        let peak = bars.map { abs($0.value) }.max() ?? 0
        return peak > 0 && peak.isFinite ? peak : 1
    }
}

/// 报告里的一个板块。
struct DeepTaskReportSection: Identifiable, Codable, Hashable {
    var heading: String
    var bullets: [String]

    var id: String {
        heading + "|" + bullets.joined(separator: "|")
    }

    init(heading: String, bullets: [String] = []) {
        self.heading = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bullets = bullets
    }

    private enum CodingKeys: String, CodingKey {
        case heading, bullets
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        heading = container.deepTaskText(.heading) ?? ""
        bullets = container.deepTaskTexts(.bullets) ?? []
    }
}

/// 最终交付物：强类型报告载荷。HTML / PDF / 资料库入库都从这里取数据。
struct DeepTaskReportPayload: Codable, Hashable {
    var title: String
    var executiveSummary: String
    var comparisonHeaders: [String]
    /// 每一行的列数会按表头自动补齐/截断，模型少给一格也不会把表格撑破
    var comparisonRows: [[String]]
    var chartSeries: [DeepTaskChartSeries]
    var sections: [DeepTaskReportSection]
    var actionItems: [String]
    var dataGaps: [String]
    var sources: [ChatSourceLink]
    var generatedAt: Date

    init(
        title: String = "",
        executiveSummary: String = "",
        comparisonHeaders: [String] = [],
        comparisonRows: [[String]] = [],
        chartSeries: [DeepTaskChartSeries] = [],
        sections: [DeepTaskReportSection] = [],
        actionItems: [String] = [],
        dataGaps: [String] = [],
        sources: [ChatSourceLink] = [],
        generatedAt: Date = Date()
    ) {
        self.title = title
        self.executiveSummary = executiveSummary
        self.comparisonHeaders = comparisonHeaders
        self.comparisonRows = comparisonRows
        self.chartSeries = chartSeries
        self.sections = sections
        self.actionItems = actionItems
        self.dataGaps = dataGaps
        self.sources = sources
        self.generatedAt = generatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case title, executiveSummary, comparisonHeaders, comparisonRows
        case chartSeries, sections, actionItems, dataGaps, sources, generatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = container.deepTaskText(.title) ?? ""
        executiveSummary = container.deepTaskText(.executiveSummary) ?? ""
        comparisonHeaders = container.deepTaskTexts(.comparisonHeaders) ?? []
        comparisonRows = container.deepTaskRows(.comparisonRows) ?? []
        chartSeries = (try? container.decodeIfPresent([DeepTaskChartSeries].self, forKey: .chartSeries)) ?? []
        sections = (try? container.decodeIfPresent([DeepTaskReportSection].self, forKey: .sections)) ?? []
        actionItems = container.deepTaskTexts(.actionItems) ?? []
        dataGaps = container.deepTaskTexts(.dataGaps) ?? []
        sources = (try? container.decodeIfPresent([ChatSourceLink].self, forKey: .sources)) ?? []
        generatedAt = (try? container.decodeIfPresent(Date.self, forKey: .generatedAt)) ?? Date()

        // 空标题 / 空板块不展示，但保留其余内容
        let headerCount = max(comparisonHeaders.count, comparisonRows.map(\.count).max() ?? 0)
        if comparisonHeaders.count < headerCount {
            var padded = comparisonHeaders
            while padded.count < headerCount { padded.append("第 \(padded.count + 1) 列") }
            comparisonHeaders = padded
        }
        comparisonRows = comparisonRows.map { DeepTaskReportPayload.paddedRow($0, headerCount: headerCount) }
    }

    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && executiveSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && sections.isEmpty
    }

    var drawableSeries: [DeepTaskChartSeries] { chartSeries.filter(\.isDrawable) }

    /// 把一行补齐到表头长度：模型缺列时不留空洞，多出来的列直接丢掉
    static func paddedRow(_ row: [String], headerCount: Int) -> [String] {
        guard headerCount > 0 else { return row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
        var padded = row.prefix(headerCount).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        while padded.count < headerCount { padded.append("—") }
        return padded
    }

    /// 去重后的可点击来源（非法链接不参与展示，但留着也没意义，这里直接过滤）
    var validSources: [ChatSourceLink] {
        var seen = Set<String>()
        var result: [ChatSourceLink] = []
        for source in sources {
            guard let link = source.link else { continue }
            let key = link.absoluteString
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(source)
        }
        return result
    }
}

/// 自验货结果。不只给人看，也决定要不要做那一次定向修补。
struct DeepTaskVerificationReport: Codable, Hashable {
    var passed: Bool
    var issues: [String]
    /// 定向修补之后被消掉的告警
    var fixedIssues: [String]
    var repaired: Bool
    var coveredStepCount: Int
    var totalResearchSteps: Int
    var sourceCount: Int
    var chartCount: Int
    var htmlByteCount: Int
    var checkedAt: Date

    init(
        passed: Bool,
        issues: [String] = [],
        fixedIssues: [String] = [],
        repaired: Bool = false,
        coveredStepCount: Int = 0,
        totalResearchSteps: Int = 0,
        sourceCount: Int = 0,
        chartCount: Int = 0,
        htmlByteCount: Int = 0,
        checkedAt: Date = Date()
    ) {
        self.passed = passed
        self.issues = issues
        self.fixedIssues = fixedIssues
        self.repaired = repaired
        self.coveredStepCount = coveredStepCount
        self.totalResearchSteps = totalResearchSteps
        self.sourceCount = sourceCount
        self.chartCount = chartCount
        self.htmlByteCount = htmlByteCount
        self.checkedAt = checkedAt
    }

    private enum CodingKeys: String, CodingKey {
        case passed, issues, fixedIssues, repaired
        case coveredStepCount, totalResearchSteps, sourceCount, chartCount, htmlByteCount, checkedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        passed = (try? container.decodeIfPresent(Bool.self, forKey: .passed)) ?? false
        issues = (try? container.decodeIfPresent([String].self, forKey: .issues)) ?? []
        fixedIssues = (try? container.decodeIfPresent([String].self, forKey: .fixedIssues)) ?? []
        repaired = (try? container.decodeIfPresent(Bool.self, forKey: .repaired)) ?? false
        coveredStepCount = (try? container.decodeIfPresent(Int.self, forKey: .coveredStepCount)) ?? 0
        totalResearchSteps = (try? container.decodeIfPresent(Int.self, forKey: .totalResearchSteps)) ?? 0
        sourceCount = (try? container.decodeIfPresent(Int.self, forKey: .sourceCount)) ?? 0
        chartCount = (try? container.decodeIfPresent(Int.self, forKey: .chartCount)) ?? 0
        htmlByteCount = (try? container.decodeIfPresent(Int.self, forKey: .htmlByteCount)) ?? 0
        checkedAt = (try? container.decodeIfPresent(Date.self, forKey: .checkedAt)) ?? Date()
    }

    /// 交付卡上的自检行：「已完成 9/10 步 · 14 个真实来源 · 自检通过」
    var summaryLine: String {
        var pieces: [String] = []
        if totalResearchSteps > 0 {
            pieces.append("已覆盖 \(coveredStepCount)/\(totalResearchSteps) 个调研步骤")
        }
        if sourceCount > 0 { pieces.append("\(sourceCount) 个真实来源") }
        pieces.append(passed ? "自检通过" : "自检发现 \(issues.count) 处缺口")
        return pieces.joined(separator: " · ")
    }
}

/// 硬护栏：防止模型拆出 40 步、每步重试 10 次把 API 额度烧穿。
struct DeepTaskBudget: Codable, Hashable {
    var maxSteps: Int
    var maxRetriesPerStep: Int
    var maxConcurrency: Int
    var stepTimeoutSeconds: Double
    var maxTotalDurationSeconds: Double

    init(
        maxSteps: Int = 12,
        maxRetriesPerStep: Int = 2,
        maxConcurrency: Int = 3,
        stepTimeoutSeconds: Double = 25,
        maxTotalDurationSeconds: Double = 300
    ) {
        self.maxSteps = maxSteps
        self.maxRetriesPerStep = maxRetriesPerStep
        self.maxConcurrency = maxConcurrency
        self.stepTimeoutSeconds = stepTimeoutSeconds
        self.maxTotalDurationSeconds = maxTotalDurationSeconds
    }

    static let standard = DeepTaskBudget()

    private enum CodingKeys: String, CodingKey {
        case maxSteps, maxRetriesPerStep, maxConcurrency, stepTimeoutSeconds, maxTotalDurationSeconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let base = DeepTaskBudget.standard
        // 旧文件缺字段 / 存了 0 或负数：一律回落到默认硬护栏，绝不放宽
        maxSteps = Self.clamp(
            (try? container.decodeIfPresent(Int.self, forKey: .maxSteps)) ?? base.maxSteps,
            1...24,
            fallback: base.maxSteps
        )
        maxRetriesPerStep = Self.clamp(
            (try? container.decodeIfPresent(Int.self, forKey: .maxRetriesPerStep)) ?? base.maxRetriesPerStep,
            0...2,
            fallback: base.maxRetriesPerStep
        )
        maxConcurrency = Self.clamp(
            (try? container.decodeIfPresent(Int.self, forKey: .maxConcurrency)) ?? base.maxConcurrency,
            1...4,
            fallback: base.maxConcurrency
        )
        let stepTimeout = (try? container.decodeIfPresent(Double.self, forKey: .stepTimeoutSeconds))
            ?? base.stepTimeoutSeconds
        stepTimeoutSeconds = stepTimeout.isFinite && stepTimeout >= 5 && stepTimeout <= 90
            ? stepTimeout
            : base.stepTimeoutSeconds
        let total = (try? container.decodeIfPresent(Double.self, forKey: .maxTotalDurationSeconds))
            ?? base.maxTotalDurationSeconds
        maxTotalDurationSeconds = total.isFinite && total >= 30 && total <= 1800
            ? total
            : base.maxTotalDurationSeconds
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>, fallback: Int) -> Int {
        guard range.contains(value) else { return fallback }
        return value
    }

    /// 运行前再收一次口，避免有人从 UI 传进越界值
    func normalized() -> DeepTaskBudget {
        DeepTaskBudget(
            maxSteps: min(max(maxSteps, 1), 24),
            maxRetriesPerStep: min(max(maxRetriesPerStep, 0), 2),
            maxConcurrency: min(max(maxConcurrency, 1), 4),
            stepTimeoutSeconds: min(max(stepTimeoutSeconds, 5), 90),
            maxTotalDurationSeconds: min(max(maxTotalDurationSeconds, 30), 1800)
        )
    }
}

/// 一个完整任务：断点续跑靠它整份落盘。
struct DeepTaskRecord: Identifiable, Codable, Hashable {
    var id: String
    var goal: String
    var status: DeepTaskStatus
    var plan: DeepTaskPlan
    var stepResults: [String: DeepTaskStepNote]
    var userGuidance: [String]
    var report: DeepTaskReportPayload?
    var htmlRelativePath: String?
    var verification: DeepTaskVerificationReport?
    var createdAt: Date
    var updatedAt: Date
    var budget: DeepTaskBudget
    /// 计划拆解 / 报告生成失败时的一句实话，界面直接展示
    var errorNote: String?

    init(
        id: String = UUID().uuidString,
        goal: String,
        status: DeepTaskStatus = .planning,
        plan: DeepTaskPlan = DeepTaskPlan(),
        stepResults: [String: DeepTaskStepNote] = [:],
        userGuidance: [String] = [],
        report: DeepTaskReportPayload? = nil,
        htmlRelativePath: String? = nil,
        verification: DeepTaskVerificationReport? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        budget: DeepTaskBudget = .standard,
        errorNote: String? = nil
    ) {
        self.id = id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? UUID().uuidString : id
        self.goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        self.status = status
        self.plan = plan
        self.stepResults = stepResults
        self.userGuidance = userGuidance
        self.report = report
        self.htmlRelativePath = htmlRelativePath
        self.verification = verification
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.budget = budget.normalized()
        self.errorNote = errorNote
    }

    private enum CodingKeys: String, CodingKey {
        case id, goal, status, plan, stepResults, userGuidance, report
        case htmlRelativePath, verification, createdAt, updatedAt, budget, errorNote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallbackID = UUID().uuidString
        id = container.deepTaskText(.id) ?? fallbackID
        if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { id = fallbackID }
        goal = container.deepTaskText(.goal) ?? ""
        status = (try? container.decodeIfPresent(DeepTaskStatus.self, forKey: .status)) ?? .paused
        plan = (try? container.decodeIfPresent(DeepTaskPlan.self, forKey: .plan)) ?? DeepTaskPlan()
        stepResults = (try? container.decodeIfPresent([String: DeepTaskStepNote].self, forKey: .stepResults)) ?? [:]
        userGuidance = container.deepTaskTexts(.userGuidance) ?? []
        report = try? container.decodeIfPresent(DeepTaskReportPayload.self, forKey: .report)
        htmlRelativePath = container.deepTaskText(.htmlRelativePath)
        verification = try? container.decodeIfPresent(DeepTaskVerificationReport.self, forKey: .verification)
        createdAt = (try? container.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? container.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? createdAt
        budget = ((try? container.decodeIfPresent(DeepTaskBudget.self, forKey: .budget)) ?? .standard).normalized()
        errorNote = container.deepTaskText(.errorNote)

        // 旧文件里可能有已不存在的步骤笔记：保留但不动，调度只看 plan.steps
    }

    // MARK: - 派生信息（界面 / 单测共用同一口径）

    var doneCount: Int { plan.steps.filter { $0.status == .done }.count }
    var degradedCount: Int { plan.steps.filter { $0.status == .degraded }.count }
    var skippedCount: Int { plan.steps.filter { $0.status == .skipped }.count }
    var terminalCount: Int { plan.steps.filter { $0.status.isTerminal }.count }
    var totalSteps: Int { plan.steps.count }
    var pendingCount: Int { plan.steps.filter { !$0.status.isTerminal }.count }

    var sourceCount: Int { report?.validSources.count ?? collectSources().count }

    var isAllTerminal: Bool {
        !plan.steps.isEmpty && plan.steps.allSatisfy { $0.status.isTerminal }
    }

    var progressText: String {
        switch status {
        case .planning: return "正在拆解目标…"
        case .awaitingApproval: return "计划已就绪 · \(totalSteps) 步，等你确认"
        case .verifying: return "步骤 \(terminalCount)/\(totalSteps) · 正在自检并生成报告…"
        case .completed: return "步骤 \(terminalCount)/\(totalSteps) · 报告已生成"
        case .paused: return "步骤 \(terminalCount)/\(totalSteps) · 已暂停，随时继续"
        case .canceled: return "已取消（完成的 \(doneCount) 步保留）"
        case .failed: return "没跑完 · 完成的 \(doneCount) 步已保留"
        case .running:
            if let running = plan.steps.first(where: { $0.status == .running || $0.status == .retrying }) {
                let marker = running.status == .retrying ? "正在改写重试" : "正在并发调研"
                return "步骤 \(terminalCount + 1)/\(totalSteps) · \(marker)「\(running.displayTitle)」"
            }
            return "步骤 \(terminalCount)/\(totalSteps) · 准备下一步…"
        }
    }

    func note(stepID: String) -> DeepTaskStepNote? {
        stepResults[stepID]
    }

    /// 汇总所有完成步骤的来源（去重、只留可点链接）
    func collectSources() -> [ChatSourceLink] {
        var seen = Set<String>()
        var result: [ChatSourceLink] = []
        for step in plan.steps {
            guard let note = stepResults[step.id] else { continue }
            for source in note.sources {
                guard let link = source.link else { continue }
                let key = link.absoluteString
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                result.append(source)
            }
        }
        return result
    }

    /// 子步骤拿到的上游笔记：只给 `dependsOn` 里的步骤，别的一律不给。
    func upstreamNotes(for step: DeepTaskStep) -> [DeepTaskStepNote] {
        step.dependsOn.compactMap { stepResults[$0] }
    }

    /// 打断点后把「进行中/重试中」的步骤收回待执行：已完成的成果保留，
    /// 半路中断的步骤续跑时重来一次（而不是永远卡在 running）。
    mutating func recoverInterruptedSteps() {
        for index in plan.steps.indices {
            let current = plan.steps[index].status
            if current == .running || current == .retrying {
                plan.steps[index].status = .pending
            }
        }
    }
}

/// 历史列表用的一行索引。存在 `agent_tasks/index.json` 里，避免逐条读大 JSON。
struct DeepTaskIndexEntry: Identifiable, Codable, Hashable {
    var id: String
    var goal: String
    var status: DeepTaskStatus
    var stepCount: Int
    var doneCount: Int
    var hasReport: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String,
        goal: String,
        status: DeepTaskStatus,
        stepCount: Int,
        doneCount: Int,
        hasReport: Bool,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.goal = goal
        self.status = status
        self.stepCount = stepCount
        self.doneCount = doneCount
        self.hasReport = hasReport
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(record: DeepTaskRecord) {
        self.init(
            id: record.id,
            goal: record.goal,
            status: record.status,
            stepCount: record.totalSteps,
            doneCount: record.doneCount,
            hasReport: record.report != nil,
            createdAt: record.createdAt,
            updatedAt: record.updatedAt
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, goal, status, stepCount, doneCount, hasReport, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.deepTaskText(.id) ?? UUID().uuidString
        goal = container.deepTaskText(.goal) ?? ""
        status = (try? container.decodeIfPresent(DeepTaskStatus.self, forKey: .status)) ?? .paused
        stepCount = (try? container.decodeIfPresent(Int.self, forKey: .stepCount)) ?? 0
        doneCount = (try? container.decodeIfPresent(Int.self, forKey: .doneCount)) ?? 0
        hasReport = (try? container.decodeIfPresent(Bool.self, forKey: .hasReport)) ?? false
        createdAt = (try? container.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? container.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? createdAt
    }

    /// 「步骤 9/10 · 12月16日 21:30」
    var progressText: String {
        "步骤 \(doneCount)/\(stepCount)"
    }
}