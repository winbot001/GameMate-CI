import SwiftUI

// MARK: - 下拉刷新
//
// 真机反馈的「轻轻上推页面卡顿」头号根因就在这里：
// 旧实现给整个 ScrollView 挂了 simultaneousGesture(DragGesture)，
// 又用 GeometryReader + PreferenceKey 追每一帧滚动偏移并写 @State。
// 手指上推时既和原生 UIScrollView 抢手势，又每帧触发整页 body 重绘。
//
// 现在改回零干扰的原生 ScrollView + .refreshable：
// 上推方向 0 手势拦截、0 PreferenceKey、滚动期间 0 @State 写入；
// 「求真」文案只在原生下拉刷新真正开始时轻量出现一次。
//
// 同一类问题在卡片上也出现过：整卡 `.gesture(DragGesture)` / `.simultaneousGesture(DragGesture)`
// 会把纵向拖动吃掉，页面直接滑不动。所以这个文件里不再提供任何滑动卡片容器，
// 卡片内部要「划掉」就放一个明确的小按钮，别把 DragGesture 铺到滚动内容上。

struct AliveRefreshScrollView<Content: View>: View {
    private let action: () async -> Void
    private let content: Content

    @State private var refreshingTruth: String?

    init(action: @escaping () async -> Void, @ViewBuilder content: () -> Content) {
        self.action = action
        self.content = content()
    }

    var body: some View {
        ScrollView {
            content
        }
        .scrollIndicators(.hidden)
        .refreshable {
            let truth = ExperienceStore.shared.nextRefreshTruth()
            refreshingTruth = truth
            let started = Date()
            await action()
            // 让真话至少停留 0.6 秒，别一闪而过；这段时间原生刷新指示器仍在。
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < 0.6 {
                try? await Task.sleep(nanoseconds: UInt64((0.6 - elapsed) * 1_000_000_000))
            }
            refreshingTruth = nil
        }
        .overlay(alignment: .top) {
            if let refreshingTruth {
                Text(refreshingTruth)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(Theme.line.opacity(0.5), lineWidth: 0.5)
                    }
                    .padding(.top, 6)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .accessibilityLabel("正在刷新：\(refreshingTruth)")
            }
        }
        .animation(.easeOut(duration: 0.18), value: refreshingTruth)
    }
}

// MARK: - 揉皱删除

struct CrumpleEffect: ViewModifier {
    let active: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(active && !reduceMotion ? GMotion.crumpleScale : 1)
            .rotationEffect(.degrees(active && !reduceMotion ? GMotion.crumpleRotation : 0))
            .opacity(active ? 0.86 : 1)
            .animation(
                reduceMotion ? nil : .easeIn(duration: GMotion.crumpleDuration),
                value: active
            )
    }
}

extension View {
    func crumple(active: Bool, reduceMotion: Bool) -> some View {
        modifier(CrumpleEffect(active: active, reduceMotion: reduceMotion))
    }
}
