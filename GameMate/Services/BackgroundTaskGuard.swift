import Foundation
import UIKit

/// 后台保活句柄。用 Int 而不是 `UIBackgroundTaskIdentifier`，纯逻辑单测不需要 UIKit。
typealias BackgroundTaskToken = Int

/// 可注入的调度器：生产实现调 `UIApplication`，单测用假实现统计 begin / end。
protocol BackgroundTaskScheduling: AnyObject {
    /// 申请一段后台执行时间；返回 0 表示系统没给（等同无效）
    func begin(name: String, expiration: @escaping () -> Void) -> BackgroundTaskToken
    func end(_ token: BackgroundTaskToken)
}

/// 真机 / 模拟器实现。`UIApplication` 是主线程 API，这里用
/// `MainActor.assumeIsolated` 明确「调用方一定在主线程」——业务侧本来就都在
/// `@MainActor` 的 AssistantViewModel 里，到期回调也已经被弹回主线程。
final class UIApplicationBackgroundTaskScheduler: BackgroundTaskScheduling {
    func begin(name: String, expiration: @escaping () -> Void) -> BackgroundTaskToken {
        var identifier: UIBackgroundTaskIdentifier = .invalid
        MainActor.assumeIsolated {
            identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
                // 系统即将挂起 App：弹回主线程再收尾，保证 end 的调用串行
                Task { @MainActor in
                    expiration()
                }
            }
        }
        return identifier == .invalid ? BackgroundTaskGuard.inactiveToken : identifier.rawValue
    }

    func end(_ token: BackgroundTaskToken) {
        guard token != BackgroundTaskGuard.inactiveToken else { return }
        MainActor.assumeIsolated {
            UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: token))
        }
    }
}

/// 流式生成期间的「切后台保活」。
///
/// 约束：**幂等**。正常结束、用户取消、报错、系统到期回调，任何一条路径
/// 重复调用 `finish()` 都只会 `endBackgroundTask` 一次，绝不泄漏任务 ID。
final class BackgroundTaskGuard {
    /// 0 与 `UIBackgroundTaskIdentifier.invalid` 一致
    static let inactiveToken: BackgroundTaskToken = 0

    private let scheduler: BackgroundTaskScheduling
    private let lock = NSLock()
    private var token: BackgroundTaskToken = BackgroundTaskGuard.inactiveToken

    init(scheduler: BackgroundTaskScheduling = UIApplicationBackgroundTaskScheduler()) {
        self.scheduler = scheduler
    }

    /// 当前是否真的拿到了一段后台时间
    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return token != Self.inactiveToken
    }

    /// 申请保活：已经开始过就保持原来的任务，不重复申请。
    func begin(name: String = "WhaleChatStream") {
        lock.lock()
        let alreadyActive = token != Self.inactiveToken
        lock.unlock()
        guard !alreadyActive else { return }

        let newToken = scheduler.begin(name: name) { [weak self] in
            self?.finish()
        }

        lock.lock()
        if token == Self.inactiveToken {
            token = newToken
            lock.unlock()
        } else {
            // 极短窗口内并发 begin 了一次：多出来的这一段立刻还回去
            lock.unlock()
            if newToken != Self.inactiveToken {
                scheduler.end(newToken)
            }
        }
    }

    /// 结束保活：重复调用安全，token 拿回后立即置回无效。
    func finish() {
        lock.lock()
        let current = token
        token = Self.inactiveToken
        lock.unlock()

        guard current != Self.inactiveToken else { return }
        scheduler.end(current)
    }
}