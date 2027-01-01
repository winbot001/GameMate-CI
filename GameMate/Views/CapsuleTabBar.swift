import SwiftUI
import UIKit

/// 等宽分页，选中态由填充图标、系统强调色和字重共同标识。
struct CapsuleTabBar: View {
    @State private var router = AppRouter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                segment(tab)
            }
        }
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .padding(.vertical, MistMetric.tabBarPadding)
        .background(Color(uiColor: .systemBackground), ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
    }

    private func segment(_ tab: AppTab) -> some View {
        let selected = router.activeTab == tab

        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                router.select(tab)
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: selected ? tab.selectedIcon : tab.icon)
                    .font(.system(size: 21, weight: selected ? .semibold : .medium))
                    .symbolRenderingMode(.monochrome)
                if !typeSize.isAccessibilitySize {
                    Text(tab.title)
                        .font(MistType.tabLabel.weight(selected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(selected ? Color.accentColor : Color(uiColor: .secondaryLabel))
            .frame(maxWidth: .infinity)
            .frame(minHeight: MistMetric.tabItemMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}
