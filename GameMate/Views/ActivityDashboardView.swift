import SwiftUI
import UIKit

/// 足迹 › 状态：100% 零配置的本机活动看板。
/// 只展示三块原生自动采集的数据：
/// 1) 运动与步数（CoreMotion）
/// 2) 已放下手机 / 专注间隔（本机交互时间推断）
/// 3) 今日活动时间轴 + GameMate 使用分布
struct ActivityDashboardView: View {
    // 这三个都是 App 级单例，直接取 .shared：即使哪天这一页被放进没注入环境的容器里渲染，
    // 也不会再因为 SwiftUI 找不到 Observable 对象而 fatalError
    //（那正是上一版「点足迹 › 状态就闪退」的根因，不能让同类问题再回来）。
    @State private var monitor = ActivityMonitorService.shared
    @State private var tracker = AppUsageTracker.shared
    @State private var router = AppRouter.shared
    /// 首次进入只拉一次历史，切换分段来回不会重复请求 CoreMotion
    @State private var didLoadHistory = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private var authorized: Bool {
        monitor.authorization == .authorized
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if !authorized {
                authorizationCard
            }

            kpiGrid
            motionBreakdownCard
            timelineCard
            usageCard

            Button {
                analyzeWithWhale()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.gmIcon(14, weight: .semibold))
                    Text("让鲸分析我的状态")
                        .font(.gmControl)
                }
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Capsule().fill(GlassSoft.selectionGradient))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            if let error = monitor.lastError {
                Text(error)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.warning)
            }
        }
        .task {
            // CoreMotion 在模拟器 / 未授权设备上不可用：只刷新授权态，绝不同步阻塞主线程
            monitor.start()
            guard monitor.available, !didLoadHistory else { return }
            didLoadHistory = true
            await monitor.loadTodayHistory()
        }
        // 授权框点「允许」后没有显式回调：跟着授权态变化补一次历史数据
        .onChange(of: monitor.authorization) { _, newValue in
            guard newValue == .authorized else { return }
            Task { await monitor.loadTodayHistory() }
        }
        // 只在「足迹 › 状态」页可见时开实时监听；离开或退后台立刻停传感器，避免整机发热
        .onDisappear {
            monitor.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                monitor.start()
            case .background:
                monitor.stop()
            default:
                break
            }
        }
    }

    // MARK: - 权限引导

    private var authorizationCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Image(systemName: "figure.walk.motion")
                    .font(.gmIcon(18, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text(monitor.authorization == .unavailable ? "这台设备不支持活动识别" : "开启「运动与健身」权限")
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
            }

            Text(monitor.authorization == .unavailable
                 ? "模拟器或旧设备读不到运动数据，其他功能不受影响；真机上开启权限后这里会出现今日步数与时间轴。"
                 : "开启后用 CoreMotion 在本机识别步行 / 跑步 / 骑行与静止，用来算步数、久坐和「已放下手机」时长，数据不上传。")
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Space.s) {
                if monitor.authorization != .unavailable {
                    Button {
                        monitor.requestAuthorization()
                    } label: {
                        Text("开启活动权限")
                            .font(.gmControl)
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(GlassSoft.selectionGradient))
                    }
                    .buttonStyle(.plain)

                    if monitor.authorization == .denied || monitor.authorization == .restricted {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                        } label: {
                            Text("去系统设置")
                                .font(.gmControl)
                                .foregroundStyle(Theme.accentText)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Theme.accentSoft))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(
            corner: GlassSoft.rLarge,
            padding: 0,
            footprintTint: FootprintTint.color(for: "活动权限")
        )
    }

    // MARK: - KPI：运动 / 放下手机

    private var kpiGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: Space.m, alignment: .top),
                GridItem(.flexible(), spacing: Space.m, alignment: .top)
            ],
            spacing: Space.m
        ) {
            kpiCard(
                title: "当前状态",
                icon: monitor.currentStateSymbol,
                tint: monitor.currentKind.isWorkout ? Theme.success : Theme.accentText,
                value: monitor.currentStateTitle,
                note: currentStateNote
            )
            kpiCard(
                title: "今日步数",
                icon: "figure.walk",
                tint: Theme.accentText,
                value: "\(monitor.snapshot.steps)",
                note: distanceText
            )
            kpiCard(
                title: "已放下手机",
                icon: "iphone.slash",
                tint: Theme.journal,
                value: "\(monitor.minutes(monitor.awayFromPhoneSeconds)) 分钟",
                note: awayNote
            )
            kpiCard(
                title: "最长专注",
                icon: "moon.stars",
                tint: Theme.indigo,
                value: "\(monitor.minutes(monitor.longestFocusSeconds)) 分钟",
                note: "今天最长的一段没碰手机"
            )
        }
    }

    private var currentStateNote: String {
        guard let since = monitor.currentSince else { return "轻点「开启活动权限」后开始识别" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return "从 \(formatter.string(from: since)) 起"
    }

    private var distanceText: String {
        let meters = monitor.snapshot.distanceMeters
        guard meters > 0 else { return "今天的距离还没读到" }
        return String(format: "约 %.1f 公里", meters / 1000)
    }

    private var awayNote: String {
        if let last = tracker.lastInteractionAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "HH:mm"
            return "最后一次操作 \(formatter.string(from: last))"
        }
        return "还没有记录到操作"
    }

    private func kpiCard(title: String, icon: String, tint: Color, value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.gmIcon(13, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
            }
            Text(value)
                .font(value.count > 6 ? Font.gmCompactPageTitle : Font.gmKPI)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(note)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .opaqueCard(
            corner: GlassSoft.rLarge,
            padding: 0,
            footprintTint: FootprintTint.color(for: title)
        )
    }

    // MARK: - 运动明细

    private var motionBreakdownCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("今日运动")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("CoreMotion · 本机识别")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            HStack(alignment: .top, spacing: Space.s) {
                motionStat("步行", minutes: monitor.minutes(monitor.snapshot.walkingSeconds), icon: "figure.walk", tint: Theme.accentText)
                motionStat("跑步", minutes: monitor.minutes(monitor.snapshot.runningSeconds), icon: "figure.run", tint: Theme.success)
                motionStat("骑行", minutes: monitor.minutes(monitor.snapshot.cyclingSeconds), icon: "figure.outdoor.cycle", tint: Theme.indigo)
                motionStat("静止", minutes: monitor.minutes(monitor.snapshot.stationarySeconds), icon: "figure.stand", tint: Theme.tertiaryText)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(
            corner: GlassSoft.rLarge,
            padding: 0,
            footprintTint: FootprintTint.color(for: "今日运动")
        )
    }

    private func motionStat(_ title: String, minutes: Int, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: icon)
                .font(.gmIcon(13, weight: .semibold))
                .foregroundStyle(tint)
            Text("\(minutes) 分钟")
                .font(.gmNumeric(16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 时间轴

    private var timelineCard: some View {
        let calendar = Calendar.current
        let now = Date()
        let start = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: now) ?? now.addingTimeInterval(-8 * 3600)
        // 凌晨 0:00–8:00 时 8 点还没到：时间轴至少保证 1 个分桶的有效区间
        let safeStart = min(start, now.addingTimeInterval(-60))
        let buckets = ActivityMonitorService.timelineBuckets(
            segments: monitor.snapshot.segments,
            interactions: tracker.today.interactions,
            from: safeStart,
            to: now
        )

        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("今日活动时间轴")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("08:00 — 现在")
                    .font(.gmNumeric(13, weight: .regular))
                    .foregroundStyle(Theme.tertiaryText)
            }

            ActivityTimelineBar(buckets: buckets)
                .frame(height: 16)

            HStack(spacing: 6) {
                tickLabel("08:00")
                Spacer()
                tickLabel("12:00")
                Spacer()
                tickLabel("16:00")
                Spacer()
                tickLabel("20:00")
                Spacer()
                tickLabel("现在")
            }

            HStack(spacing: Space.m) {
                legendDot(.walking, color: Theme.accentText)
                legendDot(.workout, color: Theme.success)
                legendDot(.phone, color: Theme.journal)
                legendDot(.rest, color: Theme.tertiaryText.opacity(0.5))
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(
            corner: GlassSoft.rLarge,
            padding: 0,
            footprintTint: FootprintTint.color(for: "今日活动时间轴")
        )
    }

    private func tickLabel(_ text: String) -> some View {
        Text(text)
            .font(.gmNumeric(13, weight: .regular))
            .foregroundStyle(Theme.tertiaryText)
    }

    private func legendDot(_ kind: ActivityTimelineKind, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(kind.title)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
        }
    }

    // MARK: - 使用分布

    private var usageCard: some View {
        let entries = tracker.entries.prefix(6)
        let maxSeconds = max(1, tracker.entries.first?.seconds ?? 1)

        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("使用分布")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("今天累计 \(tracker.entries.reduce(0) { $0 + $1.minutes }) 分钟")
                    .font(.gmNumeric(13, weight: .regular))
                    .foregroundStyle(Theme.tertiaryText)
            }

            if entries.isEmpty {
                Text("还没有记录。切到其他页面再回来看看。")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.vertical, 6)
            } else {
                ForEach(Array(entries)) { entry in
                    usageRow(entry, maxSeconds: maxSeconds)
                }
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(
            corner: GlassSoft.rLarge,
            padding: 0,
            footprintTint: FootprintTint.color(for: "使用分布")
        )
    }

    private func usageRow(_ entry: UsageEntry, maxSeconds: TimeInterval) -> some View {
        // total 为 0 / NaN / 负数时一律按 0 处理，绝不把 NaN 宽度交给 GeometryReader
        let ratio = ActivityDashboardMath.ratio(entry.seconds, of: maxSeconds)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(entry.name)
                    .font(.gmBody.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(entry.minutes) 分钟")
                    .font(.gmNumeric(13, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(GlassSoft.surface2Color(scheme))
                    Capsule()
                        .fill(Theme.accent.opacity(0.8))
                        .frame(width: ActivityDashboardMath.barWidth(ratio: ratio, available: geometry.size.width, minimum: 4))
                }
            }
            .frame(height: 5)
        }
        .padding(.vertical, 2)
    }

    // MARK: - 动作

    private func analyzeWithWhale() {
        var context = AskContext(tab: "足迹", pageDetail: "状态")
        context.itemTitle = "今日活动快照"
        // 把活动快照结构化注入 AskContext（顶栏会多一枚可点删的「今日活动」chip）
        context.activitySummary = monitor.promptSummary()
        ConversationRouter.open(.pageEntry(
            prompt: "帮我看看今天的活动状态，我该怎么调整？",
            autoSend: true,
            context: context
        ))
        Haptics.selection()
    }
}

/// 今日活动时间轴：四色分段 + 圆角裁剪，Canvas 绘制，滚动零开销。
struct ActivityTimelineBar: View {
    let buckets: [ActivityTimelineKind]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            guard size.width.isFinite, size.height.isFinite,
                  size.width > 1, size.height > 1 else { return }
            let shape = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 5)
            context.clip(to: shape)

            guard !buckets.isEmpty else {
                context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 5),
                             with: .color(GlassSoft.surface2Color(scheme)))
                return
            }

            let count = CGFloat(buckets.count)
            let width = size.width / count
            guard width.isFinite, width > 0 else { return }
            for (index, kind) in buckets.enumerated() {
                let rect = CGRect(x: CGFloat(index) * width, y: 0, width: max(width, 1), height: size.height)
                context.fill(Path(rect), with: .color(color(for: kind)))
            }
        }
        .accessibilityHidden(true)
    }

    private func color(for kind: ActivityTimelineKind) -> Color {
        switch kind {
        case .walking: return Theme.accent.opacity(0.85)
        case .workout: return Theme.success.opacity(0.85)
        case .phone: return Theme.journal.opacity(0.85)
        case .rest: return Theme.tertiaryText.opacity(0.18)
        }
    }
}