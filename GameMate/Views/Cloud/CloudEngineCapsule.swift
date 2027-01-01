import SwiftUI

/// 「本地 / 云端」双引擎切换胶囊。
///
/// 只在 `CloudBridgeConfig.isReady == true` 时由调用方渲染；未配对时整块不存在，
/// 聊天顶栏与深度任务面板上不会多出任何云端噪音。
///
/// 交互尺寸：每个选项的可点区域都是 44pt 高、≥56pt 宽（苹果最小热区），
/// 视觉上仍是一条 28pt 左右的小胶囊，克制不抢戏。
struct CloudEngineCapsule: View {
    /// 当前选中的引擎
    var mode: CloudEngineMode
    /// 极简模式（聊天顶栏用）：只显示文字，不显示图标。
    /// 必须排在 `onSelect` 之前：这样 memberwise init 的闭包参数在最后，
    /// `CloudEngineCapsule(mode:showsIcon:) { … }` 这种尾随闭包写法才成立。
    var showsIcon: Bool = true
    /// 用户在两个选项之间切换
    var onSelect: (CloudEngineMode) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(CloudEngineMode.allCases) { item in
                option(item)
            }
        }
        .padding(2)
        .background {
            Color.clear.insetCapsule()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("回答引擎")
    }

    private func option(_ item: CloudEngineMode) -> some View {
        let isSelected = item == mode
        return Button {
            guard !isSelected else { return }
            Haptics.selection()
            onSelect(item)
        } label: {
            HStack(spacing: 4) {
                if showsIcon {
                    Image(systemName: item.symbol)
                        .font(.gmIcon(10, weight: .semibold))
                }
                Text(item.title)
                    .font(.gmCompactControl.weight(isSelected ? .semibold : .regular))
            }
            .foregroundStyle(isSelected ? GlassSoft.onAccent : Theme.secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(GlassSoft.accent)
                }
            }
            // 视觉 28pt，热区 44pt：上下各补 8pt 的透明可点区域
            .frame(minWidth: 56, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityLabel(item.title)
        .accessibilityHint(item.explainer)
    }
}

/// 顶层「云端引擎」入口行的小状态点：绿 = 可用，灰 = 未配对。
struct CloudStatusDot: View {
    var isReady: Bool
    var isDegraded: Bool = false

    private var color: Color {
        if isDegraded { return GlassSoft.warning }
        return isReady ? GlassSoft.success : GlassSoft.slate
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .overlay {
                Circle()
                    .stroke(color.opacity(0.25), lineWidth: 3)
            }
            .accessibilityHidden(true)
    }
}