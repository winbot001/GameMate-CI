import Foundation
import Observation
import SwiftUI

struct Place: Codable, Hashable, Identifiable {
    var name: String
    var latitude: Double
    var longitude: Double

    var id: String { "\(name)|\(latitude)|\(longitude)" }

    static let shanghai = Place(name: "上海", latitude: 31.2304, longitude: 121.4737)
    static let empty = Place(name: "", latitude: 0, longitude: 0)

    var isSet: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !(latitude == 0 && longitude == 0)
    }
}

struct RegionOption: Identifiable, Hashable {
    let code: String
    let name: String

    var id: String { code }

    static let appStore: [RegionOption] = [
        RegionOption(code: "cn", name: "中国区"),
        RegionOption(code: "hk", name: "香港"),
        RegionOption(code: "tw", name: "台湾"),
        RegionOption(code: "us", name: "美国"),
        RegionOption(code: "jp", name: "日本"),
        RegionOption(code: "kr", name: "韩国")
    ]

    static let steam: [RegionOption] = [
        RegionOption(code: "cn", name: "中国"),
        RegionOption(code: "us", name: "美国"),
        RegionOption(code: "jp", name: "日本"),
        RegionOption(code: "hk", name: "香港")
    ]
}


@MainActor
@Observable
final class SettingsStore {
    private enum Keys {
        static let place = "gm.place.v1"
        static let useLocation = "gm.useLocation.v1"
        static let appStoreRegion = "gm.appStoreRegion.v1"
        static let steamRegion = "gm.steamRegion.v1"
        static let aiKeywords = "gm.aiKeywords.v1"
        static let githubSince = "gm.githubSince.v1"
        static let appearance = "gm.appearance.v1"
        static let morningBrief = "gm.morningBrief.v1"
        static let middayBrief = "gm.middayBrief.v1"
        static let eveningBrief = "gm.eveningBrief.v1"
        static let assistantName = "gm.assistantName.v1"
        static let chatTheme = "gm.chatTheme.v1"
        static let briefMorningStart = "gm.briefMorningStart.v1"
        static let briefEveningStart = "gm.briefEveningStart.v1"
    }

    var place: Place
    var useCurrentLocation: Bool
    var appStoreRegion: String
    var steamRegion: String
    var aiKeywords: String
    var githubSince: String
    var appearance: AppearanceMode
    var morningBrief: Bool
    var middayBrief: Bool
    var eveningBrief: Bool
    var assistantName: String
    var chatTheme: ChatTheme
    var briefMorningStart: Int
    var briefEveningStart: Int

    // MARK: - 模型提供商（键在 AIProviderKeys 里，服务层也要读）
    /// 当前使用的模型提供商；老用户升级后默认 DeepSeek
    var aiProvider: AIProvider
    /// DeepSeek 使用的模型名
    var deepseekModel: String
    /// 智谱使用的模型名（预设或用户自定义）
    var zhipuModel: String

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Keys.place),
           let decoded = try? JSONDecoder().decode(Place.self, from: data) {
            // 老版本默认给的是上海；坐标完全一致说明用户没选过，按未设置处理
            if decoded.latitude == Place.shanghai.latitude,
               decoded.longitude == Place.shanghai.longitude,
               decoded.name == Place.shanghai.name {
                place = .empty
            } else {
                place = decoded
            }
        } else {
            place = .empty
        }
        useCurrentLocation = defaults.bool(forKey: Keys.useLocation)
        appStoreRegion = defaults.string(forKey: Keys.appStoreRegion) ?? "cn"
        steamRegion = defaults.string(forKey: Keys.steamRegion) ?? "cn"
        aiKeywords = defaults.string(forKey: Keys.aiKeywords) ?? "LLM"
        githubSince = defaults.string(forKey: Keys.githubSince) ?? "daily"
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        morningBrief = defaults.object(forKey: Keys.morningBrief) as? Bool ?? true
        middayBrief = defaults.object(forKey: Keys.middayBrief) as? Bool ?? true
        eveningBrief = defaults.object(forKey: Keys.eveningBrief) as? Bool ?? true
        assistantName = defaults.string(forKey: Keys.assistantName) ?? ""
        chatTheme = ChatTheme(rawValue: defaults.string(forKey: Keys.chatTheme) ?? "") ?? .system
        briefMorningStart = defaults.object(forKey: Keys.briefMorningStart) as? Int ?? 6
        briefEveningStart = defaults.object(forKey: Keys.briefEveningStart) as? Int ?? 20
        // 老用户没有这些键：提供商回退 DeepSeek，模型回退各自默认值，行为与升级前一致
        aiProvider = AIProvider.provider(from: defaults.string(forKey: AIProviderKeys.provider))
        deepseekModel = defaults.string(forKey: AIProviderKeys.deepseekModel)
            ?? AIProvider.deepseek.defaultModel
        zhipuModel = defaults.string(forKey: AIProviderKeys.zhipuModel)
            ?? AIProvider.zhipu.defaultModel
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(try? JSONEncoder().encode(place), forKey: Keys.place)
        defaults.set(useCurrentLocation, forKey: Keys.useLocation)
        defaults.set(appStoreRegion, forKey: Keys.appStoreRegion)
        defaults.set(steamRegion, forKey: Keys.steamRegion)
        defaults.set(aiKeywords, forKey: Keys.aiKeywords)
        defaults.set(githubSince, forKey: Keys.githubSince)
        defaults.set(appearance.rawValue, forKey: Keys.appearance)
        defaults.set(morningBrief, forKey: Keys.morningBrief)
        defaults.set(middayBrief, forKey: Keys.middayBrief)
        defaults.set(eveningBrief, forKey: Keys.eveningBrief)
        defaults.set(assistantName, forKey: Keys.assistantName)
        defaults.set(chatTheme.rawValue, forKey: Keys.chatTheme)
        defaults.set(briefMorningStart, forKey: Keys.briefMorningStart)
        defaults.set(briefEveningStart, forKey: Keys.briefEveningStart)
        defaults.set(aiProvider.rawValue, forKey: AIProviderKeys.provider)
        defaults.set(deepseekModel, forKey: AIProviderKeys.deepseekModel)
        defaults.set(zhipuModel, forKey: AIProviderKeys.zhipuModel)
    }

    /// 当前 provider 实际生效的模型名（空值自动回退默认模型）
    var currentModel: String {
        switch aiProvider {
        case .deepseek: return AIProvider.deepseek.resolveModel(deepseekModel)
        case .zhipu: return AIProvider.zhipu.resolveModel(zhipuModel)
        }
    }

    func binding<T>(_ keyPath: ReferenceWritableKeyPath<SettingsStore, T>) -> Binding<T> {
        Binding(
            get: { self[keyPath: keyPath] },
            set: { newValue in
                self[keyPath: keyPath] = newValue
                self.save()
            }
        )
    }
}