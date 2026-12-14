import Foundation

enum FriendlyError {
    static func text(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return "网络超时，请稍后重试"
            case .notConnectedToInternet:
                return "当前没有网络连接"
            case .cannotFindHost, .cannotConnectToHost:
                return "连接不上服务器"
            case .networkConnectionLost:
                return "网络连接中断"
            default:
                return "网络请求失败"
            }
        }
        return error.localizedDescription
    }
}