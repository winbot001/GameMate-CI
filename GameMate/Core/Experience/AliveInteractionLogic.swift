import Foundation

/// 下拉刷新：橡皮筋阻尼 0.55，过阈值只震一次。
enum AlivePullLogic {
    static func visualOffset(_ translation: CGFloat) -> CGFloat {
        max(0, translation * GMotion.pullDamping)
    }

    static func reachedThreshold(_ offset: CGFloat) -> Bool {
        offset >= GMotion.pullThreshold
    }
}

/// 删除时间线：0.25s 揉皱 → 0.1s 消失 → 收据 4 秒可撤销。
enum AliveDeleteTimeline {
    static let totalDuration: TimeInterval = GMotion.crumpleDuration + GMotion.vanishDuration

    static func rotation(for progress: CGFloat) -> Double {
        GMotion.crumpleRotation * Double(max(0, min(progress, 1)))
    }
}