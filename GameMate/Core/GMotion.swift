import SwiftUI
import UIKit

/// 全站唯一的动效标尺。
///
/// 规则（任务书 3.0）：
/// - `instant` 120ms ease-out：颜色、透明度；
/// - `quick` 200ms spring(response 0.32, damping 0.86)：小范围位移、按压回弹；
/// - `standard` 280ms spring(0.40, 0.84)：卡片展开、收据出现；
/// - `large` 420ms spring(0.50, 0.90)：页面级切换、Dock 收缩；
/// - `page` 520ms cubic-bezier(0.4, 0, 0.2, 1)：仪式进出；
/// - `stagger` 18ms，最多 5 项；
/// - 回弹 damping 0.7 只用于成功时刻（收藏解锁、仪式收好、揭晓答案）。
///
/// View 里不要再写魔法时长；需要数值时一律从这里取，单测会守住这些常量。
enum GMotion {
    // MARK: - 时长 / 曲线

    /// 120ms ease-out：颜色、透明度
    static let instantDuration: TimeInterval = 0.12
    /// 200ms spring
    static let quickResponse: Double = 0.32
    static let quickDamping: Double = 0.86
    /// 280ms spring
    static let standardResponse: Double = 0.40
    static let standardDamping: Double = 0.84
    /// 420ms spring
    static let largeResponse: Double = 0.50
    static let largeDamping: Double = 0.90
    /// 520ms cubic-bezier(0.4, 0, 0.2, 1)
    static let pageDuration: TimeInterval = 0.52
    static let pageControlPoints: [Double] = [0.4, 0.0, 0.2, 1.0]

    /// 列表入场错峰：18ms 一步，最多 5 项
    static let staggerStep: TimeInterval = 0.018
    static let staggerLimit: Int = 5
    /// 成功时刻的回弹：只有收藏解锁、仪式收好、揭晓答案才用
    static let successDamping: Double = 0.70

    // MARK: - 手势参数

    /// 按住说话：按住 150ms 才进入对讲机态
    static let pressToTalkDelay: TimeInterval = 0.15
    /// 滑开 80pt 进入取消区
    static let voiceCancelZone: CGFloat = 80
    /// 越过取消点 130pt 才真的取消
    static let voiceCancelPoint: CGFloat = 130
    /// 下拉刷新橡皮筋阻尼
    static let pullDamping: CGFloat = 0.55
    /// 下拉刷新阈值（阻尼后的视觉位移）
    static let pullThreshold: CGFloat = 64
    /// 删除：0.25s 揉皱 + 0.1s 消失
    static let crumpleDuration: TimeInterval = 0.25
    static let vanishDuration: TimeInterval = 0.10
    static let crumpleScale: CGFloat = 0.96
    static let crumpleRotation: Double = 1.2
    /// 底部收据可撤销窗口（与 ActionReceipt 保持一致）
    static let receiptWindow: TimeInterval = 4
    /// 早晚仪式之前/之后，Dock 收缩到小点
    static let dockCollapseDuration: TimeInterval = 0.42

    // MARK: - Animation

    static var instant: Animation { .easeOut(duration: instantDuration) }
    static var quick: Animation {
        .spring(response: GMotionDebug.quickResponse, dampingFraction: GMotionDebug.quickDamping)
    }
    static var standard: Animation {
        .spring(response: GMotionDebug.standardResponse, dampingFraction: GMotionDebug.standardDamping)
    }
    static var large: Animation { .spring(response: largeResponse, dampingFraction: largeDamping) }
    static var page: Animation {
        .timingCurve(
            pageControlPoints[0],
            pageControlPoints[1],
            pageControlPoints[2],
            pageControlPoints[3],
            duration: pageDuration
        )
    }
    /// 成功专属回弹
    static var successBounce: Animation { .spring(response: 0.42, dampingFraction: successDamping) }

    /// 列表错峰延迟（最多 5 项，超出不再增加）
    static func staggerDelay(_ index: Int) -> TimeInterval {
        let clamped = min(max(index, 0), staggerLimit - 1)
        return Double(clamped) * staggerStep
    }

    /// 系统开启「减少动效」时返回 nil，调用方直接用静态终态。
    static func animation(_ base: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : base
    }

    /// 减少动效时不做任何过渡，直接落到终态。
    static func run(_ animation: Animation, reduceMotion: Bool, _ body: () -> Void) {
        guard !reduceMotion else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction, body)
            return
        }
        withAnimation(animation, body)
    }
}

/// 隐藏手感调试页的运行时参数。默认值就是 GMotion 的正式值；
/// 三指长按「我们」标题后可以临时改，用来现场调弹簧和触觉。
enum GMotionDebug {
    static let quickResponseKey = "gm.motion.debug.quickResponse"
    static let quickDampingKey = "gm.motion.debug.quickDamping"
    static let standardResponseKey = "gm.motion.debug.standardResponse"
    static let standardDampingKey = "gm.motion.debug.standardDamping"
    static let hapticIntensityKey = "gm.motion.debug.hapticIntensity"

    static let defaultQuickResponse = GMotion.quickResponse
    static let defaultQuickDamping = GMotion.quickDamping
    static let defaultStandardResponse = GMotion.standardResponse
    static let defaultStandardDamping = GMotion.standardDamping
    static let defaultHapticIntensity: Double = 1.0

    static var quickResponse: Double {
        stored(quickResponseKey) ?? defaultQuickResponse
    }

    static var quickDamping: Double {
        stored(quickDampingKey) ?? defaultQuickDamping
    }

    static var standardResponse: Double {
        stored(standardResponseKey) ?? defaultStandardResponse
    }

    static var standardDamping: Double {
        stored(standardDampingKey) ?? defaultStandardDamping
    }

    static var hapticIntensity: Double {
        min(max(stored(hapticIntensityKey) ?? defaultHapticIntensity, 0), 1)
    }

    static func reset() {
        let defaults = UserDefaults.standard
        for key in [
            quickResponseKey, quickDampingKey,
            standardResponseKey, standardDampingKey,
            hapticIntensityKey
        ] {
            defaults.removeObject(forKey: key)
        }
    }

    private static func stored(_ key: String) -> Double? {
        guard UserDefaults.standard.object(forKey: key) != nil else { return nil }
        return UserDefaults.standard.double(forKey: key)
    }
}

/// 分级触觉。
///
/// 使用约定：
/// - `selection`：分段切换、选中；
/// - `light`：滑过阈值、删掉一张卡；
/// - `soft`：收好、归档；
/// - `rigid`：拒绝、出错、拉不动。
///
/// 普通点击、滚动、文字输入不震。
enum GMHaptic {
    static func selection() {
        Haptics.selection()
    }

    static func light() {
        let intensity = CGFloat(GMotionDebug.hapticIntensity)
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: intensity)
    }

    static func soft() {
        let intensity = CGFloat(GMotionDebug.hapticIntensity)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: intensity)
    }

    static func rigid() {
        let intensity = CGFloat(GMotionDebug.hapticIntensity)
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: intensity)
    }

    /// 成功时刻：只允许收藏解锁、仪式收好、揭晓答案。
    static func success() {
        Haptics.success()
    }
}