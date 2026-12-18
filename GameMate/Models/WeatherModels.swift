import Foundation

struct WeatherSnapshot: Codable {
    struct AirQuality: Codable {
        let aqi: Int
        let pm25: Double?

        var level: String {
            switch aqi {
            case ..<51: return "优"
            case 51...100: return "良"
            case 101...150: return "轻度污染"
            case 151...200: return "中度污染"
            case 201...300: return "重度污染"
            default: return "严重污染"
            }
        }

        var shortLevel: String {
            switch aqi {
            case ..<51: return "优"
            case 51...100: return "良"
            case 101...150: return "轻度"
            case 151...200: return "中度"
            case 201...300: return "重度"
            default: return "严重"
            }
        }
    }

    struct Current: Codable {
        let time: String
        let temperature: Double
        let apparent: Double
        let humidity: Double
        let wind: Double
        let windDirection: Double?
        let code: Int
        let isDay: Bool
    }

    struct HourSlot: Identifiable, Codable {
        let time: String
        let temperature: Double
        let code: Int
        let precipitation: Double
        var id: String { time }
    }

    struct DaySlot: Identifiable, Codable {
        let day: String
        let code: Int
        let high: Double
        let low: Double
        let precipitation: Double
        var id: String { day }
    }

    let timezone: String
    let current: Current
    let hourly: [HourSlot]
    let daily: [DaySlot]
    var airQuality: AirQuality? = nil
}

enum WeatherCode {
    static func describe(_ code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1: return "晴间少云"
        case 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "有雾"
        case 51, 53, 55: return "毛毛雨"
        case 56, 57: return "冻雨"
        case 61: return "小雨"
        case 63: return "中雨"
        case 65: return "大雨"
        case 66, 67: return "冻雨"
        case 71: return "小雪"
        case 73: return "中雪"
        case 75: return "大雪"
        case 77: return "雪粒"
        case 80, 81: return "阵雨"
        case 82: return "强阵雨"
        case 85, 86: return "阵雪"
        case 95: return "雷阵雨"
        case 96, 99: return "雷暴冰雹"
        default: return "未知天气"
        }
    }

    static func symbol(_ code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1: return isDay ? "sun.min.fill" : "moon.fill"
        case 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67: return "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 80, 81, 82: return "cloud.heavyrain.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

enum WindScale {
    private static let directions = ["北风", "东北风", "东风", "东南风", "南风", "西南风", "西风", "西北风"]

    /// 风向角表示风的来向，0°/360° 为北风
    static func direction(_ degrees: Double) -> String {
        let normalized = ((degrees.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
        let index = Int(((normalized + 22.5) / 45).rounded(.down)) % 8
        return directions[index]
    }

    /// 蒲福风级，入参为 km/h
    static func force(_ speedKmh: Double) -> Int {
        let metersPerSecond = speedKmh / 3.6
        let thresholds: [Double] = [0.3, 1.6, 3.4, 5.5, 8.0, 10.8, 13.9, 17.2, 20.8, 24.5, 28.5, 32.7]
        var level = 0
        for (index, threshold) in thresholds.enumerated() where metersPerSecond >= threshold {
            level = index + 1
        }
        return level
    }
}