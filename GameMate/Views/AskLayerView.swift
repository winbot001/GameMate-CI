import SwiftUI
import UIKit

// MARK: - 全屏对话页
//
// 真机反馈：半屏弹窗在长回答时阅读和输入都很局促，统一改成全屏单页。
// 所有入口（Dock / 页面卡片 / gamemate://ask / Siri / 快捷动作）统一走 ConversationRouter.open，
// 由它拼好请求与上下文，再落到 AppRouter / 现有 AssistantViewModel；RootView 用同一个 fullScreenCover 呈现这里。

struct AskLayerView: View {
    @State private var router = AppRouter.shared

    var body: some View {
        AssistantView(compact: false, showsCloseButton: true, standalonePage: true, onClose: {
            router.closeAsk()
            hideKeyboard()
        })
        .background(AppBackground())
    }
}