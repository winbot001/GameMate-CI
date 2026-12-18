import SwiftUI

/// 助手的头像：用 App 图标那张鲸，和桌面上的图标是同一个形象
struct AssistantAvatar: View {
    var size: CGFloat = 34

    var body: some View {
        Image("AssistantAvatar")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}
