import XCTest
@testable import GameMate

/// Phase 3.5 · 零 CDN 单文件 HTML 报告与内联 SVG 图表
@MainActor
final class DeepTaskHTMLBuilderTests: XCTestCase {

    private func stripAnchors(_ html: String) -> String {
        var result = html
        while let start = result.range(of: "<a "),
              let end = result.range(of: "</a>", range: start.upperBound..<result.endIndex) {
            result.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return result
    }

    private func count(_ haystack: String, of needle: String) -> Int {
        DeepTaskVerifier.count(haystack, of: needle)
    }

    func testOutputHasDocumentSkeleton() {
        let html = DeepTaskHTMLBuilder.build(payload: deepTaskPayload(), context: deepTaskContext())
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"))
        XCTAssertTrue(html.contains("<html lang=\"zh-CN\">"))
        XCTAssertTrue(html.contains("</html>"))
        XCTAssertTrue(html.contains("<head>"))
        XCTAssertTrue(html.contains("</head>"))
        XCTAssertTrue(html.contains("<body>"))
        XCTAssertTrue(html.contains("</body>"))
        XCTAssertTrue(html.contains("<main"))
    }

    func testOutputHasZeroExternalResources() {
        let html = DeepTaskHTMLBuilder.build(payload: deepTaskPayload(), context: deepTaskContext())
        let withoutAnchors = stripAnchors(html)
        XCTAssertFalse(withoutAnchors.contains("http://"), "除来源直链外不允许任何外部地址")
        XCTAssertFalse(withoutAnchors.contains("https://"))
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains("@import"))
        XCTAssertFalse(html.contains("<link"))
        XCTAssertFalse(html.contains("url(http"))
        XCTAssertFalse(html.contains("url(//"))
    }

    func testEscapesDangerousText() {
        let payload = deepTaskPayload(
            title: "<script>alert(\"x\")</script>",
            summary: "A & B < C > D \"双引号\" '单引号'",
            sections: [DeepTaskReportSection(heading: "<b>粗体</b>", bullets: ["<img src=x onerror=alert(1)>"])],
            actions: ["</ol><script>bad()</script>"],
            sources: []
        )
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())

        XCTAssertFalse(html.contains("<script>alert"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert"))
        XCTAssertTrue(html.contains("&amp;"))
        XCTAssertTrue(html.contains("&quot;"))
        XCTAssertTrue(html.contains("&#39;"))
        XCTAssertFalse(html.contains("<img src=x"))
        XCTAssertFalse(html.contains("</ol><script>"))
    }

    func testSVGChartHasOneBarPerValue() {
        let payload = deepTaskPayload(charts: [
            DeepTaskChartSeries(
                title: "星数对比",
                unit: "星",
                bars: [
                    DeepTaskChartBar(label: "A", value: 8200),
                    DeepTaskChartBar(label: "B", value: 12000),
                    DeepTaskChartBar(label: "C", value: 400)
                ]
            )
        ])
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        XCTAssertEqual(count(html, of: "<svg"), 1)
        XCTAssertEqual(count(html, of: "class=\"bar\""), 3)
        XCTAssertTrue(html.contains("星数对比"))
        XCTAssertTrue(html.contains("12000"))
    }

    func testZeroValuesProduceStubBarsAndNeverNaN() {
        let payload = deepTaskPayload(charts: [
            DeepTaskChartSeries(
                title: "全零对比",
                bars: [
                    DeepTaskChartBar(label: "A", value: 0),
                    DeepTaskChartBar(label: "B", value: 0)
                ]
            )
        ])
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        XCTAssertFalse(html.contains("NaN"))
        XCTAssertFalse(html.contains("Infinity"))
        XCTAssertFalse(html.contains("nan"))
        XCTAssertEqual(count(html, of: "class=\"bar\""), 2)
        XCTAssertTrue(html.contains("width=\"2\""), "0 值也要留一根细柱，图表不能看起来是空的")
    }

    func testExtremeValuesStayFiniteAndInsideTrack() {
        let payload = deepTaskPayload(charts: [
            DeepTaskChartSeries(
                title: "极端值",
                bars: [
                    DeepTaskChartBar(label: "巨大", value: 1e12),
                    DeepTaskChartBar(label: "负数", value: -5e11),
                    DeepTaskChartBar(label: "极小", value: 0.0001),
                    DeepTaskChartBar(label: "非法", value: Double.nan)
                ]
            )
        ])
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        XCTAssertFalse(html.contains("NaN"))
        XCTAssertFalse(html.contains("Infinity"))
        XCTAssertFalse(html.contains("(null)"))
        XCTAssertEqual(count(html, of: "class=\"bar\""), 4)
        // 归一化后的柱子宽度不会超过画布可用宽度 412
        XCTAssertTrue(html.contains("width=\"412\""))
    }

    func testEmptyChartSeriesProducesNoSVG() {
        let payload = deepTaskPayload(charts: [])
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        XCTAssertFalse(html.contains("<svg"))
    }

    func testChartLabelsAreEscaped() {
        let payload = deepTaskPayload(charts: [
            DeepTaskChartSeries(
                title: "<图表>",
                bars: [DeepTaskChartBar(label: "<A&>", value: 1)]
            )
        ])
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        XCTAssertFalse(html.contains("<图表>"))
        XCTAssertFalse(html.contains("<A&>"))
        XCTAssertTrue(html.contains("&lt;图表&gt;"))
    }

    func testComparisonTablePadsShortRows() {
        let payload = deepTaskPayload(
            headers: ["对象", "价格", "评分"],
            rows: [["A", "20 美元"]]
        )
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("<th scope=\"col\">价格</th>"))
        XCTAssertTrue(html.contains("<td>—</td>"))
    }

    func testSectionsGapsAndActionsAreRendered() {
        let payload = deepTaskPayload(
            sections: [DeepTaskReportSection(heading: "官方资料", bullets: ["官方定价 20 美元"])],
            actions: ["先跑官方样例"],
            gaps: ["缺少企业版价格"]
        )
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        XCTAssertTrue(html.contains("官方资料"))
        XCTAssertTrue(html.contains("官方定价 20 美元"))
        XCTAssertTrue(html.contains("行动清单"))
        XCTAssertTrue(html.contains("先跑官方样例"))
        XCTAssertTrue(html.contains("数据缺口"))
        XCTAssertTrue(html.contains("缺少企业版价格"))
    }

    func testSourcesAreClickableAndEscaped() {
        let payload = deepTaskPayload(sources: [
            ChatSourceLink(title: "官方定价", url: "https://example.com/p?a=1&b=2", snippet: "见页面")
        ])
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        XCTAssertTrue(html.contains("href=\"https://example.com/p?a=1&amp;b=2\""))
        XCTAssertTrue(html.contains("target=\"_blank\""))
        XCTAssertTrue(html.contains("rel=\"noopener noreferrer\""))
        XCTAssertTrue(html.contains("官方定价"))
    }

    func testDarkModeCSSIsInlineAndComplete() {
        let html = DeepTaskHTMLBuilder.build(payload: deepTaskPayload(), context: deepTaskContext())
        XCTAssertTrue(html.contains("@media (prefers-color-scheme: dark)"))
        XCTAssertTrue(html.contains("color-scheme: light dark"))
        XCTAssertTrue(html.contains("#F2F4F1"), "浅色苔原绿画布")
        XCTAssertTrue(html.contains("#121614"), "深色苔原绿画布")
        XCTAssertTrue(html.contains("#3C7D5E"), "浅色苔绿强调")
        XCTAssertTrue(html.contains("#5FB48C"), "深色苔绿强调")
        XCTAssertTrue(html.contains("var(--accent)"))
    }

    func testChineseDateWithYearAnd24HourClock() {
        let html = DeepTaskHTMLBuilder.build(payload: deepTaskPayload(), context: deepTaskContext())
        let pattern = #"\d{4}年\d{1,2}月\d{1,2}日 \d{2}:\d{2}"#
        let regex = try? NSRegularExpression(pattern: pattern)
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        XCTAssertNotNil(regex?.firstMatch(in: html, range: range), "报告页脚必须是中文日期 + 24 小时制")
        XCTAssertFalse(html.contains("AM") || html.contains("PM"))
    }

    func testTitleAndSummaryArePresent() {
        let payload = deepTaskPayload(title: "对比报告", summary: "结论：A 部署最省心。")
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        XCTAssertTrue(html.contains("对比报告"))
        XCTAssertTrue(html.contains("结论：A 部署最省心。"))
    }

    func testUserGuidanceIsListedWhenPresent() {
        var context = deepTaskContext()
        context.userGuidance = ["把竞品 C 换成 D"]
        let html = DeepTaskHTMLBuilder.build(payload: deepTaskPayload(), context: context)
        XCTAssertTrue(html.contains("执行中补充的指令"))
        XCTAssertTrue(html.contains("把竞品 C 换成 D"))
    }

    func testBuilderFromRecordUsesStoredReport() {
        var record = deepTaskHealthyRecord()
        record.report = deepTaskPayload(title: "来自记录的报告")
        let html = DeepTaskHTMLBuilder.build(record: record)
        XCTAssertTrue(html.contains("来自记录的报告"))
        XCTAssertTrue(html.contains("</html>"))
    }

    func testBrandIsWhaleOnly() {
        let html = DeepTaskHTMLBuilder.build(payload: deepTaskPayload(), context: deepTaskContext())
        XCTAssertTrue(html.contains("鲸"))
        // 全系统只允许「鲸」，拼出被禁用的旧称呼来断言它不出现
        XCTAssertFalse(html.contains("鲸" + "鱼"))
    }

    func testNumberFormattingHelpers() {
        XCTAssertEqual(DeepTaskHTMLBuilder.numberText(12), "12")
        XCTAssertEqual(DeepTaskHTMLBuilder.numberText(12.5), "12.50")
        XCTAssertEqual(DeepTaskHTMLBuilder.numberText(Double.nan), "0")
        XCTAssertEqual(DeepTaskHTMLBuilder.numberText(Double.infinity), "0")
        XCTAssertEqual(DeepTaskHTMLBuilder.valueLabel(8200, unit: "星"), "8200星")
        XCTAssertEqual(DeepTaskHTMLBuilder.valueLabel(12.3, unit: ""), "12.30")
        XCTAssertEqual(DeepTaskHTMLBuilder.valueLabel(Double.nan, unit: ""), "—")
    }

    func testShortLabelTruncatesLongText() {
        XCTAssertEqual(DeepTaskHTMLBuilder.shortLabel("短视频"), "短视频")
        let long = DeepTaskHTMLBuilder.shortLabel("这是一个特别特别长的对比标签")
        XCTAssertTrue(long.hasSuffix("…"))
        XCTAssertLessThanOrEqual(long.count, 10)
    }

    func testEscapedFunctionCoversAllFiveCharacters() {
        XCTAssertEqual(DeepTaskHTMLBuilder.escaped("&"), "&amp;")
        XCTAssertEqual(DeepTaskHTMLBuilder.escaped("<"), "&lt;")
        XCTAssertEqual(DeepTaskHTMLBuilder.escaped(">"), "&gt;")
        XCTAssertEqual(DeepTaskHTMLBuilder.escaped("\""), "&quot;")
        XCTAssertEqual(DeepTaskHTMLBuilder.escaped("'"), "&#39;")
        XCTAssertEqual(DeepTaskHTMLBuilder.escaped(""), "")
    }
}