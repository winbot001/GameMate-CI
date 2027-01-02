import AppIntents
import SwiftUI
import WidgetKit

/// 小组件时间线入口：读共享快照；读不到就给一份引导态，不造假日数据。
struct WhaleWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?

    var isGuided: Bool { snapshot == nil }
}

struct WhaleWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> WhaleWidgetEntry {
        WhaleWidgetEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (WhaleWidgetEntry) -> Void) {
        completion(WhaleWidgetEntry(date: Date(), snapshot: WidgetSnapshotStore.widget.load() ?? .placeholder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WhaleWidgetEntry>) -> Void) {
        let now = Date()
        let entry = WhaleWidgetEntry(date: now, snapshot: WidgetSnapshotStore.widget.load())
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(1_800)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

extension WidgetSnapshot {
    /// 组件画廊 / 占位用，只用于 placeholder，不会写进共享容器。
    static var placeholder: WidgetSnapshot {
        WidgetSnapshot(
            timePeriod: .day,
            presenceLine: "我在，先做眼前这一件。",
            oneThingTitle: "把今天的一件事收好",
            oneThingDone: false,
            pendingTodoCount: 2,
            todaySteps: 4_820,
            offPhoneMinutes: 36,
            openLoopTitle: "周末把书看完",
            daysTogether: 12,
            eveningClosed: false
        )
    }
}

// MARK: - 小号「鲸此刻」

struct WhaleNowSmallView: View {
    @Environment(\.colorScheme) private var colorScheme
    let entry: WhaleWidgetEntry

    var body: some View {
        let tokens = WidgetPalette.tokens(colorScheme)
        let period = WidgetTimePeriod.resolve(date: entry.date)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(WhaleWidgetFormat.dateText(entry.date))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(tokens.textSecondary)
                Spacer(minLength: 0)
                Circle()
                    .fill(WidgetPalette.dotColor(period, tokens: tokens))
                    .frame(width: 6, height: 6)
                Text(period.title)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(tokens.textTertiary)
            }

            if let snapshot = entry.snapshot {
                Text(WhaleWidgetFormat.presence(snapshot, date: entry.date))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                    .fixedSize(horizontal: false, vertical: true)
                    .widgetAccentable()

                Spacer(minLength: 2)

                if !snapshot.oneThingTitle.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: snapshot.oneThingDone ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(snapshot.oneThingDone ? tokens.accent : tokens.textSecondary)
                        Text(snapshot.oneThingTitle)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(tokens.textSecondary)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 8) {
                    Label(WidgetPresenceCopy.stepsText(snapshot.todaySteps), systemImage: "figure.walk")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(tokens.textSecondary)
                        .labelStyle(.titleAndIcon)
                    Spacer(minLength: 0)
                    Text(snapshot.pendingTodoCount > 0 ? "剩 \(snapshot.pendingTodoCount) 件" : "清空了")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(tokens.accentText)
                        .widgetAccentable()
                }
            } else {
                Spacer(minLength: 0)
                Image(systemName: "fish.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(tokens.accent)
                    .widgetAccentable()
                Text("点开鲸同步今天")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(2)
                Text("我在这儿等你说一句。")
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(tokens.textSecondary)
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(GameMateDeepLink.todayURL)
    }
}

// MARK: - 中号「今天一件事」

struct WhaleNowMediumView: View {
    @Environment(\.colorScheme) private var colorScheme
    let entry: WhaleWidgetEntry

    var body: some View {
        let tokens = WidgetPalette.tokens(colorScheme)
        let period = WidgetTimePeriod.resolve(date: entry.date)

        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text("今天")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(tokens.textTertiary)
                    Circle()
                        .fill(WidgetPalette.dotColor(period, tokens: tokens))
                        .frame(width: 5, height: 5)
                    Text(period.title)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(tokens.textTertiary)
                }

                if let snapshot = entry.snapshot {
                    Text(WhaleWidgetFormat.presence(snapshot, date: entry.date))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(tokens.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    oneThingRow(snapshot, tokens: tokens)
                        .padding(.top, 2)

                    Spacer(minLength: 0)

                    HStack(spacing: 6) {
                        Link(destination: GameMateDeepLink.widgetAskURL) {
                            capsule("问鲸", tokens: tokens, filled: true)
                        }
                        Link(destination: GameMateDeepLink.captureURL) {
                            capsule("记一句", tokens: tokens, filled: false)
                        }
                    }
                } else {
                    Spacer(minLength: 0)
                    Text("点开鲸同步今天")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(tokens.textPrimary)
                    Text("今天的一件事、步数和未闭环都会回到这里。")
                        .font(.system(size: 11, weight: .regular, design: .rounded))
                        .foregroundStyle(tokens.textSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Link(destination: GameMateDeepLink.todayURL) {
                        capsule("打开鲸", tokens: tokens, filled: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(tokens.hair)
                .frame(width: 0.5)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 7) {
                if let snapshot = entry.snapshot {
                    metric("figure.walk", WidgetPresenceCopy.stepsText(snapshot.todaySteps), tokens)
                    metric("iphone.slash", WidgetPresenceCopy.offPhoneText(snapshot.offPhoneMinutes), tokens)
                    metric("heart", WidgetPresenceCopy.daysTogetherText(snapshot.daysTogether), tokens)
                    Spacer(minLength: 0)
                    Text(WhaleWidgetFormat.shortUpdate(snapshot.updatedAt))
                        .font(.system(size: 10, weight: .regular, design: .rounded))
                        .foregroundStyle(tokens.textTertiary)
                        .lineLimit(1)
                } else {
                    Spacer(minLength: 0)
                    Image(systemName: "fish.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(tokens.accent)
                        .widgetAccentable()
                    Spacer(minLength: 0)
                }
            }
            .frame(width: 98, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(GameMateDeepLink.todayURL)
    }

    @ViewBuilder
    private func oneThingRow(_ snapshot: WidgetSnapshot, tokens: WidgetPalette.Tokens) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !snapshot.quoteText.isEmpty {
                Text("「\(snapshot.quoteText)」")
                    .font(.system(size: 14, weight: .semibold, design: .serif))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(2)
                if !snapshot.quoteSource.isEmpty {
                    Text(snapshot.quoteSource)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(tokens.textTertiary)
                        .lineLimit(1)
                }
            } else if !snapshot.oneThingTitle.isEmpty {
                Text(snapshot.oneThingTitle)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(tokens.textPrimary)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                if snapshot.pendingTodoCount > 0 {
                    Text("待办 \(snapshot.pendingTodoCount)")
                }
                if snapshot.unreadBriefingCount > 0 {
                    Text("未读简报 \(snapshot.unreadBriefingCount)")
                }
            }
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(tokens.accentText)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tokens.surface2)
        )
        .widgetAccentable()
    }

    private func capsule(_ title: String, tokens: WidgetPalette.Tokens, filled: Bool) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(filled ? tokens.onAccent : tokens.accentText)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(filled ? tokens.accent : tokens.accentSoft)
            )
            .widgetAccentable()
    }

    private func metric(_ symbol: String, _ text: String, _ tokens: WidgetPalette.Tokens) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tokens.textTertiary)
            Text(text)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(tokens.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

// MARK: - 主屏小组件

struct WhaleNowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: GameMateWidgetKind.now, provider: WhaleWidgetProvider()) { entry in
            WhaleNowWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("鲸此刻")
        .description("今日名句、待办数、步数与未读简报。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct WhaleNowWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    let entry: WhaleWidgetEntry

    var body: some View {
        Group {
            switch family {
            case .systemMedium:
                WhaleNowMediumView(entry: entry)
            default:
                WhaleNowSmallView(entry: entry)
            }
        }
        .containerBackground(for: .widget) {
            WidgetPalette.tokens(colorScheme).background
        }
    }
}

// MARK: - 日期 / 更新文案

enum WhaleWidgetFormat {
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func dateText(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func shortUpdate(_ date: Date) -> String {
        "更新于 \(timeFormatter.string(from: date))"
    }

    static func presence(_ snapshot: WidgetSnapshot, date: Date) -> String {
        let period = WidgetTimePeriod.resolve(date: date)
        let seed = Int(snapshot.updatedAt.timeIntervalSince1970 / 1_800)
        return WidgetPresenceCopy.presenceLine(
            period: period,
            oneThing: snapshot.oneThingTitle,
            openLoop: snapshot.openLoopTitle,
            eveningClosed: snapshot.eveningClosed,
            seed: seed
        )
    }
}