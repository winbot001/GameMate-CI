import Foundation
import Observation

enum WeatherError: LocalizedError {
    case badURL
    case badResponse(Int)
    case emptyData
    case noResult

    var errorDescription: String? {
        switch self {
        case .badURL: return "接口地址有误"
        case .badResponse(let code): return "天气服务返回 \(code)"
        case .emptyData: return "天气数据为空"
        case .noResult: return "没有找到这个城市"
        }
    }
}

struct GeocodeSuggestion: Identifiable, Hashable {
    let place: Place
    let subtitle: String

    var id: String { place.id }
}

enum WeatherService {
    private struct OpenMeteoResponse: Decodable {
        struct Current: Decodable {
            let time: String?
            let temperature_2m: Double?
            let relative_humidity_2m: Double?
            let apparent_temperature: Double?
            let weather_code: Int?
            let wind_speed_10m: Double?
            let wind_direction_10m: Double?
            let is_day: Int?
        }

        struct Hourly: Decodable {
            let time: [String]?
            let temperature_2m: [Double]?
            let weather_code: [Int]?
            let precipitation_probability: [Double]?
        }

        struct Daily: Decodable {
            let time: [String]?
            let weather_code: [Int]?
            let temperature_2m_max: [Double]?
            let temperature_2m_min: [Double]?
            let precipitation_probability_max: [Double]?
        }

        let timezone: String?
        let current: Current?
        let hourly: Hourly?
        let daily: Daily?
    }

    private struct GeocodeResponse: Decodable {
        struct Hit: Decodable {
            let name: String?
            let latitude: Double?
            let longitude: Double?
            let country: String?
            let admin1: String?
        }

        let results: [Hit]?
    }

    static func fetchMain(latitude: Double, longitude: Double) async throws -> WeatherSnapshot {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "7")
        ]

        guard let url = components?.url else { throw WeatherError.badURL }

        let data = try await HTTP.get(url, accept: "application/json", timeout: 20)

        let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
        guard let current = decoded.current else { throw WeatherError.emptyData }

        let time = current.time ?? ""
        let currentSlot = WeatherSnapshot.Current(
            time: time,
            temperature: current.temperature_2m ?? 0,
            apparent: current.apparent_temperature ?? current.temperature_2m ?? 0,
            humidity: current.relative_humidity_2m ?? 0,
            wind: current.wind_speed_10m ?? 0,
            windDirection: current.wind_direction_10m,
            code: current.weather_code ?? 0,
            isDay: (current.is_day ?? 1) == 1
        )

        var hourly: [WeatherSnapshot.HourSlot] = []
        if let times = decoded.hourly?.time,
           let temps = decoded.hourly?.temperature_2m,
           let codes = decoded.hourly?.weather_code {
            let precip = decoded.hourly?.precipitation_probability ?? []
            let count = min(times.count, min(temps.count, codes.count))
            var startIndex = 0
            if let idx = times.firstIndex(where: { $0 >= time }), !time.isEmpty {
                startIndex = idx
            }
            var index = startIndex
            while index < count && hourly.count < 24 {
                hourly.append(
                    WeatherSnapshot.HourSlot(
                        time: times[index],
                        temperature: temps[index],
                        code: codes[index],
                        precipitation: index < precip.count ? precip[index] : 0
                    )
                )
                index += 1
            }
        }

        var daily: [WeatherSnapshot.DaySlot] = []
        if let days = decoded.daily?.time,
           let codes = decoded.daily?.weather_code,
           let highs = decoded.daily?.temperature_2m_max,
           let lows = decoded.daily?.temperature_2m_min {
            let precip = decoded.daily?.precipitation_probability_max ?? []
            let count = min(days.count, min(codes.count, min(highs.count, lows.count)))
            var index = 0
            while index < count {
                daily.append(
                    WeatherSnapshot.DaySlot(
                        day: days[index],
                        code: codes[index],
                        high: highs[index],
                        low: lows[index],
                        precipitation: index < precip.count ? precip[index] : 0
                    )
                )
                index += 1
            }
        }

        return WeatherSnapshot(
            timezone: decoded.timezone ?? "",
            current: currentSlot,
            hourly: hourly,
            daily: daily
        )
    }

    private struct AirResponse: Decodable {
        struct Current: Decodable {
            let us_aqi: Int?
            let pm2_5: Double?
        }

        let current: Current?
    }

    static func fetchAirQuality(latitude: Double, longitude: Double) async -> WeatherSnapshot.AirQuality? {
        var components = URLComponents(string: "https://air-quality-api.open-meteo.com/v1/air-quality")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current", value: "us_aqi,pm2_5"),
            URLQueryItem(name: "timezone", value: "auto")
        ]
        guard let url = components?.url else { return nil }

        guard let data = try? await HTTP.get(url, accept: "application/json", timeout: 8) else { return nil }
        guard let decoded = try? JSONDecoder().decode(AirResponse.self, from: data),
              let aqi = decoded.current?.us_aqi else {
            return nil
        }
        return WeatherSnapshot.AirQuality(aqi: aqi, pm25: decoded.current?.pm2_5)
    }

    static func geocode(query: String) async throws -> [GeocodeSuggestion] {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "name", value: query),
            URLQueryItem(name: "count", value: "8"),
            URLQueryItem(name: "language", value: "zh"),
            URLQueryItem(name: "format", value: "json")
        ]

        guard let url = components?.url else { throw WeatherError.badURL }

        let data = try await HTTP.get(url, accept: "application/json", timeout: 20)

        let decoded = try JSONDecoder().decode(GeocodeResponse.self, from: data)
        let hits = decoded.results ?? []
        if hits.isEmpty { throw WeatherError.noResult }

        return hits.compactMap { hit in
            guard let name = hit.name, let latitude = hit.latitude, let longitude = hit.longitude else {
                return nil
            }
            let place = Place(name: name, latitude: latitude, longitude: longitude)
            let subtitle = [hit.admin1, hit.country].compactMap { $0 }.joined(separator: " · ")
            return GeocodeSuggestion(place: place, subtitle: subtitle)
        }
    }
}

@MainActor
@Observable
final class WeatherViewModel {
    var snapshot: WeatherSnapshot?
    var placeName: String = ""
    var isLoading = true
    var errorMessage: String?
    var lastUpdated: Date?

    private var lastPlace: Place?

    func load(place: Place) async {
        guard place.isSet else {
            lastPlace = place
            snapshot = nil
            isLoading = false
            errorMessage = "还没设置城市，去设置里选一个常驻城市"
            return
        }
        lastPlace = place
        await load(latitude: place.latitude, longitude: place.longitude, placeName: place.name)
    }

    func load(latitude: Double, longitude: Double, placeName: String) async {
        // 记住这次的坐标，刷新按钮才会刷新当前显示的这份数据（比如定位结果）
        lastPlace = Place(name: placeName, latitude: latitude, longitude: longitude)

        // CI 截图用：`-mockWeather` 时不发请求，直接给一份固定数据
        if Self.usesMockData {
            snapshot = Self.mockSnapshot
            self.placeName = placeName
            isLoading = false
            return
        }

        let key = "weather.\(latitude),\(longitude)"
        if snapshot == nil, let cached = FeedCache.load(WeatherSnapshot.self, key: key) {
            snapshot = cached.value
            lastUpdated = cached.savedAt
        }

        isLoading = snapshot == nil
        errorMessage = nil

        do {
            let fetched = try await WeatherService.fetchMain(latitude: latitude, longitude: longitude)
            snapshot = fetched
            self.placeName = placeName
            isLoading = false
            lastUpdated = Date()
            FeedCache.save(fetched, key: key)

            // 空气质量单独补一次：慢或失败都不该拖住整张卡
            if let air = await WeatherService.fetchAirQuality(latitude: latitude, longitude: longitude) {
                snapshot?.airQuality = air
            }
        } catch {
            errorMessage = FriendlyError.text(error)
            isLoading = false
        }
    }

    func refresh() async {
        if let lastPlace {
            await load(place: lastPlace)
        }
    }

    private static var usesMockData: Bool {
        ProcessInfo.processInfo.arguments.contains("-mockWeather")
    }

    private static var mockSnapshot: WeatherSnapshot {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        let codes = [0, 2, 3, 61, 1]
        let highs = [18.0, 19.0, 16.0, 14.0, 21.0]
        let lows = [9.0, 8.0, 6.0, 2.0, 8.0]
        let days: [WeatherSnapshot.DaySlot] = (0..<5).map { offset in
            let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
            return WeatherSnapshot.DaySlot(
                day: formatter.string(from: date),
                code: codes[offset],
                high: highs[offset],
                low: lows[offset],
                precipitation: 0
            )
        }

        return WeatherSnapshot(
            timezone: "Asia/Shanghai",
            current: WeatherSnapshot.Current(
                time: "",
                temperature: 17,
                apparent: 15,
                humidity: 51,
                wind: 12,
                windDirection: 135,
                code: 0,
                isDay: true
            ),
            hourly: [],
            daily: days,
            airQuality: WeatherSnapshot.AirQuality(aqi: 152, pm25: 31)
        )
    }
}