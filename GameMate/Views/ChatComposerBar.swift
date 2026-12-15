import SwiftUI

struct ChatComposerBar: View {
    @Bindable var draft: ChatDraft
    @Binding var focused: Bool
    let configured: Bool
    let canSend: Bool
    let busy: Bool
    let openTools: () -> Void
    let dictate: () -> Void
    let configure: () -> Void
    let send: () -> Void
    let stop: () -> Void
    var standalone: Bool = false
    @State private var height: CGFloat = 44

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            InputIconButton(systemName: "plus", action: openTools)
                .accessibilityLabel("添加附件或技能")

            ZStack(alignment: .topLeading) {
                if draft.text.isEmpty {
                    Text("问鲸…")
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                GrowingTextView(text: $draft.text, isFocused: $focused, height: $height,
                                minHeight: 44, onSubmit: send)
                    .frame(height: height)
                    .accessibilityLabel("输入问题")
            }
            .padding(.horizontal, Space.s)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            if busy {
                InputIconButton(systemName: "stop.fill", filled: true, action: stop)
                    .accessibilityLabel("停止生成")
            } else if !configured {
                InputIconButton(systemName: "gearshape", action: configure)
                    .accessibilityLabel("配置助手")
            } else if !draft.text.isEmpty || !draft.attachments.isEmpty || draft.attachments.isProcessing {
                InputIconButton(systemName: "arrow.up", isEnabled: canSend, filled: true, action: send)
                    .accessibilityLabel("发送")
            } else {
                InputIconButton(systemName: "waveform", action: dictate)
                    .accessibilityLabel("语音提问")
            }
        }
        .padding(6)
        .modifier(ChatComposerChrome(standalone: standalone))
    }
}

private struct ChatComposerChrome: ViewModifier {
    let standalone: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if standalone {
            content
        } else {
            content.whaleGlass(radius: 26)
        }
    }
}

struct ChatRecoveryBar: View {
    let message: String
    let recovery: UserFacingRecovery
    let canRetry: Bool
    let configure: () -> Void
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: Space.s) {
            Text(message)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch recovery {
            case .configureKey:
                Button("去设置", action: configure)
            case .openSettings:
                Button("系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            case .retry where canRetry:
                Button("重试", action: retry)
            default:
                EmptyView()
            }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("关闭错误提示")
        }
        .tint(Theme.accentText)
        .padding(.leading, Space.m)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
    }
}
