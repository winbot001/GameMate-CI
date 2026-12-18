import SwiftUI
import UIKit

/// 雾光四页底栏：今天 / 鲸 / 足迹 / 探索。
/// 玻璃胶囊 + 四项均分，选中态用淡色内胶囊、强调色和字重共同标识。
struct CapsuleTabBar: View {
    @State private var router = AppRouter.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let p = Mist.palette(scheme)
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                segment(tab, palette: p)
            }
        }
        .padding(MistMetric.tabBarPadding)
        .mistGlass(Capsule(style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
    }

    private func segment(_ tab: AppTab, palette p: MistPalette) -> some View {
        let selected = router.activeTab == tab

        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                router.select(tab)
            }
            Haptics.selection()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: selected ? tab.selectedIcon : tab.icon)
                    .font(.system(size: 21, weight: selected ? .semibold : .medium))
                    .symbolRenderingMode(.hierarchical)
                if !typeSize.isAccessibilitySize {
                    Text(tab.title)
                        .font(MistType.tabLabel.weight(selected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(selected ? p.selectedText : p.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: MistMetric.tabItemMinHeight)
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(p.selectedPill)
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(p.rim.opacity(0.35), lineWidth: 0.5)
                        }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}
