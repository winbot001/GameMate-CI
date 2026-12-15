import SwiftUI

struct FootprintSummary: View {
    let completed: Int
    let remaining: Int
    let diaries: Int
    let actions: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 2 : 4)) {
                metric("待办", remaining)
                metric("已完成", completed)
                metric("日记", diaries)
                metric("今日动作", actions)
            }
            if completed + remaining > 0 {
                ProgressView(value: Double(completed), total: Double(completed + remaining))
                    .tint(Theme.accent)
                    .accessibilityLabel("待办完成进度")
            }
        }
        .opaqueCard(corner: 20, padding: Space.m)
    }

    private func metric(_ title: String, _ value: Int) -> some View {
        VStack(spacing: 4) {
            Text(value, format: .number)
                .font(.system(.title2, design: .rounded, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.accentText)
            Text(title)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(String(value))
    }
}
