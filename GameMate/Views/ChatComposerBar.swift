import SwiftUI

/// 鲸页底部输入栏：语音按钮 → 圆角输入框「发消息…」→ 有内容时绿色「发送」/ 无内容时「＋」；
/// 生成中右侧显示停止。整体直接贴在底部导航条上，不再套一层玻璃胶囊。
struct ChatComposerBar: View {
    @Bindable var draft: ChatDraft
    @Binding var focused: Bool
    let hasKey: Bool
    let cloudChatAvailable: Bool
    let busy: Bool
    let openTools: () -> Void
    let dictate: () -> Void
    let send: () -> Void
    let stop: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var height: CGFloat = 40

    /// 发送可用性的唯一真源：在输入栏叶子视图内求值，
    /// 避免 AssistantView.body 为了算 canSend 订阅 draft.text 导致每敲一字重算整页消息列表。
    static func canSend(
        draft: ChatDraft,
        hasKey: Bool,
        cloudChatAvailable: Bool,
        busy: Bool
    ) -> Bool {
        let attachments = draft.attachments
        let local = !busy && !hasKey && !cloudChatAvailable && attachments.isEmpty &&
            draft.quote == nil && (WorkIntentParser.command(draft.text) != nil ||
                                   WorkIntentParser.progressQuery(draft.text))
        return (hasKey || (cloudChatAvailable && attachments.isEmpty) || local)
            && !attachments.isProcessing
            && !busy
            && (!draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !attachments.readyItems.isEmpty)
    }

    private var hasDraftContent: Bool {
        !draft.text.isEmpty || !draft.attachments.isEmpty || draft.attachments.isProcessing
    }

    var body: some View {
        let p = Mist.palette(scheme)
        let canSend = Self.canSend(
            draft: draft,
            hasKey: hasKey,
            cloudChatAvailable: cloudChatAvailable,
            busy: busy
        )
        HStack(alignment: .bottom, spacing: 7) {
            Button(action: dictate) {
                Image(systemName: "waveform")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(p.textPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("语音提问")

            ZStack(alignment: .topLeading) {
                if draft.text.isEmpty {
                    Text("发消息…")
                        .foregroundStyle(p.textSecondary.opacity(0.85))
                        .font(MistType.sans(15.5, weight: .regular, relativeTo: .body))
                        .lineLimit(1)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                GrowingTextView(text: $draft.text, isFocused: $focused, height: $height,
                                minHeight: 40, onSubmit: send)
                    .frame(height: height)
                    .accessibilityLabel("输入消息")
            }
            .padding(.horizontal, 11)
            .frame(minHeight: 40)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(p.panelOpaque)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(p.rim, lineWidth: 1)
            )

            if busy {
                InputIconButton(systemName: "stop.fill", filled: true, action: stop)
                    .accessibilityLabel("停止生成")
            } else if hasDraftContent {
                Button(action: send) {
                    Text("发送")
                        .font(MistType.sans(14, weight: .semibold, relativeTo: .subheadline))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .frame(minWidth: 52, minHeight: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(MistChatBubbleSpec.sendFill(scheme))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .opacity(canSend ? 1 : 0.45)
                .padding(.bottom, 2)
                .accessibilityLabel("发送")
            } else {
                Button(action: openTools) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 25, weight: .regular))
                        .foregroundStyle(p.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加附件或技能")
            }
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
