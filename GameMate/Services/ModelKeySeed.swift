import Foundation

/// 构建时由 CI 写进 `ModelKeys.plist` 的默认模型 Key（Key 本身不进仓库）。
///
/// 这是给「装完即用」的包准备的：启动时把 plist 里的 Key 注入内存并尽量写进各自的
/// Keychain 槽位。`AIChatConfig.inject` 的注入值优先于 Keychain，所以即使重签后的包
/// Keychain 写入失败，当次启动也能直接用。
///
/// 没有这个 plist 的正常包什么都不做（行为与之前完全一致）。
enum ModelKeySeed {
    static let fileName = "ModelKeys"
    /// 「默认提供商归位到 DeepSeek」只做一次，之后用户切到智谱不会被改回来
    private static let providerDefaultsFlag = "gm.modelKeySeed.defaults.v1"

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

    /// App 启动时调用：把内置 Key 写进 Keychain，并保留在内存注入里。
    @MainActor
    static func apply(bundle: Bundle = .main) {
        // 单元测试的宿主 App 也会走到这里：测试自己注入受控的假 Key，不读构建期真实 Key
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        let keys = bundledKeys(bundle: bundle)
        guard !keys.isEmpty else { return }

        if let key = keys["deepseek"] {
            AIChatConfig.inject(key, for: .deepseek)
            _ = KeychainStore.save(key, for: AIProvider.deepseek.keychainKey)
        }
        if let key = keys["zhipu"] {
            AIChatConfig.inject(key, for: .zhipu)
            _ = KeychainStore.save(key, for: AIProvider.zhipu.keychainKey)
        }
        if let key = keys["tavily"] {
            AssistantViewModel.seedTavilyKey(key)
        }

        // 第一次跑这份内置 Key 的包时，把提供商归到默认的 DeepSeek；
        // 之后用户自己在设置里切到智谱不会再被改回来（只归位一次）。
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: providerDefaultsFlag) {
            defaults.set(AIProvider.defaultProvider.rawValue, forKey: AIProviderKeys.provider)
            defaults.set(true, forKey: providerDefaultsFlag)
        }
    }
}
