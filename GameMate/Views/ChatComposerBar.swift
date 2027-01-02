import SwiftUI

/// 语音速记、附件、可伸缩的输入栏与蓝色发送按钮。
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

    var body: some View {
        let canSend = Self.canSend(
            draft: draft,
            hasKey: hasKey,
            cloudChatAvailable: cloudChatAvailable,
            busy: busy
        )
        HStack(alignment: .bottom, spacing: 2) {
            Button(action: dictate) {
                Image(systemName: "waveform")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("语音速记")

            ZStack(alignment: .topLeading) {
                if draft.text.isEmpty {
                    Text("发消息，或安排待办…")
                        .foregroundStyle(.secondary)
                        .font(MistType.sans(15.5, weight: .regular, relativeTo: .body))
                        .lineLimit(1)
                        .padding(.top, 9)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                GrowingTextView(text: $draft.text, isFocused: $focused, height: $height,
                                minHeight: 40, onSubmit: send)
                    .frame(height: height)
                    .accessibilityLabel("输入消息")
            }
            .padding(.leading, 14)
            .padding(.trailing, 44)
            .frame(minHeight: 44)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color(uiColor: .separator), lineWidth: 0.5))
            .overlay(alignment: .bottomTrailing) {
                Button(action: openTools) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加附件或技能")
            }

            if busy {
                InputIconButton(systemName: "stop.fill", filled: true, action: stop)
                    .accessibilityLabel("停止生成")
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(canSend ? Color.white : Color.secondary)
                        .frame(width: 36, height: 36)
                        .background(canSend ? MistChatBubbleSpec.sendFill(scheme) : Color(uiColor: .tertiarySystemFill), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("发送")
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
