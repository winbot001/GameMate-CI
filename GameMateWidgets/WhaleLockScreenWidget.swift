import SwiftUI
import WidgetKit

// MARK: - 锁屏小组件

struct WhaleLockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: GameMateWidgetKind.lockScreen, provider: WhaleWidgetProvider()) { entry in
            WhaleLockScreenEntryView(entry: entry)
        }
        .configurationDisplayName("鲸锁屏")
        .description("一句话知道今天还剩什么、走了多少。")
        .supportedFamilies([.accessoryInline, .accessoryRectangular, .accessoryCircular])
    }
}

private struct WhaleLockScreenEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    let entry: WhaleWidgetEntry

    var body: some View {
        let tokens = WidgetPalette.tokens(colorScheme)
        let period = WidgetTimePeriod.resolve(date: entry.date)
        let snapshot = entry.snapshot

        switch family {
        case .accessoryInline:
            inlineView(snapshot: snapshot, period: period)

        case .accessoryCircular:
            circularView(snapshot: snapshot, tokens: tokens)

        default:
            rectangularView(snapshot: snapshot, period: period, tokens: tokens)
        }
    }

    @ViewBuilder
    private func inlineView(snapshot: WidgetSnapshot?, period: WidgetTimePeriod) -> some View {
        if let snapshot {
            Label(
                WidgetPresenceCopy.inlineText(
                    period: period,
                    pendingTodoCount: snapshot.pendingTodoCount,
                    todaySteps: snapshot.todaySteps,
                    eveningClosed: snapshot.eveningClosed
                ),
                systemImage: "fish.fill"
            )
            .widgetAccentable()
        } else {
            Text("鲸 · 点开同步今天")
        }
    }

    @ViewBuilder
    private func rectangularView(
        snapshot: WidgetSnapshot?,
        period: WidgetTimePeriod,
        tokens: WidgetPalette.Tokens
    ) -> some View {
        if let snapshot {
            VStack(alignment: .leading, spacing: 2) {
                Text(WidgetPresenceCopy.rectangularTitle(snapshot, period: period))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .lineLimit(2)
                    .widgetAccentable()
                Text(WidgetPresenceCopy.rectangularNote(snapshot, period: period))
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("点开鲸同步今天")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Text("我在。")
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func circularView(snapshot: WidgetSnapshot?, tokens: WidgetPalette.Tokens) -> some View {
        let progress: Double = {
            guard let snapshot else { return 0 }
            if snapshot.oneThingDone { return 1 }
            return min(1, max(0, Double(snapshot.todaySteps) / 6000))
        }()

        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .strokeBorder(tokens.hair, lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .foregroundStyle(tokens.accent)
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
            VStack(spacing: 0) {
                if let snapshot {
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(shortSteps(snapshot.todaySteps))
                        .font(.system(size: 8, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "fish.fill")
                        .font(.system(size: 14, weight: .semibold))
                }
            }
        }
        .widgetURL(GameMateDeepLink.todayURL)
    }

    private func shortSteps(_ steps: Int) -> String {
        if steps >= 10_000 { return String(format: "%.1fw", Double(steps) / 10_000) }
        if steps >= 1_000 { return String(format: "%.1fk", Double(steps) / 1_000) }
        return "\(steps)"
    }
}