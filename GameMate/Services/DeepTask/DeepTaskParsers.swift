import Foundation

// MARK: - 宽容 JSON 提取
//
// 大模型有时把 JSON 包在 Markdown 代码围栏里、有时前后多一段解释、
// 有时在字符串里带 `}`。这里做逐字符扫描（识别字符串与转义），
// 只取第一个配平的 `{...}`，绝不因为多一句话就整份计划作废。

enum DeepTaskJSONExtractor {
    /// 从模型输出里抠出一段配平的 JSON 对象；抠不出返回 nil
    static func objectString(from raw: String?) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        if text.hasPrefix("\u{feff}") {
            text.removeFirst()
        }

        // 1. 先剥 Markdown 代码围栏：取第一段围栏里的内容
        if let fenced = fenceContent(in: text), let extracted = balancedObject(in: fenced) {
            return extracted
        }
        // 2. 整段里找第一个配平对象
        if let extracted = balancedObject(in: text) {
            return extracted
        }
        return nil
    }

    private static func fenceContent(in text: String) -> String? {
        let marker = "```"
        guard let firstRange = text.range(of: marker) else { return nil }
        let afterFirst = text[firstRange.upperBound...]
        guard let secondRange = afterFirst.range(of: marker) else { return nil }
        return String(afterFirst[..<secondRange.lowerBound])
    }

    /// 从左往右数括号：字符串里的括号与转义字符不参与计数
    private static func balancedObject(in text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }

        var depth = 0
        var inString = false
        var escaped = false
        var index = start

        while index < text.endIndex {
            let character = text[index]

            if escaped {
                escaped = false
                index = text.index(after: index)
                continue
            }
            if inString {
                if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
                index = text.index(after: index)
                continue
            }

            switch character {
            case "\"":
                inString = true
            case "{":
                depth += 1
            case "}":
                depth -= 1
                if depth == 0 {
                    return String(text[start...index])
                }
            default:
                break
            }
            index = text.index(after: index)
        }
        return nil
    }
}

// MARK: - 计划解析

enum DeepTaskPlanParser {
    /// 解析模型给的计划 JSON；解析失败一律给确定性兜底拆解，绝不抛、绝不让任务卡死
    static func parse(
        _ raw: String?,
        goal: String,
        budget: DeepTaskBudget = .standard
    ) -> DeepTaskPlan {
        let limit = max(1, budget.normalized().maxSteps)
        guard let json = DeepTaskJSONExtractor.objectString(from: raw),
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(DeepTaskPlan.self, from: data) else {
            return fallback(goal: goal, maxSteps: limit)
        }
        var plan = decoded
        plan.normalize(goal: goal, maxSteps: limit)
        return plan
    }

    /// 确定性兜底拆解：5 步、依赖关系固定、不依赖任何模型输出。
    ///
    /// 结构上覆盖「拆问题 → 权威资料 → 开源实据 → 本机资料 → 汇总」，
    /// 第 2~4 步可以并发跑，最后一步汇总，天然演示 DAG 波次。
    static func fallback(goal: String, maxSteps: Int = DeepTaskBudget.standard.maxSteps) -> DeepTaskPlan {
        let limit = max(1, maxSteps)
        let cleanedGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let subject = cleanedGoal.isEmpty ? "这次调研" : "「\(cleanedGoal)」"

        var steps: [DeepTaskStep] = []
        steps.append(DeepTaskStep(
            id: "step-1",
            title: "拆解目标与关键问题",
            query: cleanedGoal,
            toolHint: .synthesis,
            expectedOutput: "列出要回答的关键问题、判断标准和对比维度"
        ))
        steps.append(DeepTaskStep(
            id: "step-2",
            title: "官方与权威资料核实",
            query: cleanedGoal + " 官方 数据 报告",
            toolHint: .webSearch,
            expectedOutput: "找到可点击的权威来源与关键事实",
            dependsOn: ["step-1"]
        ))
        steps.append(DeepTaskStep(
            id: "step-3",
            title: "开源与代码侧实据",
            query: cleanedGoal,
            toolHint: .githubRepo,
            expectedOutput: "拿到仓库地址、星数与 README 关键信息",
            dependsOn: ["step-1"]
        ))
        steps.append(DeepTaskStep(
            id: "step-4",
            title: "本机资料库交叉核对",
            query: cleanedGoal,
            toolHint: .knowledgeBase,
            expectedOutput: "引用本机资料库里的相关内容",
            dependsOn: ["step-1"]
        ))
        steps.append(DeepTaskStep(
            id: "step-5",
            title: "汇总结论与数据缺口",
            query: "汇总" + subject + "的调研结果",
            toolHint: .synthesis,
            expectedOutput: "给出结论、对比、行动清单与没查到的部分",
            dependsOn: ["step-2", "step-3", "step-4"]
        ))

        var plan = DeepTaskPlan(
            summary: cleanedGoal.isEmpty
                ? "把目标拆成可执行的小步，先查实据再给结论"
                : "围绕\(subject)分头核实资料、开源项目与本机资料，最后汇总成可交付的报告",
            steps: steps
        )
        plan.normalize(goal: goal, maxSteps: limit)
        return plan
    }
}

// MARK: - 报告解析

enum DeepTaskReportParser {
    /// 解析模型给的报告 JSON；结构不对返回 nil，由 composer 的确定性兜底接手
    static func parse(_ raw: String?) -> DeepTaskReportPayload? {
        guard let json = DeepTaskJSONExtractor.objectString(from: raw),
              let data = json.data(using: .utf8) else {
            return nil
        }
        guard var payload = try? JSONDecoder().decode(DeepTaskReportPayload.self, from: data) else {
            return nil
        }
        // 先判空再清洗：清洗会给空标题填兜底标题，之后再判空永远不为真
        guard !payload.isEmpty else { return nil }
        payload = DeepTaskReportSanitizer.sanitize(payload)
        return payload
    }
}

/// 报告载荷的确定性清洗：空标题给默认值、行宽对齐、非法来源剔除、NaN 归零。
enum DeepTaskReportSanitizer {
    static func sanitize(_ payload: DeepTaskReportPayload, fallbackTitle: String = "深度任务报告") -> DeepTaskReportPayload {
        var result = payload

        let trimmedTitle = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
        result.title = trimmedTitle.isEmpty ? fallbackTitle : trimmedTitle
        result.executiveSummary = result.executiveSummary
            .trimmingCharacters(in: .whitespacesAndNewlines)

        result.comparisonHeaders = result.comparisonHeaders.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let headerCount = result.comparisonHeaders.count
        if headerCount > 0 {
            result.comparisonRows = result.comparisonRows.map {
                DeepTaskReportPayload.paddedRow($0, headerCount: headerCount)
            }
        }

        result.chartSeries = result.chartSeries.compactMap { series in
            var cleaned = series
            cleaned.title = cleaned.title.trimmingCharacters(in: .whitespacesAndNewlines)
            cleaned.unit = cleaned.unit.trimmingCharacters(in: .whitespacesAndNewlines)
            cleaned.bars = series.bars.compactMap { bar in
                var item = bar
                item.label = item.label.trimmingCharacters(in: .whitespacesAndNewlines)
                if item.label.isEmpty { return nil }
                if !item.value.isFinite { item.value = 0 }
                return item
            }
            guard !cleaned.bars.isEmpty else { return nil }
            if cleaned.title.isEmpty { cleaned.title = "对比" }
            return cleaned
        }

        result.sections = result.sections.compactMap { section in
            var cleaned = section
            cleaned.heading = cleaned.heading.trimmingCharacters(in: .whitespacesAndNewlines)
            cleaned.bullets = section.bullets
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !cleaned.heading.isEmpty || !cleaned.bullets.isEmpty else { return nil }
            if cleaned.heading.isEmpty { cleaned.heading = "要点" }
            return cleaned
        }

        result.actionItems = result.actionItems
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        result.dataGaps = result.dataGaps
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // 只留能点开的 http(s) 直链，去重
        var seen = Set<String>()
        result.sources = result.sources.filter { source in
            guard let link = source.link else { return false }
            let key = link.absoluteString
            guard !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }

        return DeepTaskReportLimits.enforce(result)
    }
}

/// 报告的硬上限：模型再啰嗦，交付物也不能无限膨胀。
/// 超限时**裁剪**而不是报错，并在 `dataGaps` 里如实注明「已裁剪」。
enum DeepTaskReportLimits {
    static let maxSections = 30
    static let maxBulletsPerSection = 12
    static let maxBulletCharacters = 200
    static let maxSources = 40
    /// 最终 HTML 上限：4 MB（按 UTF-8 字节计）
    static let maxHTMLBytes = 4 * 1024 * 1024

    static let trimmedGap = "报告内容超过上限，已裁剪（部分要点与来源被省略）。"

    /// 结构化上限：板块数、每节要点数、要点长度、来源数。
    static func enforce(_ payload: DeepTaskReportPayload) -> DeepTaskReportPayload {
        var result = payload
        var trimmed = false

        if result.title.count > 200 {
            result.title = String(result.title.prefix(199)) + "…"
            trimmed = true
        }
        if result.executiveSummary.count > 8000 {
            result.executiveSummary = String(result.executiveSummary.prefix(8000))
            trimmed = true
        }

        if result.sections.count > maxSections {
            result.sections = Array(result.sections.prefix(maxSections))
            trimmed = true
        }

        result.sections = result.sections.map { section in
            var cleaned = section
            if cleaned.bullets.count > maxBulletsPerSection {
                cleaned.bullets = Array(cleaned.bullets.prefix(maxBulletsPerSection))
                trimmed = true
            }
            cleaned.bullets = cleaned.bullets.map { bullet in
                guard bullet.count > maxBulletCharacters else { return bullet }
                trimmed = true
                return String(bullet.prefix(maxBulletCharacters - 1)) + "…"
            }
            return cleaned
        }

        // 去重后再截断：同一链接出现多次不算多个来源。
        var seen = Set<String>()
        var uniqueSources: [ChatSourceLink] = []
        for source in result.sources {
            let key = source.link?.absoluteString ?? source.url
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            uniqueSources.append(source)
        }
        if uniqueSources.count > maxSources {
            uniqueSources = Array(uniqueSources.prefix(maxSources))
            trimmed = true
        }
        if uniqueSources.count != result.sources.count { trimmed = true }
        result.sources = uniqueSources.map { source in
            guard source.title.count > 200 || source.snippet.count > 1200 else { return source }
            trimmed = true
            return ChatSourceLink(
                title: String(source.title.prefix(200)),
                url: source.url,
                domain: source.domain,
                snippet: String(source.snippet.prefix(1200))
            )
        }

        return trimmed ? appendingTrimmedGap(result) : result
    }

    /// 把结构上限与 4 MB 字节上限一起落成最终 HTML。
    /// 返回的 payload 已经备注过「已裁剪」，调用方直接存/验货即可。
    static func fitted(
        _ payload: DeepTaskReportPayload,
        context: DeepTaskHTMLContext
    ) -> (payload: DeepTaskReportPayload, html: String) {
        var fittedPayload = enforce(payload)
        var html = DeepTaskHTMLBuilder.build(payload: fittedPayload, context: context)
        guard html.utf8.count > maxHTMLBytes else {
            return (payload: fittedPayload, html: html)
        }

        // 先对半裁正文，仍超就再裁；最多 6 轮，避免病态输入把主线程拖住。
        var rounds = 0
        while html.utf8.count > maxHTMLBytes, rounds < 6 {
            fittedPayload = halved(fittedPayload)
            html = DeepTaskHTMLBuilder.build(payload: fittedPayload, context: context)
            rounds += 1
        }

        if html.utf8.count > maxHTMLBytes {
            fittedPayload = minimal(fittedPayload)
            html = DeepTaskHTMLBuilder.build(payload: fittedPayload, context: context)
        }

        fittedPayload = appendingTrimmedGap(fittedPayload)
        html = DeepTaskHTMLBuilder.build(payload: fittedPayload, context: context)
        return (payload: fittedPayload, html: html)
    }

    private static func appendingTrimmedGap(_ payload: DeepTaskReportPayload) -> DeepTaskReportPayload {
        var result = payload
        if !result.dataGaps.contains(trimmedGap) {
            result.dataGaps.append(trimmedGap)
        }
        return result
    }

    private static func halved(_ payload: DeepTaskReportPayload) -> DeepTaskReportPayload {
        var result = payload
        if result.sections.count > 1 {
            result.sections = Array(result.sections.prefix(max(1, result.sections.count / 2)))
        } else if let first = result.sections.first, first.bullets.count > 1 {
            result.sections[0].bullets = Array(first.bullets.prefix(max(1, first.bullets.count / 2)))
        }
        if result.sources.count > 4 {
            result.sources = Array(result.sources.prefix(max(4, result.sources.count / 2)))
        }
        // 来源摘要是最常见的「体积炸弹」：按字节兜底时先把它压短。
        if result.sources.contains(where: { $0.snippet.count > 800 }) {
            result.sources = result.sources.map { source in
                ChatSourceLink(
                    title: String(source.title.prefix(200)),
                    url: source.url,
                    domain: source.domain,
                    snippet: String(source.snippet.prefix(800))
                )
            }
        }
        if result.comparisonRows.count > 4 {
            result.comparisonRows = Array(result.comparisonRows.prefix(max(4, result.comparisonRows.count / 2)))
        }
        if result.comparisonRows.contains(where: { $0.contains { $0.count > 400 } }) {
            result.comparisonRows = result.comparisonRows.map { row in
                row.map { String($0.prefix(400)) }
            }
        }
        if result.chartSeries.count > 1 {
            result.chartSeries = Array(result.chartSeries.prefix(max(1, result.chartSeries.count / 2)))
        }
        if result.actionItems.count > 8 {
            result.actionItems = Array(result.actionItems.prefix(8))
        }
        if result.executiveSummary.count > 4000 {
            result.executiveSummary = String(result.executiveSummary.prefix(4000))
        }
        return result
    }

    /// 兜底：只保留标题、摘要、少量行动项与「已裁剪」说明，保证 HTML 一定低于 4 MB。
    private static func minimal(_ payload: DeepTaskReportPayload) -> DeepTaskReportPayload {
        var result = payload
        result.title = String(result.title.prefix(200))
        result.executiveSummary = String(result.executiveSummary.prefix(2000))
        result.comparisonHeaders = []
        result.comparisonRows = []
        result.chartSeries = []
        result.sections = []
        result.actionItems = Array(result.actionItems.prefix(20)).map { String($0.prefix(200)) }
        result.dataGaps = Array(result.dataGaps.prefix(20)).map { String($0.prefix(300)) }
        result.sources = []
        return result
    }
}

// MARK: - 中途插话重规划

/// 把「用户中途补充的指令」折进还没开的步骤里：已完成的成果一个字都不动。
enum DeepTaskReplanMerger {
    /// 合并模型/兜底给出的新计划。
    ///
    /// 规则：
    /// 1. 已经落盘的步骤（done / degraded / skipped / running）原样保留；
    /// 2. 只重排「还没开始」的 pending 步骤，给它们换新 id，依赖只允许指向更早的步骤；
    /// 3. 新计划里没有汇总步骤时补一个，保证插话后仍然有收口；
    /// 4. 总数不超过 `maxSteps`，宁可少加，也不越预算。
    static func merge(
        draft: String?,
        record: DeepTaskRecord,
        guidance: String,
        budget: DeepTaskBudget
    ) -> DeepTaskRecord {
        var result = record
        let limit = max(1, budget.normalized().maxSteps)
        let keptSteps = record.plan.steps.filter { $0.status != .pending }
        let keptTitles = Set(keptSteps.map { normalizedTitle($0.title) })

        let parsedSteps: [DeepTaskStep]
        if let draft, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parsedSteps = DeepTaskPlanParser.parse(draft, goal: record.goal, budget: budget).steps
        } else {
            // 没有模型输出（或模型调用失败）时不要拿通用兜底计划覆盖用户已有步骤，
            // 只针对这次新指令补一步，语义上更贴近「按你说的改」。
            parsedSteps = []
        }
        var newSteps: [DeepTaskStep] = []
        var idMap: [String: String] = [:]

        for (index, rawStep) in parsedSteps.enumerated() {
            let title = rawStep.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedTitle(title).isEmpty else { continue }
            guard !keptTitles.contains(normalizedTitle(title)) else { continue }

            let newID = "replan-\(index + 1)-" + String(UUID().uuidString.prefix(8))
            idMap[rawStep.id] = newID

            var dependencies: [String] = []
            for dependency in rawStep.dependsOn {
                // 新计划里的内部依赖映射成新 id；指向已完成步骤的直接保留
                if let mapped = idMap[dependency], !dependencies.contains(mapped) {
                    dependencies.append(mapped)
                } else if keptSteps.contains(where: { $0.id == dependency }), !dependencies.contains(dependency) {
                    dependencies.append(dependency)
                }
            }

            newSteps.append(DeepTaskStep(
                id: newID,
                title: title,
                query: rawStep.query.isEmpty ? title : rawStep.query,
                toolHint: rawStep.toolHint,
                expectedOutput: rawStep.expectedOutput,
                dependsOn: dependencies,
                status: .pending
            ))
        }

        if newSteps.isEmpty {
            // 模型没给出可用步骤：按用户原话补一步真实搜索，绝不假装「已按新指令调整」
            newSteps.append(DeepTaskStep(
                id: "replan-guidance-" + String(UUID().uuidString.prefix(8)),
                title: "按新指令补充调研",
                query: guidance,
                toolHint: .webSearch,
                expectedOutput: "围绕「\(guidance)」找到可点击的实据",
                dependsOn: [],
                status: .pending
            ))
        }

        // 插话之后仍要有收口步骤；已有一份汇总就不重复加
        let hasSynthesis = newSteps.contains { $0.toolHint == .synthesis }
        if !hasSynthesis {
            let synthesisDependencies = newSteps.map(\.id)
            newSteps.append(DeepTaskStep(
                id: "replan-synthesis-" + String(UUID().uuidString.prefix(8)),
                title: "按新指令重新收口",
                query: "按用户新指令调整后的结论汇总：\(guidance)",
                toolHint: .synthesis,
                expectedOutput: "把新指令带来的变化写进结论与行动清单",
                dependsOn: synthesisDependencies,
                status: .pending
            ))
        }

        // 剩余名额：已完成的步骤一个都不丢，只裁掉多出来的新步骤
        let remainingSlots = max(0, limit - keptSteps.count)
        if newSteps.count > remainingSlots {
            newSteps = Array(newSteps.prefix(remainingSlots))
        }

        result.plan.steps = keptSteps + newSteps
        result.plan.normalize(goal: record.goal, maxSteps: limit)

        if !result.userGuidance.contains(where: { normalizedTitle($0) == normalizedTitle(guidance) }) {
            result.userGuidance.append(guidance)
        }
        result.status = .running
        result.errorNote = nil
        return result
    }

    /// 判定两条标题是不是同一件事：去空白、去标点、忽略大小写
    static func normalizedTitle(_ raw: String) -> String {
        let dropped: Set<Character> = [" ", "\t", "\n", "：", ":", "，", ",", "。", "、", "·", "-", "—"]
        return String(raw.filter { !dropped.contains($0) }).lowercased()
    }
}