import Foundation

struct AppStoreDetail {
    let description: String
    let genres: [String]
    let rating: Double
    let ratingCount: Int
    let price: String
    let version: String
    let releaseNotes: String?
    let screenshots: [URL]
}

/// App Store 公开查询接口，用来给榜单条目补上简介、截图、评分
enum AppStoreDetailService {
    static func fetch(trackId: String, region: String) async throws -> AppStoreDetail {
        guard let url = URL(string: "https://itunes.apple.com/lookup?id=\(trackId)&country=\(region)&lang=zh_cn") else {
            throw AppStoreError.empty
        }
        let data = try await HTTP.get(url, accept: "application/json", timeout: 20)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]],
              let first = results.first else {
            throw AppStoreError.empty
        }

        let screenshots = (first["screenshotUrls"] as? [String] ?? [])
            .compactMap { URL(string: $0) }
        let rating = (first["averageUserRating"] as? Double)
            ?? Double(first["averageUserRating"] as? Int ?? 0)

        return AppStoreDetail(
            description: first["description"] as? String ?? "",
            genres: first["genres"] as? [String] ?? [],
            rating: rating,
            ratingCount: first["userRatingCount"] as? Int ?? 0,
            price: first["formattedPrice"] as? String ?? "",
            version: first["version"] as? String ?? "",
            releaseNotes: first["releaseNotes"] as? String,
            screenshots: screenshots
        )
    }
}