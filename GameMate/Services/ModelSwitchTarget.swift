import Foundation

/// 「换模型重答」的目标选择。
///
/// 规则：永远挑**另一家**提供商；当前由 `GLM-4-Flash` 生成就显示「用 DeepSeek 重答」，
/// 反之显示「用智谱重答」。另一家没配 Key 时不隐藏按钮，而是给一句温和的引导。
enum ModelSwitchTarget {
    struct Option: Equatable {
        /// 要切换到的提供商
        let provider: AIProvider
        /// 气泡元信息上的模型名，如 `DeepSeek` / `GLM-4-Flash`
        let displayName: String
        /// 按钮文案，如「用 DeepSeek 重答」
        let actionTitle: String
        /// 另一家有没有配 Key
        let hasKey: Bool

        var isAvailable: Bool { hasKey }

        /// 没 Key 时按钮下方那句引导
        var missingKeyHint: String {
            "还没有 \(displayName) 的 Key，去设置里填一下就能换着问。"
        }
    }

    /// 当前 → 另一家
    static func alternative(to provider: AIProvider) -> AIProvider {
        switch provider {
        case .deepseek: return .zhipu
        case .zhipu: return .deepseek
        }
    }

    /// 气泡元信息上的短名：智谱统一叫 `智谱`，DeepSeek 就叫 `DeepSeek`
    static func shortName(_ provider: AIProvider) -> String {
        switch provider {
        case .deepseek: return "DeepSeek"
        case .zhipu: return "智谱"
        }
    }

    /// 按钮文案
    static func actionTitle(from current: AIProvider) -> String {
        "用 " + shortName(alternative(to: current)) + " 重答"
    }

    /// 气泡元信息：用哪家的哪个模型生成的
    static func displayName(for config: AIChatConfig) -> String {
        switch config.provider {
        case .deepseek:
            return "DeepSeek"
        case .zhipu:
            return formattedModelName(config.model)
        }
    }

    /// `glm-4-flash` → `GLM-4-Flash`；不是 glm 系列就原样返回
    static func formattedModelName(_ raw: String) -> String {
        let model = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return "智谱" }
        guard model.lowercased().hasPrefix("glm") else { return model }

        let parts = model.split(separator: "-").map(String.init)
        guard let first = parts.first else { return model }
        let head = first.uppercased()
        let rest = parts.dropFirst().map { part -> String in
            guard let initial = part.first else { return part }
            return String(initial).uppercased() + part.dropFirst()
        }
        return ([head] + rest).joined(separator: "-")
    }

    /// 从消息上记录的模型名反推提供商（老消息没有这个字段时返回 nil）
    static func provider(fromLabel label: String?) -> AIProvider? {
        let trimmed = (label ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("glm") || trimmed.contains("智谱") || trimmed.contains("zhipu") {
            return .zhipu
        }
        if trimmed.contains("deepseek") { return .deepseek }
        return nil
    }

    /// 目标模型看不了图、而这条提问带图时，换模型重答会只能丢图或降级 OCR。
    /// 返回一句给界面的原因，`nil` 表示不拦截。
    static func imageRegenerationBlockReason(
        userMessage: ChatMessage?,
        config: AIChatConfig
    ) -> String? {
        guard let userMessage else { return nil }
        guard userMessage.attachmentList.contains(where: { $0.kind == .image }) else { return nil }
        guard !ModelVisionCapability.supportsVision(config: config) else { return nil }
        return "\(displayName(for: config)) 看不了图片，这条提问带图，换过去会丢图。"
    }

    /// 选一个可用的目标：有 Key 优先另一家；另一家没 Key 但当前有 Key 就直接返回它（界面去引导设置）
    static func option(
        current: AIProvider,
        hasKey: (AIProvider) -> Bool
    ) -> Option {
        let target = alternative(to: current)
        let targetHasKey = hasKey(target)
        let config = AIChatConfig.config(for: target)
        return Option(
            provider: target,
            displayName: displayName(for: config),
            actionTitle: actionTitle(from: current),
            hasKey: targetHasKey
        )
    }
}