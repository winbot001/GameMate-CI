import Foundation

/// 生成离线单文件 HTML 报告时需要的上下文（比整份 record 轻，方便单独测）。
struct DeepTaskHTMLContext: Hashable {
    var goal: String
    var stepCount: Int
    var doneCount: Int
    var degradedCount: Int
    var sourceCount: Int
    var userGuidance: [String]
    var generatedAt: Date

    init(
        goal: String,
        stepCount: Int = 0,
        doneCount: Int = 0,
        degradedCount: Int = 0,
        sourceCount: Int = 0,
        userGuidance: [String] = [],
        generatedAt: Date = Date()
    ) {
        self.goal = goal
        self.stepCount = max(0, stepCount)
        self.doneCount = max(0, doneCount)
        self.degradedCount = max(0, degradedCount)
        self.sourceCount = max(0, sourceCount)
        self.userGuidance = userGuidance
        self.generatedAt = generatedAt
    }
}

/// 确定性单文件 HTML 拼装器。
///
/// 硬约束（单测逐条断言）：
/// - 零 CDN、零第三方 JS、零 `<link>` / `@import`，整份报告一个文件带走；
/// - 所有动态文本先 HTML 转义，绝不把模型输出当标签；
/// - 内联 SVG 横向柱状图，数值按绝对值归一化，0 / 极端值都不会产出 `NaN`；
/// - 内联苔原绿 CSS，`prefers-color-scheme: dark` 跟随系统。
enum DeepTaskHTMLBuilder {
    /// 画布宽度：iPhone 上按容器缩放，桌面打开也够清晰
    static let chartWidth: Double = 640
    static let chartLabelWidth: Double = 132
    static let chartValueWidth: Double = 96
    static let chartRowHeight: Double = 30
    static let chartTopPadding: Double = 10

    static func build(record: DeepTaskRecord) -> String {
        let payload = record.report ?? DeepTaskReportPayload(
            title: record.goal.isEmpty ? "深度任务报告" : record.goal,
            generatedAt: record.updatedAt
        )
        let context = DeepTaskHTMLContext(
            goal: record.goal,
            stepCount: record.totalSteps,
            doneCount: record.doneCount,
            degradedCount: record.degradedCount,
            sourceCount: record.collectSources().count,
            userGuidance: record.userGuidance,
            generatedAt: record.updatedAt
        )
        return build(payload: payload, context: context)
    }

    static func build(payload: DeepTaskReportPayload, context: DeepTaskHTMLContext) -> String {
        let title = escaped(payload.title.isEmpty ? fallbackTitle(context.goal) : payload.title)
        let metaLine = metaText(context)
        let summary = payload.executiveSummary.trimmingCharacters(in: .whitespacesAndNewlines)

        var body: [String] = []
        body.append(hero(title: title, metaLine: metaLine, summary: summary, context: context))

        let charts = chartSection(payload)
        if !charts.isEmpty { body.append(charts) }

        let table = comparisonTable(payload)
        if !table.isEmpty { body.append(table) }

        let sections = sectionsHTML(payload)
        if !sections.isEmpty { body.append(sections) }

        let guidance = guidanceHTML(context)
        if !guidance.isEmpty { body.append(guidance) }

        let gaps = dataGapsHTML(payload)
        if !gaps.isEmpty { body.append(gaps) }

        let actions = actionItemsHTML(payload)
        if !actions.isEmpty { body.append(actions) }

        let sources = sourcesHTML(payload)
        if !sources.isEmpty { body.append(sources) }

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta name="color-scheme" content="light dark">
        <title>\(title)</title>
        <style>
        \(styleSheet)
        </style>
        </head>
        <body>
        <main class="report">
        \(body.joined(separator: "\n"))
        <footer class="footer">\(escaped(Format.zhDateTimeWithYear(context.generatedAt))) · 由「鲸」整理 · 纯本地生成，不依赖任何外部资源</footer>
        </main>
        </body>
        </html>
        """
    }

    // MARK: - 各区块

    private static func fallbackTitle(_ goal: String) -> String {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "深度任务报告" : trimmed
    }

    private static func metaText(_ context: DeepTaskHTMLContext) -> String {
        var pieces: [String] = [Format.zhDateTimeWithYear(context.generatedAt)]
        if context.stepCount > 0 {
            var stepText = "\(context.doneCount)/\(context.stepCount) 步完成"
            if context.degradedCount > 0 { stepText += "，\(context.degradedCount) 步降级" }
            pieces.append(stepText)
        }
        if context.sourceCount > 0 { pieces.append("\(context.sourceCount) 个来源") }
        return pieces.joined(separator: " · ")
    }

    private static func hero(
        title: String,
        metaLine: String,
        summary: String,
        context: DeepTaskHTMLContext
    ) -> String {
        var parts: [String] = []
        parts.append("<header class=\"hero\">")
        parts.append("<p class=\"eyebrow\">鲸 · 深度任务报告</p>")
        parts.append("<h1>\(title)</h1>")
        parts.append("<p class=\"meta\">\(escaped(metaLine))</p>")
        if !summary.isEmpty {
            parts.append("<p class=\"summary\">\(escaped(summary))</p>")
        }
        if !context.goal.isEmpty {
            parts.append("<p class=\"goal\">目标：\(escaped(context.goal))</p>")
        }
        parts.append("</header>")
        return parts.joined(separator: "\n")
    }

    private static func chartSection(_ payload: DeepTaskReportPayload) -> String {
        let series = payload.drawableSeries
        guard !series.isEmpty else { return "" }

        var parts: [String] = ["<section class=\"charts\">"]
        for item in series {
            let unitHTML = item.unit.isEmpty
                ? ""
                : "<span class=\"unit\">" + escaped(item.unit) + "</span>"
            parts.append("<h2>" + escaped(item.title) + unitHTML + "</h2>")
            parts.append(svgChart(item))
        }
        parts.append("</section>")
        return parts.joined(separator: "\n")
    }

    /// 横向柱状图：标签在左、柱在中间、数值右对齐
    static func svgChart(_ series: DeepTaskChartSeries) -> String {
        let bars = series.bars
        guard !bars.isEmpty else { return "" }

        let trackWidth = chartWidth - chartLabelWidth - chartValueWidth
        let height = chartTopPadding * 2 + Double(bars.count) * chartRowHeight
        let reference = series.scaleReference
        let unit = series.unit

        var lines: [String] = []
        lines.append(
            "<svg class=\"chart\" viewBox=\"0 0 \(numberText(chartWidth)) \(numberText(height))\" "
                + "role=\"img\" aria-label=\"\(escaped(series.title))\">"
        )
        lines.append("<title>\(escaped(series.title))</title>")

        for (index, bar) in bars.enumerated() {
            let rowY = chartTopPadding + Double(index) * chartRowHeight
            let barY = rowY + 8
            let barHeight = 14.0
            let ratio = reference > 0 ? abs(bar.value) / reference : 0
            let rawWidth = trackWidth * ratio
            // 0 值给一根 2pt 的细柱：图表不会「看起来是空的」，也不会出现 0 宽导致 NaN
            let barWidth = bar.value == 0 ? 2.0 : min(trackWidth, max(3.0, rawWidth))
            let color = bar.value < 0 ? "var(--negative)" : "var(--accent)"
            let label = escaped(shortLabel(bar.label))
            let valueText = escaped(valueLabel(bar.value, unit: unit))
            let fullLabel = escaped(bar.label)
            let note = escaped(bar.note)
            let noteSuffix = note.isEmpty ? "" : " · " + note

            lines.append("<g class=\"bar-row\">")
            lines.append(
                "<text class=\"bar-label\" x=\"0\" y=\"\(numberText(barY + barHeight - 3))\" "
                    + "font-size=\"12\" fill=\"currentColor\">\(label)<title>\(fullLabel)</title></text>"
            )
            lines.append(
                "<rect class=\"bar-track\" x=\"\(numberText(chartLabelWidth))\" y=\"\(numberText(barY))\" "
                    + "width=\"\(numberText(trackWidth))\" height=\"\(numberText(barHeight))\" rx=\"4\" "
                    + "fill=\"currentColor\" opacity=\"0.07\"></rect>"
            )
            lines.append(
                "<rect class=\"bar\" x=\"\(numberText(chartLabelWidth))\" y=\"\(numberText(barY))\" "
                    + "width=\"\(numberText(barWidth))\" height=\"\(numberText(barHeight))\" rx=\"4\" "
                    + "style=\"fill: \(color)\"><title>\(fullLabel) \(valueText)\(noteSuffix)</title></rect>"
            )
            lines.append(
                "<text class=\"bar-value\" x=\"\(numberText(chartWidth))\" y=\"\(numberText(barY + barHeight - 3))\" "
                    + "text-anchor=\"end\" font-size=\"12\" fill=\"currentColor\" opacity=\"0.72\">\(valueText)</text>"
            )
            lines.append("</g>")
        }

        lines.append("</svg>")
        return lines.joined(separator: "\n")
    }

    private static func comparisonTable(_ payload: DeepTaskReportPayload) -> String {
        guard !payload.comparisonHeaders.isEmpty, !payload.comparisonRows.isEmpty else { return "" }

        let headerCells = payload.comparisonHeaders
            .map { "<th scope=\"col\">\(escaped($0))</th>" }
            .joined()

        var rows: [String] = []
        for row in payload.comparisonRows {
            let cells = DeepTaskReportPayload
                .paddedRow(row, headerCount: payload.comparisonHeaders.count)
                .map { "<td>\(escaped($0))</td>" }
                .joined()
            rows.append("<tr>\(cells)</tr>")
        }

        return """
        <section class="table-section">
        <h2>参数对比</h2>
        <div class="table-scroll">
        <table>
        <thead><tr>\(headerCells)</tr></thead>
        <tbody>\(rows.joined())</tbody>
        </table>
        </div>
        </section>
        """
    }

    private static func sectionsHTML(_ payload: DeepTaskReportPayload) -> String {
        guard !payload.sections.isEmpty else { return "" }
        var parts: [String] = ["<section class=\"sections\">"]
        for section in payload.sections {
            parts.append("<article class=\"block\">")
            parts.append("<h2>\(escaped(section.heading))</h2>")
            if !section.bullets.isEmpty {
                parts.append("<ul>")
                for bullet in section.bullets {
                    parts.append("<li>\(escaped(bullet))</li>")
                }
                parts.append("</ul>")
            }
            parts.append("</article>")
        }
        parts.append("</section>")
        return parts.joined(separator: "\n")
    }

    private static func guidanceHTML(_ context: DeepTaskHTMLContext) -> String {
        let items = context.userGuidance
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !items.isEmpty else { return "" }
        var parts: [String] = ["<section class=\"block guidance\">", "<h2>你在执行中补充的指令</h2>", "<ul>"]
        for item in items {
            parts.append("<li>\(escaped(item))</li>")
        }
        parts.append("</ul>")
        parts.append("</section>")
        return parts.joined(separator: "\n")
    }

    private static func dataGapsHTML(_ payload: DeepTaskReportPayload) -> String {
        let gaps = payload.dataGaps
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !gaps.isEmpty else { return "" }
        var parts: [String] = ["<section class=\"block gaps\">", "<h2>数据缺口（如实标注）</h2>", "<ul>"]
        for gap in gaps {
            parts.append("<li>\(escaped(gap))</li>")
        }
        parts.append("</ul>")
        parts.append("</section>")
        return parts.joined(separator: "\n")
    }

    private static func actionItemsHTML(_ payload: DeepTaskReportPayload) -> String {
        let items = payload.actionItems
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !items.isEmpty else { return "" }
        var parts: [String] = ["<section class=\"block actions\">", "<h2>行动清单</h2>", "<ol>"]
        for item in items {
            parts.append("<li>\(escaped(item))</li>")
        }
        parts.append("</ol>")
        parts.append("</section>")
        return parts.joined(separator: "\n")
    }

    private static func sourcesHTML(_ payload: DeepTaskReportPayload) -> String {
        let sources = payload.validSources
        guard !sources.isEmpty else { return "" }
        var parts: [String] = ["<section class=\"block sources\">", "<h2>来源</h2>", "<ul>"]
        for source in sources {
            guard let link = source.link else { continue }
            let title = escaped(source.title.isEmpty ? source.domain : source.title)
            let domain = escaped(source.domain)
            let href = escaped(link.absoluteString)
            var line = "<li><a href=\"\(href)\" target=\"_blank\" rel=\"noopener noreferrer\">\(title)</a>"
            if !domain.isEmpty { line += "<span class=\"domain\">\(domain)</span>" }
            let snippet = escaped(source.snippet)
            if !snippet.isEmpty { line += "<p class=\"snippet\">\(snippet)</p>" }
            line += "</li>"
            parts.append(line)
        }
        parts.append("</ul>")
        parts.append("</section>")
        return parts.joined(separator: "\n")
    }

    // MARK: - 文本与数字

    /// 严格 HTML 转义：`&` 必须最先替换，否则会把后面的转义再转一遍
    static func escaped(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw.replacingOccurrences(of: "&", with: "&amp;")
        text = text.replacingOccurrences(of: "<", with: "&lt;")
        text = text.replacingOccurrences(of: ">", with: "&gt;")
        text = text.replacingOccurrences(of: "\"", with: "&quot;")
        text = text.replacingOccurrences(of: "'", with: "&#39;")
        // 控制字符会让 HTML 解析器抛错，直接清掉
        let scalars = text.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 || scalar.value == 0x0A || scalar.value == 0x09
        }
        return scalars.map { String($0) }.joined()
    }

    /// 坐标 / 宽度：只留 2 位小数，绝不允许 NaN / inf 流进 SVG
    static func numberText(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.2f", rounded)
    }

    static func valueLabel(_ value: Double, unit: String) -> String {
        let text: String
        if !value.isFinite {
            text = "—"
        } else if value == value.rounded(), abs(value) < 1e15 {
            text = String(Int(value))
        } else if abs(value) >= 100 {
            text = String(format: "%.1f", value)
        } else {
            text = String(format: "%.2f", value)
        }
        return unit.isEmpty ? text : text + unit
    }

    static func shortLabel(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 9 else { return text }
        return String(text.prefix(9)) + "…"
    }

    // MARK: - 内联样式（苔原绿 · 明暗跟随系统）

    static let styleSheet = """
    :root {
      color-scheme: light dark;
      --bg: #F2F4F1;
      --surface: #FFFFFF;
      --surface2: #EFF3EF;
      --text: #1A1F1B;
      --text2: #66706A;
      --text3: #5E6862;
      --accent: #3C7D5E;
      --accentText: #2E6B4E;
      --accentSoft: rgba(60, 125, 94, 0.12);
      --hair: rgba(26, 31, 27, 0.10);
      --warn: #8A5200;
      --negative: #C1121F;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #121614;
        --surface: #1D2420;
        --surface2: #273029;
        --text: #ECF1ED;
        --text2: #9AA8A0;
        --text3: #8C9A92;
        --accent: #5FB48C;
        --accentText: #8FD3B2;
        --accentSoft: rgba(95, 180, 140, 0.16);
        --hair: rgba(236, 241, 237, 0.12);
        --warn: #F0B45A;
        --negative: #FF6961;
      }
    }
    * { box-sizing: border-box; }
    html { -webkit-text-size-adjust: 100%; }
    body {
      margin: 0;
      padding: 24px 18px 40px;
      background: var(--bg);
      color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Hiragino Sans GB", "Helvetica Neue", sans-serif;
      font-size: 15px;
      line-height: 1.7;
    }
    .report { max-width: 720px; margin: 0 auto; }
    .hero {
      background: var(--surface);
      border: 0.5px solid var(--hair);
      border-radius: 20px;
      padding: 20px 18px;
      margin-bottom: 18px;
    }
    .eyebrow {
      margin: 0 0 6px;
      font-size: 11px;
      letter-spacing: 0.08em;
      font-weight: 600;
      color: var(--accentText);
    }
    h1 { margin: 0 0 8px; font-size: 24px; line-height: 1.35; font-weight: 700; }
    .meta { margin: 0; font-size: 12px; color: var(--text3); }
    .summary { margin: 12px 0 0; font-size: 15px; }
    .goal { margin: 10px 0 0; font-size: 12px; color: var(--text2); }
    h2 {
      margin: 0 0 10px;
      font-size: 17px;
      font-weight: 600;
      color: var(--text);
      display: flex;
      align-items: baseline;
      gap: 6px;
    }
    .unit { font-size: 12px; font-weight: 400; color: var(--text3); }
    .charts { margin-bottom: 18px; }
    .chart {
      width: 100%;
      height: auto;
      display: block;
      margin: 0 0 14px;
      background: var(--surface);
      border: 0.5px solid var(--hair);
      border-radius: 16px;
      padding: 10px 12px;
    }
    .bar-label { fill: var(--text); }
    .bar-value { fill: var(--text2); }
    .bar-track { color: var(--text); }
    .table-section, .block {
      background: var(--surface);
      border: 0.5px solid var(--hair);
      border-radius: 16px;
      padding: 16px 14px;
      margin-bottom: 16px;
    }
    .table-scroll { overflow-x: auto; -webkit-overflow-scrolling: touch; }
    table { width: 100%; border-collapse: collapse; font-size: 13px; min-width: 480px; }
    th, td {
      text-align: left;
      padding: 9px 10px;
      border-bottom: 0.5px solid var(--hair);
      vertical-align: top;
      white-space: normal;
      word-break: break-word;
    }
    th { color: var(--accentText); font-weight: 600; background: var(--accentSoft); }
    tbody tr:last-child td { border-bottom: none; }
    ul, ol { margin: 0; padding-left: 20px; }
    li { margin: 5px 0; }
    .gaps { border-color: rgba(196, 132, 50, 0.35); }
    .gaps h2 { color: var(--warn); }
    .actions { border-color: var(--accent); }
    .sources li { margin: 8px 0; }
    .sources a { color: var(--accentText); text-decoration: none; font-weight: 500; }
    .sources .domain { margin-left: 8px; font-size: 11px; color: var(--text3); }
    .snippet { margin: 3px 0 0; font-size: 12px; color: var(--text2); }
    .footer {
      margin-top: 8px;
      font-size: 11px;
      color: var(--text3);
      text-align: center;
    }
    @media (prefers-color-scheme: dark) {
      .hero, .chart, .table-section, .block {
        box-shadow: 0 1px 2px rgba(0, 0, 0, 0.35);
      }
    }
    """
}