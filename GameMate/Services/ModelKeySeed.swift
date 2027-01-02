import Foundation

/// 个人包可以提供默认值。始终优先沿用用户在本机保存的设置。
enum ModelKeySeed {
    static let fileName = "ModelKeys"
    /// 读取 plist 里可选的三个槽位：deepseek / zhipu / tavily（大小写不敏感）
    static func bundledKeys(bundle: Bundle = .main) -> [String: String] {
        guard let url = bundle.url(forResource: fileName, withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = raw as? [String: Any] else { return [:] }
        var keys: [String: String] = [:]
        for (name, value) in dict {
            guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            keys[name.lowercased()] = text
        }
        return keys
    }

    private static func flag(_ slot: String) -> String { "gm.seed.disabled." + slot }

    static func disableDefault(_ slot: String, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: flag(slot))
    }

    static func candidate(_ slot: String, keys: [String: String], existing: String?,
                          defaults: UserDefaults = .standard) -> String? {
        guard existing?.isEmpty != false, !defaults.bool(forKey: flag(slot)) else { return nil }
        return keys[slot]
    }

    @MainActor
    static func apply(bundle: Bundle = .main) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let keys = bundledKeys(bundle: bundle)
        for provider in AIProvider.allCases {
            guard let key = candidate(provider.rawValue, keys: keys, existing: AIChatConfig.apiKey(for: provider)) else { continue }
            if !KeychainStore.save(key, for: provider.keychainKey) {
                AIChatConfig.inject(key, for: provider)
            }
        }
        if let key = candidate("tavily", keys: keys, existing: AssistantViewModel.currentTavilyKey) {
            AssistantViewModel.seedTavilyKey(key)
        }
        // 仅在尚未选择模型的全新安装中，自动选择已有密钥的服务。
        let defaults = UserDefaults.standard
        if defaults.string(forKey: AIProviderKeys.provider) == nil,
           let available = AIProvider.allCases.first(where: { AIChatConfig.apiKey(for: $0) != nil }) {
            defaults.set(available.rawValue, forKey: AIProviderKeys.provider)
        }
    }
}
