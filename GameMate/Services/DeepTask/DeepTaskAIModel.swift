import Foundation

/// 生产环境的大模型适配器。
///
/// 只做三件事：拆计划、按新指令重规划、起草报告；三次调用都有明确的结构化输出契约。
/// 没有 Key / 网络失败 / 模型胡写，一律返回 nil，由确定性解析器和基线报告接手——
/// 深度任务绝不因为模型不可用而崩，也绝不编数据。
@MainActor
final class DeepTaskAIModel: DeepTaskModelProviding {
    private let planTimeout: TimeInterval = 45
    private let reportTimeout: TimeInterval = 90

    // MARK: - 阶段 1：拆计划

    func planDraft(goal: String, guidance: [String], budget: DeepTaskBudget) async -> String? {
        let user = """
        目标：\(goal)
        最多步骤数：\(budget.normalized().maxSteps)
        \(guidanceBlock(guidance))
        """
        return await complete(
            system: Self.planSystemPrompt,
            user: user,
            temperature: 0.2,
            timeout: planTimeout
        )
    }

    // MARK: - 中途插话：只重排还没开始的步骤

    func replanDraft(
        goal: String,
        guidance: [String],
        remaining: [DeepTaskStep],
        budget: DeepTaskBudget
    ) async -> String? {
        let remainingBlock = remaining
            .prefix(12)
            .map { "- \($0.displayTitle)（工具 \($0.toolHint.rawValue)，检索词 \($0.query)）" }
            .joined(separator: "\n")

        let user = """
        目标：\(goal)
        \(guidanceBlock(guidance))
        还没执行的步骤：
        \(remainingBlock.isEmpty ? "（没有待执行步骤）" : remainingBlock)
        最多步骤数：\(budget.normalized().maxSteps)
        只输出调整后的完整计划 JSON。
        """
        return await complete(
            system: Self.planSystemPrompt,
            user: user,
            temperature: 0.2,
            timeout: planTimeout
        )
    }

    // MARK: - 阶段 4：起草报告

    func reportDraft(
        goal: String,
        notes: [DeepTaskStepNote],
        guidance: [String],
        budget: DeepTaskBudget
    ) async -> String? {
        let user = """
        目标：\(goal)
        \(guidanceBlock(guidance))
        已经查到的精简笔记（每步只给关键事实、指标和来源，不要凭空补）：
        \(notesBlock(notes))
        请只输出报告 JSON。
        """
        return await complete(
            system: Self.reportSystemPrompt,
            user: user,
            temperature: 0.4,
            timeout: reportTimeout
        )
    }

    // MARK: - 统一调用

    private func complete(
        system: String,
        user: String,
        temperature: Double,
        timeout: TimeInterval
    ) async -> String? {
        guard let key = AssistantViewModel.currentAPIKey else {
            AppLog.info("深度任务：没有配置模型 Key，改用确定性兜底")
            return nil
        }
        let messages: [[String: Any]] = [
            ["role": "system", "content": system],
            ["role": "user", "content": user]
        ]
        do {
            let reply = try await DeepSeekService.complete(
                apiKey: key,
                messages: messages,
                tools: [],
                config: AIChatConfig.current,
                temperature: temperature,
                timeout: timeout
            )
            let text = reply.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (text?.isEmpty ?? true) ? nil : text
        } catch {
            AppLog.error("深度任务模型调用失败：\(error.localizedDescription)")
            return nil
        }
    }

    private func guidanceBlock(_ guidance: [String]) -> String {
        let items = guidance
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !items.isEmpty else { return "" }
        return "用户在执行中补充的指令（必须体现到还没执行的步骤里）：\n"
            + items.map { "- " + String($0.prefix(200)) }.joined(separator: "\n")
    }

    /// 传给模型的笔记也要控长：每步最多 8 条事实、总长 1200 字
    private func notesBlock(_ notes: [DeepTaskStepNote]) -> String {
        guard !notes.isEmpty else { return "（没有查到任何实据，dataGaps 里如实说明）" }

        var blocks: [String] = []
        for note in notes.prefix(24) {
            var lines: [String] = []
            lines.append("## \(note.title.isEmpty ? note.stepId : note.title)")
            if note.isDegraded {
                lines.append("（降级：\(note.errorNote ?? "没有可用实据")）")
            }
            for fact in note.keyFacts.prefix(8) {
                lines.append("- " + fact)
            }
            if !note.metrics.isEmpty {
                lines.append("- 指标：" + note.metrics
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: "；"))
            }
            let links = note.sources.compactMap { source -> String? in
                guard let link = source.link else { return nil }
                return (source.title.isEmpty ? source.domain : source.title) + " " + link.absoluteString
            }
            if !links.isEmpty {
                lines.append("- 来源：\n" + links.prefix(6).map { "  · " + $0 }.joined(separator: "\n"))
            }
            var block = lines.joined(separator: "\n")
            if block.count > 1200 { block = String(block.prefix(1200)) + "…" }
            blocks.append(block)
        }
        return blocks.joined(separator: "\n\n")
    }

    // MARK: - 提示词（只约束结构，不写人设、不预设答案）

    static let planSystemPrompt = """
    你是一个结构化任务拆解器。只输出一个 JSON 对象，不要代码围栏，不要任何解释文字。
    JSON 结构：
    {"summary": "一句话说明这份计划怎么查",
     "steps": [{"id": "step-1", "title": "这一步做什么", "query": "真实可执行的检索词",
                "toolHint": "webSearch", "expectedOutput": "这一步要拿到什么", "dependsOn": []}]}
    规则：
    1. 3 到 maxSteps 步，每一步只做一件事，能并行就并行，必须有一步用 synthesis 收口；
    2. toolHint 只能是 webSearch / githubRepo / knowledgeBase / stock / discover / synthesis；
    3. dependsOn 只能引用排在它前面的步骤 id，不要自引用、不要引用后面的步骤；
    4. query 写真实检索词（可以是中文或英文），不要写「请帮我查」这类客套话；
    5. 不要写角色设定、语气说明或免责声明，也不要在 JSON 里塞答案。
    如果信息不足，就在 expectedOutput 里写清「需要确认什么」，不要编。
    """

    static let reportSystemPrompt = """
    你是一个结构化调研报告撰写器。只输出一个 JSON 对象，不要代码围栏，不要任何解释文字。
    JSON 结构：
    {"title": "报告标题",
     "executiveSummary": "执行摘要，把结论说清楚",
     "comparisonHeaders": ["对象", "指标1", "指标2"],
     "comparisonRows": [["对象A", "12", "34"]],
     "chartSeries": [{"title": "对比项", "unit": "单位", "bars": [{"label": "对象A", "value": 12, "note": "备注"}]}],
     "sections": [{"heading": "每一个调研步骤的标题", "bullets": ["要点，只写查到的实据"]}],
     "actionItems": ["可以直接执行的下一步"],
     "dataGaps": ["没查到、或数据互相矛盾的地方，如实写"],
     "sources": [{"title": "来源标题", "url": "https://...", "domain": "站点", "snippet": "摘要"}]}
    规则：
    1. 所有数字必须是 JSON number，不要写 "约" / "左右" / "null"；
    2. 只使用给定笔记里的实据：笔记里没有的数字、参数、结论一律不要写；
    3. 每个降级步骤都要在 dataGaps 里如实说明缺了什么；
    4. 每个非降级调研步骤都要有对应的 section（heading 用该步骤标题）；
    5. sources 只能从笔记给出的链接里挑，不要发明链接；没有链接就留空数组；
    6. actionItems 至少一条，写具体动作，不写空话。
    """
}