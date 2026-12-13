import SwiftUI

/// 天气图标的统一色：今日卡和天气详情共用，避免同一个天气在不同页面变颜色
extension WeatherCode {
    static func tint(_ code: Int) -> Color {
        switch code {
        case 0, 1: return Theme.orange
        case 2: return Theme.accentText
        case 3: return Theme.deepBlue
        case 45, 48: return Theme.slate
        case 51...67, 80...82: return Theme.accentText
        case 71...77, 85, 86: return Theme.accentAlt
        case 95...99: return Theme.deepBlue
        default: return Theme.secondaryText
        }
    }
}