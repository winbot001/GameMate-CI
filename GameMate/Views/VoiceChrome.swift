import SwiftUI

/// 语音类弹窗共用的一套颜色和控件，保证实时通话、普通通话、语音输入看起来一致。
struct VoicePalette {
    let isDark: Bool
    private let scheme: ColorScheme

    init(_ scheme: ColorScheme) {
        self.scheme = scheme
        isDark = scheme == .dark
    }

    var primary: Color { GlassSoft.text }
    /// 次级文字直接取 token（#66706A / #9AA8A0），不再用主字 55% 透明，
    /// 避免浅色下掉到 4.5:1 以下。
    var secondary: Color { GlassSoft.text2Color(scheme) }
    var faint: Color { primary.opacity(0.30) }
    var glass: Color { GlassSoft.voiceGlassColor(scheme) }
    var stroke: Color { GlassSoft.voiceStrokeColor(scheme) }
    var base: Color { GlassSoft.base }
}

/// 深色是黑底彩色光晕，浅色是冷白底淡紫淡青。
struct VoiceAuraBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = VoicePalette(scheme)
        ZStack {
            palette.base
            RadialGradient(
                colors: [
                    GlassSoft.deepBlue.opacity(palette.isDark ? 0.70 : 0.20),
                    .clear
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 520
            )
            RadialGradient(
                colors: [
                    GlassSoft.accent2.opacity(palette.isDark ? 0.65 : 0.18),
                    .clear
                ],
                center: .bottomTrailing,
                startRadius: 0,
                endRadius: 480
            )
        }
        .ignoresSafeArea()
    }
}

struct VoiceTopBar: View {
    let title: String
    let subtitle: String
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = VoicePalette(scheme)
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.gmPageTitle)
                    .foregroundStyle(palette.primary)
                Text(subtitle)
                    .font(.gmCompactControl)
                    .foregroundStyle(palette.secondary)
            }

            Spacer()

            Button(action: onClose) {
                Image(systemName: "chevron.down")
                    .font(.gmIcon(15, weight: .semibold))
                    .foregroundStyle(palette.primary.opacity(0.8))
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(palette.glass))
                    .overlay(Circle().strokeBorder(palette.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起并结束")
        }
    }
}

struct VoiceCircleControl: View {
    let icon: String
    let title: String
    var size: CGFloat = 54
    var fill: Color?
    var iconColor: Color?
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = VoicePalette(scheme)
        VStack(spacing: 7) {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.gmIcon(size > 58 ? 22 : 20, weight: .semibold))
                    .foregroundStyle(iconColor ?? palette.primary)
                    .frame(width: size, height: size)
                    .background(Circle().fill(fill ?? palette.glass))
                    .overlay(
                        Circle().strokeBorder(
                            fill == nil ? palette.stroke : .clear,
                            lineWidth: 1
                        )
                    )
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.gmMeta)
                .foregroundStyle(palette.secondary)
        }
    }
}
