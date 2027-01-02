import SwiftUI
import UIKit

/// 输入框上方的两条轻量提示：刚复制的链接胶囊、单段引用卡。
///
/// 都要求 ≥44pt 热区，颜色使用系统语义色（`Theme`），明暗跟随系统。
struct ClipboardLinkCapsule: View {
    let title: String
    let onTap: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onTap) {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .font(.gmIcon(11, weight: .semibold))
                    Text(title)
                        .font(.gmCompactControl)
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.accentText)
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableCardStyle())
            .accessibilityLabel(title)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.gmIcon(10, weight: .bold))
                    .foregroundStyle(Theme.secondaryText)
                    // 热区 ≥ 44×44pt
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("不再提示这个链接")
        }
        .background(Capsule().fill(Theme.accentSoft))
        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.35), lineWidth: 0.5))
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}

/// 「针对这段追问」的引用卡：一段截断预览 + 44pt 取消
struct QuoteChip: View {
    let preview: String
    let onJump: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            Rectangle()
                .fill(Theme.accent)
                .frame(width: 3)
                .clipShape(Capsule())

            VStack(alignment: .leading, spacing: 2) {
                Text("回复鲸")
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.accentText)
                Text(preview)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onJump)
            .accessibilityAction(named: Text("定位原回答"), onJump)

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.gmIcon(10, weight: .bold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消引用")
        }
        .padding(.leading, Space.m)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surface2.opacity(0.8))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 0.5)
        )
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}