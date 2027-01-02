import AudioToolbox
import UIKit

/// 勾掉一条待办时的反馈：成功震动 + 一声轻响
enum TodoFeedback {
    static func completed() {
        Haptics.success()
        AudioServicesPlaySystemSound(1057)
    }
}
