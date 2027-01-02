import Foundation

// MARK: - 用户看得懂的错误文案
//
// 全站对外文案的唯一出口：不直出工程话（「模型返回 400：…」「录音启动失败：…」），
// 而是按错误类型给一句人话 + 一个对得上的动作：
// 权限 → 去设置 / 网络超时 → 重试 / 服务端或配额 → 稍后再试。
// 纯值类型 + 纯函数，单测可以直接断言。

/// 错误之后用户能做的下一步动作。
enum UserFacingRecovery: String, Equatable {
    /// 权限类：去系统设置里打开
    case openSettings
    /// 网络 / 临时失败：再试一次
    case retry
    /// 服务端或配额：等会儿再来
    case wait
    /// 密钥类：去设置里填 / 换
    case configureKey
    /// 没有额外动作
    case none

    var actionTitle: String? {
        switch self {
        case .openSettings: return "去系统设置"
        case .retry: return "再试一次"
        case .wait: return "好，等会儿"
        case .configureKey: return "去设置看看"
        case .none: return nil
        }
    }
}

struct UserFacingMessage: Equatable {
    var text: String
    var recovery: UserFacingRecovery

    var actionTitle: String? { recovery.actionTitle }
}

enum UserFacingCopy {
    // MARK: - 网络

    static func timeout() -> UserFacingMessage {
        UserFacingMessage(text: "网有点慢，我这边没等到回应。", recovery: .retry)
    }

    static func offline() -> UserFacingMessage {
        UserFacingMessage(text: "现在好像连不上网，等有网了我再来。", recovery: .retry)
    }

    static func connectionFailed() -> UserFacingMessage {
        UserFacingMessage(text: "刚才没连上，再试一次？", recovery: .retry)
    }

    static func network(_ error: Error) -> UserFacingMessage {
        guard let urlError = error as? URLError else { return connectionFailed() }
        switch urlError.code {
        case .timedOut: return timeout()
        case .notConnectedToInternet, .networkConnectionLost: return offline()
        case .cancelled: return UserFacingMessage(text: "这次先停下了。", recovery: .none)
        default: return connectionFailed()
        }
    }

    // MARK: - 模型

    static func missingKey() -> UserFacingMessage {
        UserFacingMessage(text: "还没有填密钥，填好就能聊。", recovery: .configureKey)
    }

    static func emptyReply() -> UserFacingMessage {
        UserFacingMessage(text: "我这次没想出内容，再问一次？", recovery: .retry)
    }

    static func tooManySteps() -> UserFacingMessage {
        UserFacingMessage(text: "我绕了远路，换个说法再试试。", recovery: .retry)
    }

    /// 按 HTTP 状态码分流：密钥 / 请求 / 配额 / 服务端各自给一句人话。
    static func ai(status: Int?) -> UserFacingMessage {
        guard let status else {
            return UserFacingMessage(text: "刚才没接上，再试一次？", recovery: .retry)
        }
        switch status {
        case 400, 422:
            return UserFacingMessage(text: "这句话我这边没接住，换个说法再问我一次。", recovery: .retry)
        case 401, 403:
            return UserFacingMessage(text: "我这边验证没过，可能是密钥过期了。", recovery: .configureKey)
        case 404:
            return UserFacingMessage(text: "这个接口地址好像不对，去设置里看一眼。", recovery: .configureKey)
        case 408, 504:
            return timeout()
        case 429:
            return UserFacingMessage(text: "现在问的人有点多，缓一会儿再问我。", recovery: .wait)
        case 500...599:
            return UserFacingMessage(text: "我这边刚打了个嗝，过一会儿再试。", recovery: .wait)
        default:
            return UserFacingMessage(text: "这次没答上来，过一会儿再问我一次。", recovery: .retry)
        }
    }

    static func ai(_ error: Error) -> UserFacingMessage {
        if let urlError = error as? URLError {
            return network(urlError)
        }
        if let deepSeek = error as? DeepSeekError {
            switch deepSeek {
            case .missingKey: return missingKey()
            case .unauthorized: return ai(status: 401)
            case .badResponse(let code, _): return ai(status: code)
            case .emptyReply: return emptyReply()
            case .toolLoopExceeded: return tooManySteps()
            }
        }
        return ai(status: nil)
    }

    // MARK: - 语音

    static func speechPermission() -> UserFacingMessage {
        UserFacingMessage(
            text: "还没拿到麦克风或语音识别的权限，去系统设置里打开就能说话。",
            recovery: .openSettings
        )
    }

    static func speechUnavailable() -> UserFacingMessage {
        UserFacingMessage(text: "语音识别这会儿不可用，等一下再按住说话。", recovery: .wait)
    }

    static func speechFailure(_ error: Error?) -> UserFacingMessage {
        guard let error else {
            return UserFacingMessage(text: "录音没起来，再按一次试试。", recovery: .retry)
        }
        if let urlError = error as? URLError, urlError.code == .timedOut {
            return timeout()
        }
        return UserFacingMessage(text: "录音没起来，再按一次试试。", recovery: .retry)
    }
}

// MARK: - 品牌称呼

/// 主人真机反馈：旧称呼两个字有点多，全系统统一叫「鲸」。
/// 这里收口最容易被改坏的一组固定短文案，单测据此防回归。
enum Brand {
    static let name = "鲸"

    /// 通知 / Siri / Dock / 设置等固定短文案（长句在各自工厂里）。
    static let coreCopy: [String] = [
        "问鲸",
        "鲸今天什么安排",
        "用鲸记一句",
        "和鲸通话",
        "鲸 · 定时任务",
        "鲸此刻",
        "点开鲸同步今天",
        "鲸记得什么",
        "鲸眼里的你",
        "鲸的性格"
    ]
}
