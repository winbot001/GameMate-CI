import SwiftUI

/// 页面头部的圆形图标按钮：macOS 风格 34pt 圆形、细描边、线性符号，热区仍补到 44pt。
struct HeaderIconButton: View {
    let systemName: String
    var isEnabled: Bool = true
    /// 有些符号（比如 wave.3.right.circle）画稿留白多，按 20pt 会显得很小
    var iconSize: CGFloat = 17
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.gmIcon(iconSize, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isEnabled ? Theme.textPrimary : Theme.tertiaryText)
                .frame(width: 34, height: 34)
                .background {
                    Circle()
                        .fill(GlassSoft.surfaceColor(scheme))
                        .overlay {
                            Circle().strokeBorder(GlassSoft.lineColor(scheme), lineWidth: GlassSoft.hairline)
                        }
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressableCardStyle())
        .disabled(!isEnabled)
    }
}

/// 雾光顶栏主操作：34pt 强调色圆 + 44pt 热区，用于「鲸」页实时语音入口。
struct MistCallHeaderButton: View {
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Mist.palette(scheme)
        Button(action: action) {
            Image(systemName: "phone.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.onAccent)
                .frame(width: 34, height: 34)
                .background(Circle().fill(palette.accent))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityLabel("实时语音")
    }
}

/// 输入框内的小图标按钮（发送、麦克风这类），macOS 圆形实心蓝 / 透明描边两种形态。
struct InputIconButton: View {
    let systemName: String
    var isEnabled: Bool = true
    var filled: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.gmIcon(16, weight: .semibold))
                .foregroundStyle(filled ? Theme.onAccent : Theme.accentText)
                .frame(width: 34, height: 34)
                .background {
                    if filled {
                        Circle().fill(Theme.accent)
                    } else {
                        Circle()
                            .fill(GlassSoft.surface2Color(scheme))
                            .overlay {
                                Circle().strokeBorder(GlassSoft.lineColor(scheme), lineWidth: GlassSoft.hairline)
                            }
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressableCardStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
    }
}
