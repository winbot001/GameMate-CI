import Foundation

/// 阶段 4 的双重自验货之一：代码级硬校验。
///
/// 只认可以用字符串和确定性规则证明的事：
/// - HTML 根节点与关键标签闭合；
/// - 报告里没有 `NaN` / `Infinity` / `undefined`，没有空图表；
/// - 每个非降级调研步骤都被正文覆盖；
/// - 来源直链非空且是 http(s)，行动清单不为空；
/// - 整份 HTML 不引用任何外部脚本 / 样式 / 字体。
///
/// 它不评价文笔，也不替模型编内容；发现问题就交给 composer 定向修补一轮。
enum DeepTaskVerifier {
    struct Outcome: Hashable {
        let report: DeepTaskVerificationReport
        /// 拿去修补时用的原始告警（和 report.issues 一致）
        var issues: [String] { report.issues }
    }

    static func verify(
        record: DeepTaskRecord,
        payload: DeepTaskReportPayload,
        html: String,
        now: Date = Date()
    ) -> DeepTaskVerificationReport {
        evaluate(record: record, payload: payload, html: html, now: now).report
    }

    static func evaluate(
        record: DeepTaskRecord,
        payload: DeepTaskReportPayload,
        html: String,
        now: Date = Date()
    ) -> Outcome {
        var issues: [String] = []

        // 1. HTML 结构闭合
        issues.append(contentsOf: structureIssues(html))

        // 2. 数值健康：只检查图表 SVG 内部，正文里出现「NaN / null」这类词不算问题
        let svgBlocks = blocks(in: html, open: "<svg", close: "</svg>")
        for (index, block) in svgBlocks.enumerated() {
            if block.contains("NaN") || block.contains("Infinity") {
                issues.append("第 \(index + 1) 张图表里出现了非数字取值")
            }
            for attribute in ["width", "height", "x", "y"] {
                for rawValue in attributeValues(in: block, attribute: attribute) {
                    if Double(rawValue) == nil {
                        issues.append("第 \(index + 1) 张图表的 \(attribute)=\"\(rawValue)\" 不是合法数字")
                    }
                }
            }
        }

        // 3. 图表：声明了就要画得出来，画出来就不能是空图
        let drawable = payload.drawableSeries
        let svgCount = count(html, of: "<svg")
        let barCount = count(html, of: "class=\"bar\"")
        if svgCount < drawable.count {
            issues.append("图表数量不对：声明 \(drawable.count) 组，只画出 \(svgCount) 组")
        }
        if svgCount > 0 && barCount < svgCount {
            issues.append("有 \(svgCount - barCount) 张图表是空的（没有任何柱子）")
        }
        for series in drawable {
            let title = DeepTaskHTMLBuilder.escaped(series.title)
            if !html.contains(title) {
                issues.append("图表「\(series.title)」没有出现在报告里")
            }
            if series.bars.contains(where: { !$0.value.isFinite }) {
                issues.append("图表「\(series.title)」里有非数字取值")
            }
        }

        // 4. 调研步骤覆盖
        let researchSteps = record.plan.steps.filter { $0.toolHint.isResearch && $0.status == .done }
        let haystack = normalizedBody(payload)
        var coveredCount = 0
        for step in researchSteps {
            guard let note = record.stepResults[step.id], !note.isDegraded else {
                coveredCount += 1
                continue
            }
            if body(haystack, covers: step, note: note) {
                coveredCount += 1
            } else {
                issues.append("调研步骤「\(step.displayTitle)」的实据没有出现在报告正文里")
            }
        }

        // 5. 来源直链
        for source in payload.sources {
            let rawURL = source.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawURL.isEmpty else {
                issues.append("来源「\(source.title)」缺少链接")
                continue
            }
            guard let link = source.link else {
                issues.append("来源链接格式不合法：\(rawURL)")
                continue
            }
            let href = DeepTaskHTMLBuilder.escaped(link.absoluteString)
            if !html.contains("href=\"\(href)\"") {
                issues.append("来源「\(source.title.isEmpty ? source.domain : source.title)」在报告里不是可点击直链")
            }
        }

        // 6. 行动清单 / 标题 / 摘要
        if payload.actionItems.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).isEmpty {
            issues.append("行动清单为空")
        }
        if payload.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append("报告标题为空")
        }
        if payload.executiveSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append("执行摘要为空")
        }

        // 7. 零外部依赖
        for token in ["<script", "@import", "<link", "url(http", "url(//"] {
            if html.contains(token) {
                issues.append("报告引用了外部资源：\(token)")
            }
        }

        let report = DeepTaskVerificationReport(
            passed: issues.isEmpty,
            issues: issues,
            fixedIssues: [],
            repaired: false,
            coveredStepCount: min(coveredCount, researchSteps.count),
            totalResearchSteps: researchSteps.count,
            sourceCount: payload.validSources.count,
            chartCount: svgCount,
            htmlByteCount: html.utf8.count,
            checkedAt: now
        )
        return Outcome(report: report)
    }

    /// 定向修补之后合并两次结果：通过就通过，没通过的旧告警继续展示
    static func mergeRepair(
        first: DeepTaskVerificationReport,
        second: DeepTaskVerificationReport
    ) -> DeepTaskVerificationReport {
        let fixed = second.passed
            ? first.issues.filter { issue in !second.issues.contains(issue) }
            : []

        return DeepTaskVerificationReport(
            passed: second.passed,
            issues: second.issues,
            fixedIssues: fixed,
            repaired: true,
            coveredStepCount: second.coveredStepCount,
            totalResearchSteps: second.totalResearchSteps,
            sourceCount: second.sourceCount,
            chartCount: second.chartCount,
            htmlByteCount: second.htmlByteCount,
            checkedAt: second.checkedAt
        )
    }

    // MARK: - 结构检查

    static func structureIssues(_ html: String) -> [String] {
        var issues: [String] = []

        let requiredPairs: [(open: String, close: String, label: String)] = [
            ("<html", "</html>", "html"),
            ("<head>", "</head>", "head"),
            ("<body>", "</body>", "body"),
            ("<main", "</main>", "main")
        ]
        for pair in requiredPairs {
            if !html.contains(pair.open) {
                issues.append("报告缺少 \(pair.label) 起始标签")
            }
            if !html.contains(pair.close) {
                issues.append("报告缺少 \(pair.label) 结束标签")
            }
        }
        if !html.contains("<!DOCTYPE html>") {
            issues.append("报告缺少 <!DOCTYPE html> 文档声明")
        }

        let balanceTags = ["section", "article", "svg", "table", "thead", "tbody", "ul", "ol", "li", "div", "p"]
        for tag in balanceTags {
            let open = count(html, of: "<\(tag)")
            let close = count(html, of: "</\(tag)>")
            if open != close {
                issues.append("标签 <\(tag)> 未闭合：开始 \(open) 个，结束 \(close) 个")
            }
        }

        let anchorOpen = count(html, of: "<a ")
        let anchorClose = count(html, of: "</a>")
        if anchorOpen != anchorClose {
            issues.append("来源链接 <a> 未闭合：开始 \(anchorOpen) 个，结束 \(anchorClose) 个")
        }

        return issues
    }

    // MARK: - 覆盖检查

    static func normalizedBody(_ payload: DeepTaskReportPayload) -> String {
        var pieces: [String] = [payload.title, payload.executiveSummary]
        for section in payload.sections {
            pieces.append(section.heading)
            pieces.append(contentsOf: section.bullets)
        }
        pieces.append(contentsOf: payload.dataGaps)
        pieces.append(contentsOf: payload.actionItems)
        return DeepTaskReplanMerger.normalizedTitle(pieces.joined(separator: " "))
    }

    private static func body(_ haystack: String, covers step: DeepTaskStep, note: DeepTaskStepNote) -> Bool {
        guard !haystack.isEmpty else { return false }
        let title = DeepTaskReplanMerger.normalizedTitle(step.displayTitle)
        if !title.isEmpty, haystack.contains(title) { return true }
        for fact in note.keyFacts {
            let needle = DeepTaskReplanMerger.normalizedTitle(fact)
            guard needle.count >= 6 else { continue }
            if haystack.contains(String(needle.prefix(24))) { return true }
        }
        return false
    }

    // MARK: - 小工具

    static func count(_ haystack: String, of needle: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var total = 0
        var searchStart = haystack.startIndex
        while let range = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            total += 1
            searchStart = range.upperBound
        }
        return total
    }

    /// 取出每一段 `<open ...> ... </close>` 的内容（不含标记本身）
    static func blocks(in haystack: String, open: String, close: String) -> [String] {
        var result: [String] = []
        var searchStart = haystack.startIndex
        while let openRange = haystack.range(of: open, range: searchStart..<haystack.endIndex) {
            guard let closeRange = haystack.range(of: close, range: openRange.upperBound..<haystack.endIndex) else {
                break
            }
            result.append(String(haystack[openRange.upperBound..<closeRange.lowerBound]))
            searchStart = closeRange.upperBound
        }
        return result
    }

    /// 取出一段 HTML 里某个属性的所有值（` width="12.5"` → `12.5`）。
    /// 必须带前导空格：否则 `x="` 会误命中 `viewBox="` 的尾巴。
    static func attributeValues(in haystack: String, attribute: String) -> [String] {
        let needle = " " + attribute + "=\""
        var result: [String] = []
        var searchStart = haystack.startIndex
        while let startRange = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            guard let endRange = haystack.range(of: "\"", range: startRange.upperBound..<haystack.endIndex) else {
                break
            }
            result.append(String(haystack[startRange.upperBound..<endRange.lowerBound]))
            searchStart = endRange.upperBound
        }
        return result
    }
}