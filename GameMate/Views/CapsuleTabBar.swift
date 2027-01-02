import SwiftUI

struct CapsuleTabBar: View {
    @State private var router = AppRouter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize
    @GestureState private var preview: AppTab?
    @Namespace private var selection

    static func tab(at x: CGFloat, width: CGFloat) -> AppTab {
        let tabs = AppTab.allCases
        guard width > 0, x.isFinite else { return .home }
        let position = min(1, max(0, x / width))
        return tabs[min(tabs.count - 1, Int(position * CGFloat(tabs.count)))]
    }

    var body: some View {
        GeometryReader { area in
            HStack(spacing: 0) {
                ForEach(AppTab.allCases) { tab in
                    segment(tab)
                }
            }
            .contentShape(Capsule())
            .simultaneousGesture(DragGesture(minimumDistance: 12)
                .updating($preview) { drag, state, _ in
                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    state = Self.tab(at: drag.location.x, width: area.size.width)
                }
                .onEnded { drag in
                    guard abs(drag.translation.width) > abs(drag.translation.height),
                          (-24...(area.size.height + 24)).contains(drag.location.y) else { return }
                    select(Self.tab(at: drag.location.x, width: area.size.width))
                })
        }
        .frame(height: typeSize.isAccessibilitySize ? 52 : 54)
        .frame(maxWidth: 560)
        .padding(5)
        .background {
            if reduceTransparency {
                Capsule().fill(Color(uiColor: .secondarySystemGroupedBackground))
            } else {
                Capsule().fill(.regularMaterial)
                Capsule().fill(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.74))
            }
        }
        .overlay(Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.22), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.10), radius: 18, y: 5)
        .padding(.horizontal, 14).padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: preview ?? router.activeTab)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
    }

    private func select(_ tab: AppTab) {
        if router.activeTab != tab { Haptics.selection() }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { router.select(tab) }
    }

    private func symbol(_ tab: AppTab) -> String {
        switch tab {
        case .home: return "sun.max.fill"
        case .discover: return "safari.fill"
        case .whale: return "bubble.left.fill"
        case .actions: return "checkmark.square.fill"
        case .notes: return "book.fill"
        }
    }

    private func segment(_ tab: AppTab) -> some View {
        let selected = (preview ?? router.activeTab) == tab
        return Button { select(tab) } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol(tab))
                    .font(.system(size: 21, weight: .semibold))
                    .overlay {
                        if tab == .whale {
                            Image(systemName: "sparkle").font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(uiColor: .systemBackground)).offset(y: -1)
                        }
                    }
                if !typeSize.isAccessibilitySize {
                    Text(tab.title).font(.caption2.weight(.medium))
                }
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if selected {
                    Capsule().fill(Color(uiColor: .tertiarySystemFill))
                        .matchedGeometryEffect(id: "selectedTab", in: selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}
