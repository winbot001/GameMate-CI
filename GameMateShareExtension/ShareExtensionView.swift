import SwiftUI
import UIKit

/// 分享扩展的弹窗：苔原绿、圆润、明暗跟随系统。
///
/// 只用系统语义色 + 苔原绿强调色，不复用主 App 的主题文件
/// （扩展是独立 target，不把整个界面层拖进来）。
struct ShareExtensionView: View {
    @Bindable var model: ShareExtensionModel
    /// 点按钮 → 交给控制器去 `open` 那个 `gamemate://` 链接
    let onAction: (ShareAction) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

            content
                .padding(.horizontal, 20)

            if let note = model.fallbackNote {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(SharePalette.warning)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
            }

            actionGrid
                .padding(.horizontal, 20)
                .padding(.top, 16)

            cancelButton
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(SharePalette.background.ignoresSafeArea())
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(SharePalette.accentSoft)
                    .frame(width: 34, height: 34)
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SharePalette.accentText)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("分享给鲸")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(SharePalette.textPrimary)
                Text("挑一个动作，剩下的交给它")
                    .font(.system(size: 11))
                    .foregroundStyle(SharePalette.textSecondary)
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - 内容摘要

    private var content: some View {
        Group {
            switch model.phase {
            case .reading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读分享内容…")
                        .font(.system(size: 13))
                        .foregroundStyle(SharePalette.textSecondary)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cardBackground)

            case .ready, .submitted:
                HStack(alignment: .top, spacing: 12) {
                    if let image = model.previewImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.headline)
                            .font(.system(size: 13))
                            .foregroundStyle(SharePalette.textPrimary)
                            .lineLimit(4)
                            .multilineTextAlignment(.leading)

                        if !model.detail.isEmpty {
                            Text(model.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(SharePalette.textTertiary)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cardBackground)

            case .empty:
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.headline)
                        .font(.system(size: 13))
                        .foregroundStyle(SharePalette.textPrimary)
                    Text(model.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(SharePalette.textTertiary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cardBackground)
            }
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(SharePalette.card)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(SharePalette.stroke, lineWidth: 0.5)
            )
    }

    // MARK: - 四个快捷动作

    private var actionGrid: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                actionButton(.summarize)
                actionButton(.readRepo)
            }
            HStack(spacing: 10) {
                actionButton(.makeTodos)
                actionButton(.chat)
            }
            // Phase 3：本地动作，不发给模型，直接把这份内容收进本机资料库。
            // 纯图片没有可索引的文字，所以这种情况下不做成按钮。
            if model.hasIndexableText {
                actionButton(.keepInLibrary)
            }
        }
    }

    private func actionButton(_ action: ShareAction) -> some View {
        let emphasized = action == .readRepo && model.isGitHubRepo
        return Button {
            onAction(action)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: action.symbol)
                    .font(.system(size: 14, weight: .semibold))
                Text(action.title)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(emphasized ? SharePalette.onAccent : SharePalette.textPrimary)
            .padding(.horizontal, 14)
            // 热区 ≥ 44pt
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(emphasized ? AnyShapeStyle(SharePalette.accent) : AnyShapeStyle(SharePalette.card))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(
                        emphasized ? SharePalette.accent : SharePalette.stroke,
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.phase != .ready)
        .opacity(model.phase == .ready ? 1 : 0.5)
        .accessibilityLabel(action.title)
    }

    // MARK: - 取消

    private var cancelButton: some View {
        Button(action: onCancel) {
            Text("取消")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(SharePalette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("取消分享")
    }
}

/// 扩展里的苔原绿 token：值取自主 App 的 `Tundra` 调色板，
/// 明暗跟随系统由动态 `UIColor` 处理，不依赖视图层的 colorScheme。
enum SharePalette {
    static let accent = dynamic(light: 0x3C7D5E, dark: 0x5FB48C)
    static let accentText = dynamic(light: 0x2E6B4E, dark: 0x8FD3B2)
    static let accentSoft = dynamicAlpha(light: 0x3C7D5E, lightAlpha: 0.14, dark: 0x5FB48C, darkAlpha: 0.20)
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x0F1A14)

    static let background = dynamic(light: 0xF2F4F1, dark: 0x121614)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x1D2420)
    static let stroke = dynamicAlpha(light: 0x1A1F1B, lightAlpha: 0.10, dark: 0xECF1ED, darkAlpha: 0.12)
    static let textPrimary = dynamic(light: 0x1A1F1B, dark: 0xECF1ED)
    static let textSecondary = dynamic(light: 0x66706A, dark: 0x9AA8A0)
    static let textTertiary = dynamic(light: 0x616B65, dark: 0x8C9A92)
    static let warning = dynamic(light: 0x8A5200, dark: 0xF0B45A)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }

    private static func dynamicAlpha(
        light: UInt32,
        lightAlpha: Double,
        dark: UInt32,
        darkAlpha: Double
    ) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark, alpha: darkAlpha)
                : UIColor(hex: light, alpha: lightAlpha)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: CGFloat(alpha)
        )
    }
}