import Foundation
import CoreMotion

/// 只读一次今天步数，不启动常驻传感器。
/// 体验层需要真实步数，但不想把 CMPedometer 的实时监听挂成全局；权限未授时直接返回 nil。
enum AliveActivityReader {
    static func todaySteps(now: Date = Date(), calendar: Calendar = .current) async -> Int? {
        guard CMMotionActivityManager.authorizationStatus() == .authorized else { return nil }
        guard CMPedometer.isStepCountingAvailable() else { return nil }

        let start = calendar.startOfDay(for: now)
        let pedometer = CMPedometer()
        return await withCheckedContinuation { continuation in
            pedometer.queryPedometerData(from: start, to: now) { data, _ in
                continuation.resume(returning: data?.numberOfSteps.intValue)
            }
        }
    }

    /// 只查一次今天的跑步 / 骑行时长，用来喂「一周 5 天有运动」和足迹数字。
    static func todayWorkoutSeconds(now: Date = Date(), calendar: Calendar = .current) async -> TimeInterval? {
        guard CMMotionActivityManager.authorizationStatus() == .authorized else { return nil }
        guard CMMotionActivityManager.isActivityAvailable() else { return nil }

        let start = calendar.startOfDay(for: now)
        let manager = CMMotionActivityManager()
        return await withCheckedContinuation { continuation in
            manager.queryActivityStarting(from: start, to: now, to: .main) { activities, _ in
                guard let activities, !activities.isEmpty else {
                    continuation.resume(returning: 0)
                    return
                }
                let sorted = activities.sorted { $0.startDate < $1.startDate }
                var total: TimeInterval = 0
                for (index, activity) in sorted.enumerated() {
                    let end = index + 1 < sorted.count ? sorted[index + 1].startDate : now
                    guard end > activity.startDate else { continue }
                    let seconds = min(end.timeIntervalSince(activity.startDate), 2 * 3600)
                    if activity.running || activity.cycling {
                        total += seconds
                    }
                }
                continuation.resume(returning: min(total, 6 * 3600))
            }
        }
    }
}