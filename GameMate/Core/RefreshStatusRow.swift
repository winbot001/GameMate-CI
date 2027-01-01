import SwiftUI

/// 下拉刷新的页面内进度反馈：0.5 秒内出现，刷新结束随 `isRefreshing` 收起。
struct RefreshStatusRow: View {
    var label: String

    var body: some View {
        HStack(spacing: Space.s) {
            ProgressView()
                .controlSize(.small)
                .tint(Theme.accentAlt)

            Text(label)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 8)
        .background(Capsule().fill(Theme.accentSoft))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }
}