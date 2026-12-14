import ActivityKit
import SwiftUI
import WidgetKit

/// 灵动岛 + 锁屏实时活动。
/// 用户主动「挂上灵动岛」后才出现；到期 / 完成 / 收起即结束，绝不常驻。
struct GameMateFocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GameMateFocusAttributes.self) { context in
            FocusLockScreenBanner(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: "fish.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(WidgetPalette.hex(0x8FD3B2))
                        Text(context.state.title)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(WidgetPalette.hex(0xECF1ED))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    focusTimer(context)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(WidgetPalette.hex(0x8FD3B2))
                        .monospacedDigit()
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(context.state.presenceLine)
                            .font(.system(size: 12, weight: .regular, design: .rounded))
                            .foregroundStyle(WidgetPalette.hex(0x9AA8A0))
                            .lineLimit(2)

                        HStack(spacing: 8) {
                            if let complete = URL(string: context.attributes.completionURLString) {
                                Link(destination: complete) {
                                    Text("完成")
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .foregroundStyle(WidgetPalette.hex(0x0F1A14))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(WidgetPalette.hex(0x5FB48C)))
                                }
                            }
                            if let dismiss = URL(string: context.attributes.dismissURLString) {
                                Link(destination: dismiss) {
                                    Text("收起")
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .foregroundStyle(WidgetPalette.hex(0x9AA8A0))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(WidgetPalette.hex(0x273029)))
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "fish.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WidgetPalette.hex(0x8FD3B2))
            } compactTrailing: {
                focusTimer(context)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetPalette.hex(0xECF1ED))
                    .monospacedDigit()
            } minimal: {
                Image(systemName: "fish.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WidgetPalette.hex(0x8FD3B2))
            }
            .widgetURL(GameMateDeepLink.todayURL)
            .keylineTint(WidgetPalette.hex(0x5FB48C))
        }
    }

    @ViewBuilder
    private func focusTimer(_ context: ActivityViewContext<GameMateFocusAttributes>) -> some View {
        if context.state.isCompleted {
            Text("已完成")
        } else {
            Text(timerInterval: context.state.startedAt...Date.distantFuture, countsDown: false)
        }
    }
}

private struct FocusLockScreenBanner: View {
    let context: ActivityViewContext<GameMateFocusAttributes>

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "fish.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tint)
                    Text(context.attributes.sessionTitle)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if !context.state.isCompleted {
                        Text(timerInterval: context.state.startedAt...Date.distantFuture, countsDown: false)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                Text(context.state.title)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(context.state.presenceLine)
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            VStack(spacing: 6) {
                if let complete = URL(string: context.attributes.completionURLString) {
                    Link(destination: complete) {
                        Text("完成")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.accentColor))
                    }
                }
                if let dismiss = URL(string: context.attributes.dismissURLString) {
                    Link(destination: dismiss) {
                        Text("收起")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    }
                }
            }
        }
        .padding(14)
        .widgetURL(GameMateDeepLink.todayURL)
    }
}