import Foundation

// MARK: - 工具查回的结果（引擎与真实工具之间的唯一契约）

/// 一步真实查回来的东西。`facts` 是给人看的实据，`metrics` 是能画图的数字，
/// `sources` 是可点击直链；`error` 有值就说明这次没查到。
struct DeepTaskToolOutcome: Hashable {
    var facts: [String]
    var metrics: [String: String]
    var sources: [ChatSourceLink]
    var error: String?

    init(
        facts: [String] = [],
        metrics: [String: String] = [:],
        sources: [ChatSourceLink] = [],
        error: String? = nil
    ) {
        self.facts = DeepTaskToolOutcome.cleanFacts(facts)
        self.metrics = DeepTaskToolOutcome.cleanMetrics(metrics)
        self.sources = DeepTaskToolOutcome.cleanSources(sources)
        let cleanedError = error?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.error = (cleanedError?.isEmpty ?? true) ? nil : cleanedError
    }

    var isEmpty: Bool { facts.isEmpty && metrics.isEmpty && sources.isEmpty }

    /// 能进报告的最小条件：没有报错，且至少有 1 条实据
    var hasUsableEvidence: Bool {
        error == nil && !facts.isEmpty
    }

    static func failure(_ message: String) -> DeepTaskToolOutcome {
        DeepTaskToolOutcome(error: message)
    }

    /// 去空行、去重、单条不超过 400 字、最多 12 条：既保真又不会把上下文撑爆
    static func cleanFacts(_ facts: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for fact in facts {
            var text = fact.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            text = text.replacingOccurrences(of: "\r\n", with: "\n")
            if text.count > 400 { text = String(text.prefix(400)) + "…" }
            guard seen.insert(text).inserted else { continue }
            result.append(text)
            if result.count >= 12 { break }
        }
        return result
    }

    static func cleanMetrics(_ metrics: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in metrics {
            let cleanedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedKey.isEmpty, !cleanedValue.isEmpty else { continue }
            result[cleanedKey] = cleanedValue
        }
        return result
    }

    static func cleanSources(_ sources: [ChatSourceLink]) -> [ChatSourceLink] {
        var seen = Set<String>()
        var result: [ChatSourceLink] = []
        for source in sources {
            guard let link = source.link else { continue }
            let key = link.absoluteString
            guard seen.insert(key).inserted else { continue }
            result.append(source)
        }
        return result
    }
}

// MARK: - 确定性 Step Gate

/// 阶段 3 的质检不靠模型打分，只靠可复现的硬条件：
/// 有没有实据、实据够不够多、是不是全在报错。单测和线上跑的是同一份判定。
enum DeepTaskStepGate {
    /// 非汇总步骤至少要有这么多条有意义的事实
    static let minimumFacts = 2

    struct Verdict: Hashable {
        let passed: Bool
        let reason: String

        static let ok = Verdict(passed: true, reason: "")
        static func fail(_ reason: String) -> Verdict { Verdict(passed: false, reason: reason) }
    }

    static func inspect(
        _ outcome: DeepTaskToolOutcome,
        minimumFacts: Int = DeepTaskStepGate.minimumFacts
    ) -> Verdict {
        if let error = outcome.error, !error.isEmpty {
            return .fail("工具报错：\(error)")
        }
        if outcome.facts.isEmpty {
            return .fail("这一步没有查到任何实据")
        }

        let meaningful = outcome.facts.filter { !isFailureFact($0) }
        let required = max(1, minimumFacts)
        if meaningful.isEmpty {
            return .fail("查回来的全是错误或空摘要，不能当实据")
        }
        if meaningful.count < required {
            return .fail("只查到 \(meaningful.count) 条可用实据，低于下限 \(required) 条")
        }
        return .ok
    }

    /// 这条事实是不是「没查到」的另一种说法
    static func isFailureFact(_ raw: String) -> Bool {
        let text = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !text.isEmpty else { return true }

        let markers = [
            "失败", "错误", "异常", "超时", "没有查到", "没查到", "查不到", "无法获取",
            "未找到", "找不到", "不可用", "暂无数据", "空结果",
            "error", "failed", "failure", "timeout", "not found", "no result", "unavailable"
        ]
        return markers.contains { text.contains($0) }
    }

    /// 质检没过时自动改词：补英文关键词 / 换评测与开源实现的说法。
    ///
    /// 只做确定性的追加，不改用户原本的关键词，避免越改越偏。
    static func rewrittenQuery(step: DeepTaskStep, attempt: Int) -> String {
        let base = step.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return step.title }

        // 汇总步骤不查外部数据，改词没有意义
        guard step.toolHint.isResearch else { return base }

        switch attempt {
        case ...0:
            return base
        case 1:
            return base + " review benchmark 评测 对比"
        case 2:
            if step.toolHint == .githubRepo {
                return base + " alternatives open source 开源实现"
            }
            return base + " github 开源实现 对比"
        default:
            return base + " 官方 数据 报告"
        }
    }
}

// MARK: - StepNote 提炼

/// 跑完一步立刻把工具结果压成 `DeepTaskStepNote`：只留精简事实、指标、来源，
/// 原始网页一个字都不进主上下文。
enum DeepTaskStepNoteBuilder {
    static func note(
        step: DeepTaskStep,
        outcome: DeepTaskToolOutcome,
        durationMs: Int,
        completedAt: Date = Date(),
        fallbackErrorNote: String? = nil
    ) -> DeepTaskStepNote {
        let verdict = DeepTaskStepGate.inspect(outcome)
        let degraded = !verdict.passed

        let facts = degraded
            ? []
            : outcome.facts.filter { !DeepTaskStepGate.isFailureFact($0) }
        let errorNote = degraded
            ? (outcome.error ?? fallbackErrorNote ?? verdict.reason)
            : nil

        return DeepTaskStepNote(
            stepId: step.id,
            title: step.displayTitle,
            keyFacts: facts,
            metrics: degraded ? [:] : outcome.metrics,
            sources: degraded ? [] : outcome.sources,
            isDegraded: degraded,
            completedAt: completedAt,
            durationMs: durationMs,
            errorNote: errorNote
        )
    }
}