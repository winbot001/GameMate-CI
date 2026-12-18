import SwiftUI
import UIKit

// MARK: - 微信式对话气泡与顶栏/输入栏规格
//
// 依据已确认的预览 `GameMate-Mist-WeChat-Chat-20261217.html`：
// 鲸气泡零挂件；长按/点按只保留「复制」「朗读」；其余颜色与尺寸集中在这里，便于单测。

/// 气泡菜单的两个动作（预览 `bubble-menu` 由 6 项收为 2 项）。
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

/// 雾光 · 对话页气泡 / 导航条 / 发送按钮色值（浅色、深色两套）。
enum MistChatBubbleSpec {
    // 我（右）：微信绿
    static let userFillLight: UInt32 = 0x95EC69
    static let userFillDark: UInt32 = 0x2F9164
    static let userTextLight: UInt32 = 0x11210D
    static let userTextDark: UInt32 = 0xF1FFF7

    // 鲸（左）：白底 / 深蓝底
    static let assistantFillLight: UInt32 = 0xFFFFFF
    static let assistantFillDark: UInt32 = 0x1B2E40
    static let assistantTextLight: UInt32 = 0x132B3A
    static let assistantTextDark: UInt32 = 0xF1F7FB
    static let assistantBorderDark: UInt32 = 0xEFFAFF

    // 导航条（顶栏 / 输入栏）
    static let navFillLight: UInt32 = 0xF3FAFE
    static let navFillDark: UInt32 = 0x0F2132

    // 发送按钮
    static let sendFillLight: UInt32 = 0x07C160
    static let sendFillDark: UInt32 = 0x3FC286

    static let avatarSize: CGFloat = 34
    static let bubbleCorner: CGFloat = 18
    static let bubbleTailCorner: CGFloat = 6
    static let bubbleFontBase: CGFloat = 15.5
    /// 15.5pt × 1.6 行高 ≈ 24.8pt，系统默认行高约 18.5pt，补 6pt 行距
    static let bubbleLineSpacingBase: CGFloat = 6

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
            bottomTrailingRadius: bubbleCorner,
            topTrailingRadius: bubbleTailCorner,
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
