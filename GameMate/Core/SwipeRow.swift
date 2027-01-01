import SwiftUI

/// 左滑露出「完成 / 删除」的行容器。ScrollView 里没有原生 swipeActions，只能自己来。
struct SwipeRow<Content: View>: View {
    let showsComplete: Bool
    let onComplete: () -> Void
    let onDelete: () -> Void
    private let content: Content

    @State private var offset: CGFloat = 0

    private let actionWidth: CGFloat = 76
    private var totalWidth: CGFloat { showsComplete ? actionWidth * 2 : actionWidth }

    init(
        showsComplete: Bool = true,
        onComplete: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.showsComplete = showsComplete
        self.onComplete = onComplete
        self.onDelete = onDelete
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                if showsComplete {
                    action(title: "完成", icon: "checkmark", color: GainColor.down) {
                        close()
                        onComplete()
                    }
                }
                action(title: "删除", icon: "trash", color: GainColor.up) {
                    close()
                    onDelete()
                }
            }
            .frame(width: totalWidth)
            .opacity(offset < -4 ? 1 : 0)

            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GlassSoft.glassFill)
                .offset(x: offset)
                .simultaneousGesture(dragGesture)
        }
        .clipped()
    }

    private func action(title: String, icon: String, color: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.gmIcon(16, weight: .semibold))
                Text(title)
                    .font(.gmControl)
            }
            .foregroundStyle(Theme.onAccent)
            .frame(width: actionWidth)
            .frame(maxHeight: .infinity)
            .background(color)
        }
        .buttonStyle(.plain)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                offset = max(-totalWidth, min(0, value.translation.width))
            }
            .onEnded { value in
                let shouldOpen = value.translation.width < -totalWidth / 2
                withAnimation(.snappy) {
                    offset = shouldOpen ? -totalWidth : 0
                }
            }
    }

    private func close() {
        guard offset != 0 else { return }
        withAnimation(.snappy) { offset = 0 }
    }
}
