import Foundation
import Observation

enum SteamError: LocalizedError {
    case badResponse(Int)
    case empty

    var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "Steam 返回 \(code)"
        case .empty: return "暂时没有拿到 Steam 榜单"
        }
    }
}

enum SteamService {
    static func fetchAll(region: String) async throws -> [SteamCategory: [SteamItem]] {
        var components = URLComponents(string: "https://store.steampowered.com/api/featuredcategories")
        components?.queryItems = [
            URLQueryItem(name: "cc", value: region),
            URLQueryItem(name: "l", value: "schinese")
        ]
        guard let url = components?.url else { throw SteamError.empty }

        let data = try await HTTP.get(url, accept: "application/json", timeout: 25)

        return try parse(data)
    }

    /// 解析单独抽出来，好脱离网络做单元测试
    static func parse(_ data: Data) throws -> [SteamCategory: [SteamItem]] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SteamError.empty
        }

        var result: [SteamCategory: [SteamItem]] = [:]
        for category in SteamCategory.allCases {
            guard let section = root[category.key] as? [String: Any],
                  let rawItems = section["items"] as? [[String: Any]] else {
                continue
            }
            var items: [SteamItem] = []
            for entry in rawItems {
                guard let id = entry["id"] as? Int, let name = entry["name"] as? String else { continue }
                let header = (entry["header_image"] as? String) ?? (entry["large_capsule_image"] as? String)
                items.append(
                    SteamItem(
                        id: id,
                        rank: items.count + 1,
                        name: name,
                        imageURL: header.flatMap { URL(string: $0) },
                        finalPrice: entry["final_price"] as? Int,
                        originalPrice: entry["original_price"] as? Int,
                        discount: entry["discount_percent"] as? Int,
                        currency: entry["currency"] as? String
                    )
                )
            }
            if !items.isEmpty { result[category] = items }
        }

        if result.isEmpty { throw SteamError.empty }
        return result
    }
}

@MainActor
@Observable
final class SteamViewModel {
    var sections: [SteamCategory: [SteamItem]] = [:]
    var selected: SteamCategory = .topSellers
    var isLoading = false
    var errorMessage: String?
    var lastUpdated: Date?
    private var hasLoadedFromNetwork = false
    private var loadedRegion: String = ""
    private var loadToken = 0

    var items: [SteamItem] {
        sections[selected] ?? []
    }

    func load(region: String, force: Bool = false) async {
        let sameRegion = (loadedRegion == region)
        if !force && hasLoadedFromNetwork && !sections.isEmpty && sameRegion { return }

        guard !isLoading || !sameRegion else { return }
        if !sameRegion {
            sections = [:]
            lastUpdated = nil
            loadedRegion = region
            hasLoadedFromNetwork = false
        }

        let key = "steam.\(region)"
        if sections.isEmpty, let cached = FeedCache.load([SteamCategory: [SteamItem]].self, key: key) {
            sections = cached.value.mapValues { Array($0.prefix(10)) }
            lastUpdated = cached.savedAt
            if !sections.keys.contains(selected),
               let first = SteamCategory.allCases.first(where: { sections[$0] != nil }) {
                selected = first
            }
        }

        loadToken += 1
        let token = loadToken

        isLoading = true
        errorMessage = nil
        defer { if token == loadToken { isLoading = false } }

        do {
            let fetched = try await SteamService.fetchAll(region: region)
            guard token == loadToken else { return }
            sections = fetched.mapValues { Array($0.prefix(10)) }
            hasLoadedFromNetwork = true
            lastUpdated = Date()
            FeedCache.save(sections, key: key)
            if !sections.keys.contains(selected),
               let first = SteamCategory.allCases.first(where: { sections[$0] != nil }) {
                selected = first
            }
        } catch {
            guard token == loadToken else { return }
            errorMessage = "加载失败：\(FriendlyError.text(error))"
        }
    }
}
