import SwiftUI
import UIKit

// MARK: - 问鲸对话与气泡操作

enum ChatBubbleAction: String, CaseIterable, Identifiable {
    case copy = "复制"
    case read = "朗读"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .copy: return "doc.on.doc"
        case .read: return "waveform"
        }
    }
}

/// 与鲸 V5 消息页的浅色和深色外观保持一致。
enum MistChatBubbleSpec {
    static let userFillLight: UInt32 = 0x0073EC
    static let userFillDark: UInt32 = 0x006ADC
    static let userTextLight: UInt32 = 0xFFFFFF
    static let userTextDark: UInt32 = 0xFFFFFF
    static let assistantFillLight: UInt32 = 0xFFFFFF
    static let assistantFillDark: UInt32 = 0x1C1C1E
    static let assistantTextLight: UInt32 = 0x18191D
    static let assistantTextDark: UInt32 = 0xF5F5F7
    static let assistantBorderDark: UInt32 = 0xFFFFFF
    static let navFillLight: UInt32 = 0xF2F2F7
    static let navFillDark: UInt32 = 0x000000
    static let sendFillLight = userFillLight
    static let sendFillDark = userFillDark
    static let avatarSize: CGFloat = 23
    static let bubbleCorner: CGFloat = 18
    static let bubbleTailCorner: CGFloat = 5
    static let bubbleFontBase: CGFloat = 16
    static let bubbleLineSpacingBase: CGFloat = 5

    static func userFill(_ scheme: ColorScheme) -> Color {
        Mist.hex(scheme == .dark ? userFillDark : userFillLight)
    }

    static func userText(_ scheme: ColorScheme) -> Color {
        Mist.hex(scheme == .dark ? userTextDark : userTextLight)
    }

    static func assistantFill(_ scheme: ColorScheme) -> Color {
        Mist.hex(scheme == .dark ? assistantFillDark : assistantFillLight)
    }

    static func assistantText(_ scheme: ColorScheme) -> Color {
        Mist.hex(scheme == .dark ? assistantTextDark : assistantTextLight)
    }

    static func assistantBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Mist.hex(assistantBorderDark, alpha: 0.14)
            : Mist.hex(0xFFFFFF, alpha: 0.84)
    }

    static func navFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Mist.hex(navFillDark, alpha: 0.86) : Mist.hex(navFillLight, alpha: 0.82)
    }

    static func sendFill(_ scheme: ColorScheme) -> Color {
        Mist.hex(scheme == .dark ? sendFillDark : sendFillLight)
    }

    static func userBubbleShape() -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: bubbleCorner,
            bottomLeadingRadius: bubbleCorner,
            bottomTrailingRadius: bubbleTailCorner,
            topTrailingRadius: bubbleCorner,
            style: .continuous
        )
    }

    static func assistantBubbleShape() -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: bubbleTailCorner,
            bottomLeadingRadius: bubbleCorner,
            bottomTrailingRadius: bubbleCorner,
            topTrailingRadius: bubbleCorner,
            style: .continuous
        )
    }
}

/// 居中时间分隔规则：首条或与上一条间隔 ≥ 5 分钟（或跨天）才显示。
enum ChatTimelineRules {
    static let timeDividerGap: TimeInterval = 5 * 60

    static func shouldShowTimeDivider(
        previous: Date?,
        current: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard let previous else { return true }
        if !calendar.isDate(previous, inSameDayAs: current) { return true }
        return current.timeIntervalSince(previous) >= timeDividerGap
    }
}
