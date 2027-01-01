import Foundation

/// 把「一堆 StepNote」确定性地压成一份可交付的报告载荷。
///
/// 它既是模型报告解析失败时的兜底，也是自检发现缺口时的定向修补来源：
/// 同一份代码路径，单测可以逐条断言，不需要联网、不需要模型。
enum DeepTaskReportComposer {
    // MARK: - 确定性基线

    static func baseline(record: DeepTaskRecord, now: Date = Date()) -> DeepTaskReportPayload {
        let steps = record.plan.steps
        let researchSteps = steps.filter { $0.toolHint.isResearch }
        let doneSteps = steps.filter { $0.status == .done }
        let degradedSteps = steps.filter { $0.status == .degraded || $0.status == .skipped }
        let sources = record.collectSources()

        var summaryPieces: [String] = []
        summaryPieces.append("这次一共拆了 \(steps.count) 步，完成 \(record.doneCount) 步")
        if degradedSteps.count > 0 { summaryPieces.append("\(degradedSteps.count) 步如实降级") }
        if !researchSteps.isEmpty {
            summaryPieces.append("覆盖 \(researchSteps.filter { $0.status == .done }.count)/\(researchSteps.count) 个调研维度")
        }
        if !sources.isEmpty {
            summaryPieces.append("引用 \(sources.count) 个可点击来源")
        } else {
            summaryPieces.append("这次没有拿到可点击来源")
        }
        let executiveSummary = summaryPieces.joined(separator: "；") + "。"

        var sections: [DeepTaskReportSection] = []
        for step in doneSteps {
            guard let note = record.stepResults[step.id], !note.isDegraded else { continue }
            var bullets = Array(note.keyFacts.prefix(6))
            if !note.metrics.isEmpty {
                let metricLine = note.metrics
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)：\($0.value)" }
                    .joined(separator: "；")
                bullets.append("关键数据：" + metricLine)
            }
            guard !bullets.isEmpty else { continue }
            sections.append(DeepTaskReportSection(heading: step.displayTitle, bullets: bullets))
        }

        let comparison = comparisonTable(record)
        let charts = charts(record)

        var actionItems: [String] = []
        for step in researchSteps where step.status == .done {
            actionItems.append("用「\(step.displayTitle)」的实据核对结论，把它落成可执行的一步")
        }
        for step in degradedSteps {
            let reason = record.stepResults[step.id]?.errorNote ?? step.errorNote ?? "没查到可用实据"
            actionItems.append("补查「\(step.displayTitle)」：\(reason)")
        }
        if actionItems.isEmpty {
            actionItems.append("把目标拆成 3–5 个可验证的小步，先补一手资料再决策")
        }

        var gaps: [String] = []
        for step in degradedSteps {
            let reason = record.stepResults[step.id]?.errorNote ?? step.errorNote ?? "结果为空"
            gaps.append("「\(step.displayTitle)」没拿到可用实据：\(reason)")
        }
        if sources.isEmpty {
            gaps.append("这次没有拿到可点击来源，结论只基于本机已有信息")
        }

        return sanitized(
            DeepTaskReportPayload(
                title: fallbackTitle(record.goal),
                executiveSummary: executiveSummary,
                comparisonHeaders: comparison.headers,
                comparisonRows: comparison.rows,
                chartSeries: charts,
                sections: sections,
                actionItems: actionItems,
                dataGaps: gaps,
                sources: sources,
                generatedAt: now
            )
        )
    }

    static func fallbackTitle(_ goal: String) -> String {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "深度调研报告" }
        let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
        let clipped = firstLine.count > 34 ? String(firstLine.prefix(34)) + "…" : firstLine
        return "调研报告：" + clipped
    }

    // MARK: - 模型草稿合并（保证交付物永远完整）

    /// 把模型草稿合进确定性基线：模型给得更丰富就用模型的，模型漏了就用基线补齐。
    /// 这样无论模型输出什么，报告都至少有标题、摘要、结论、行动清单和来源。
    static func merge(
        draft: DeepTaskReportPayload?,
        record: DeepTaskRecord,
        now: Date = Date()
    ) -> DeepTaskReportPayload {
        let base = baseline(record: record, now: now)
        guard let draft else { return base }

        var result = draft
        result.title = trimmedOrFallback(result.title, base.title)
        result.executiveSummary = trimmedOrFallback(result.executiveSummary, base.executiveSummary)

        if result.comparisonRows.isEmpty || result.comparisonHeaders.isEmpty {
            result.comparisonHeaders = base.comparisonHeaders
            result.comparisonRows = base.comparisonRows
        }
        if result.drawableSeries.isEmpty {
            result.chartSeries = base.chartSeries
        }
        if result.actionItems.isEmpty {
            result.actionItems = base.actionItems
        }

        // 数据缺口是「诚实」底线：模型没写的，基线里有的必须补回来
        result.dataGaps = mergedUnique(result.dataGaps, base.dataGaps)

        // 每个非降级调研步骤都必须被正文覆盖，模型漏了就补一节
        result.sections = sectionsCoveringAllSteps(result.sections, base: base, record: record)

        // 来源永远以真实可点击链接为准，并集去重
        result.sources = mergedSources(result.sources, base.sources)

        return sanitized(result)
    }

    /// 定向修补：自检发现缺口后最多跑一轮，全部走确定性逻辑，不再多烧一次模型调用
    static func repair(
        payload: DeepTaskReportPayload,
        record: DeepTaskRecord,
        now: Date = Date()
    ) -> DeepTaskReportPayload {
        merge(draft: payload, record: record, now: now)
    }

    private static func trimmedOrFallback(_ value: String, _ fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private static func mergedUnique(_ lhs: [String], _ rhs: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in lhs + rhs {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    private static func mergedSources(_ lhs: [ChatSourceLink], _ rhs: [ChatSourceLink]) -> [ChatSourceLink] {
        var seen = Set<String>()
        var result: [ChatSourceLink] = []
        for source in lhs + rhs {
            guard let link = source.link else { continue }
            let key = link.absoluteString
            guard seen.insert(key).inserted else { continue }
            result.append(source)
        }
        return result
    }

    /// 覆盖检查：正文（板块标题 + 要点 + 摘要）里要能读到这一步的标题或它的实据
    private static func sectionsCoveringAllSteps(
        _ sections: [DeepTaskReportSection],
        base: DeepTaskReportPayload,
        record: DeepTaskRecord
    ) -> [DeepTaskReportSection] {
        var result = sections
        let baseSections = Dictionary(
            base.sections.map { (DeepTaskReplanMerger.normalizedTitle($0.heading), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for step in record.plan.steps where step.toolHint.isResearch && step.status == .done {
            guard let note = record.stepResults[step.id], !note.isDegraded else { continue }
            let covered = result.contains { section in
                sectionCovers(section, step: step, note: note)
            }
            guard !covered else { continue }
            if let baseSection = baseSections[DeepTaskReplanMerger.normalizedTitle(step.displayTitle)] {
                result.append(baseSection)
            } else {
                result.append(DeepTaskReportSection(
                    heading: step.displayTitle,
                    bullets: Array(note.keyFacts.prefix(4))
                ))
            }
        }
        return result
    }

    private static func sectionCovers(
        _ section: DeepTaskReportSection,
        step: DeepTaskStep,
        note: DeepTaskStepNote
    ) -> Bool {
        let heading = DeepTaskReplanMerger.normalizedTitle(section.heading)
        if !heading.isEmpty, heading == DeepTaskReplanMerger.normalizedTitle(step.displayTitle) {
            return true
        }
        let haystack = DeepTaskReplanMerger.normalizedTitle(
            ([section.heading] + section.bullets).joined(separator: " ")
        )
        guard !haystack.isEmpty else { return false }
        if haystack.contains(DeepTaskReplanMerger.normalizedTitle(step.displayTitle)) { return true }
        // 至少要有一条实据出现在正文里，才算这步被覆盖
        return note.keyFacts.contains { fact in
            let needle = DeepTaskReplanMerger.normalizedTitle(fact)
            guard needle.count >= 6 else { return false }
            return haystack.contains(String(needle.prefix(24)))
        }
    }

    // MARK: - 对比表 / 图表（确定性）

    private static func comparisonTable(_ record: DeepTaskRecord) -> (headers: [String], rows: [[String]]) {
        var metricKeys: [String] = []
        var seenKeys = Set<String>()
        for step in record.plan.steps {
            guard let note = record.stepResults[step.id], !note.isDegraded else { continue }
            for key in note.metrics.keys.sorted() {
                if seenKeys.insert(key).inserted {
                    metricKeys.append(key)
                }
            }
        }
        guard !metricKeys.isEmpty else { return ([], []) }

        var rows: [[String]] = []
        for step in record.plan.steps {
            guard let note = record.stepResults[step.id], !note.isDegraded, !note.metrics.isEmpty else { continue }
            var row = [note.title.isEmpty ? step.displayTitle : note.title]
            for key in metricKeys {
                row.append(note.metrics[key] ?? "—")
            }
            rows.append(row)
        }
        guard !rows.isEmpty else { return ([], []) }
        return (["对象"] + metricKeys, rows)
    }

    /// 优先用「同名数值指标」做对比；一个数值都没有时，用各步骤的实据条数做覆盖图。
    static func charts(_ record: DeepTaskRecord) -> [DeepTaskChartSeries] {
        var valuesByKey: [String: [(label: String, value: Double)]] = [:]
        for step in record.plan.steps {
            guard let note = record.stepResults[step.id], !note.isDegraded else { continue }
            for (key, raw) in note.metrics {
                guard let number = numericValue(raw) else { continue }
                let label = note.title.isEmpty ? step.displayTitle : note.title
                valuesByKey[key, default: []].append((label: label, value: number))
            }
        }

        var series: [DeepTaskChartSeries] = []
        for key in valuesByKey.keys.sorted() {
            let points = valuesByKey[key] ?? []
            guard points.count >= 2 else { continue }
            let bars = points.map { DeepTaskChartBar(label: $0.label, value: $0.value) }
            series.append(DeepTaskChartSeries(title: key, bars: bars))
        }
        if !series.isEmpty { return series }

        // 覆盖图：每步查到几条实据，至少两步才画
        let research = record.plan.steps.filter { $0.toolHint.isResearch && $0.status == .done }
        guard research.count >= 2 else { return [] }
        var bars: [DeepTaskChartBar] = []
        for step in research {
            let count = record.stepResults[step.id]?.keyFacts.count ?? 0
            bars.append(DeepTaskChartBar(label: step.displayTitle, value: Double(count), note: "条实据"))
        }
        return [DeepTaskChartSeries(title: "各步骤实据条数", unit: "条", bars: bars)]
    }

    /// 从「12.5%」「1,280 万」「约 3.4」这类文本里取数，取不到返回 nil（绝不编 0）
    static func numericValue(_ raw: String) -> Double? {
        let text = raw
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "，", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var digits = ""
        var hasDot = false
        var started = false
        for character in text {
            if character.isNumber {
                digits.append(character)
                started = true
            } else if character == "." || character == "．" {
                if started && !hasDot {
                    digits.append(".")
                    hasDot = true
                }
            } else if character == "-" || character == "−" {
                if !started { digits.append("-") }
            } else if started {
                break
            }
        }
        guard let value = Double(digits), value.isFinite else { return nil }
        return value
    }

    // MARK: - 资料库入库正文

    /// 「收进资料库」用的纯文本：标题、摘要、对比、图表数据、要点、缺口、行动、来源，一字不删。
    static func markdown(_ payload: DeepTaskReportPayload, context: DeepTaskHTMLContext) -> String {
        var lines: [String] = []
        lines.append("# " + (payload.title.isEmpty ? "深度任务报告" : payload.title))
        lines.append("")
        lines.append("目标：" + context.goal)
        lines.append("生成时间：" + Format.zhDateTimeWithYear(context.generatedAt))
        lines.append("进度：" + "\(context.doneCount)/\(context.stepCount) 步完成" +
            (context.degradedCount > 0 ? "，\(context.degradedCount) 步降级" : ""))
        lines.append("")

        let summary = payload.executiveSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty {
            lines.append("## 执行摘要")
            lines.append("")
            lines.append(summary)
            lines.append("")
        }

        if !payload.comparisonHeaders.isEmpty, !payload.comparisonRows.isEmpty {
            lines.append("## 参数对比")
            lines.append("")
            lines.append("| " + payload.comparisonHeaders.joined(separator: " | ") + " |")
            lines.append("|" + Array(repeating: " --- ", count: payload.comparisonHeaders.count).joined(separator: "|") + "|")
            for row in payload.comparisonRows {
                let padded = DeepTaskReportPayload.paddedRow(row, headerCount: payload.comparisonHeaders.count)
                lines.append("| " + padded.joined(separator: " | ") + " |")
            }
            lines.append("")
        }

        for series in payload.drawableSeries {
            lines.append("## " + series.title + (series.unit.isEmpty ? "" : "（\(series.unit)）"))
            lines.append("")
            for bar in series.bars {
                let value = DeepTaskHTMLBuilder.valueLabel(bar.value, unit: series.unit)
                var line = "- " + bar.label + "：" + value
                if !bar.note.isEmpty { line += "（" + bar.note + "）" }
                lines.append(line)
            }
            lines.append("")
        }

        for section in payload.sections {
            lines.append("## " + section.heading)
            lines.append("")
            for bullet in section.bullets {
                lines.append("- " + bullet)
            }
            lines.append("")
        }

        if !context.userGuidance.isEmpty {
            lines.append("## 执行中补充的指令")
            lines.append("")
            for item in context.userGuidance { lines.append("- " + item) }
            lines.append("")
        }

        if !payload.dataGaps.isEmpty {
            lines.append("## 数据缺口")
            lines.append("")
            for gap in payload.dataGaps { lines.append("- " + gap) }
            lines.append("")
        }

        if !payload.actionItems.isEmpty {
            lines.append("## 行动清单")
            lines.append("")
            for (index, item) in payload.actionItems.enumerated() {
                lines.append("\(index + 1). " + item)
            }
            lines.append("")
        }

        let sources = payload.validSources
        if !sources.isEmpty {
            lines.append("## 来源")
            lines.append("")
            for source in sources {
                guard let link = source.link else { continue }
                let title = source.title.isEmpty ? source.domain : source.title
                lines.append("- [" + title + "](" + link.absoluteString + ")" +
                    (source.domain.isEmpty ? "" : " — " + source.domain))
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    private static func sanitized(_ payload: DeepTaskReportPayload) -> DeepTaskReportPayload {
        DeepTaskReportSanitizer.sanitize(payload, fallbackTitle: "深度调研报告")
    }
}