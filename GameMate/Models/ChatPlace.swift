import Foundation
import CoreLocation

struct ChatPlace: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let address: String?
    let latitude: Double
    let longitude: Double
    let distanceMeters: Int?

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var distanceText: String? {
        guard let distanceMeters else { return nil }
        if distanceMeters < 1000 { return "距你 \(distanceMeters) 米" }
        return String(format: "距你 %.1f 公里", Double(distanceMeters) / 1000)
    }

    var mapsURL: URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "ll", value: "\(latitude),\(longitude)"),
            URLQueryItem(name: "q", value: name)
        ]
        return components?.url
    }

    static func make(
        name: String,
        address: String?,
        coordinate: CLLocationCoordinate2D,
        distanceMeters: Int?
    ) -> ChatPlace {
        ChatPlace(
            id: "\(coordinate.latitude),\(coordinate.longitude),\(name)",
            name: name.isEmpty ? "未命名地点" : name,
            address: address?.isEmpty == true ? nil : address,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            distanceMeters: distanceMeters
        )
    }
}

/// 这一轮回答里出现过的地点，聊天界面据此画出地图卡片
@MainActor
enum PlaceRegistry {
    private(set) static var items: [ChatPlace] = []

    static func reset() {
        items = []
    }

    static func add(_ place: ChatPlace) {
        guard !items.contains(where: { $0.id == place.id }) else { return }
        items.append(place)
    }
}