import SwiftUI

// MARK: - 你这一天

struct DayStorySection: View {
    let story: DayStory

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("你这一天")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("只在本机")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            VStack(alignment: .leading, spacing: Space.m) {
                Text(story.title)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if !story.nodes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(story.nodes) { node in
                            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                                Text(node.time)
                                    .font(.gmNumeric(13, weight: .semibold))
                                    .foregroundStyle(Theme.tertiaryText)
                                    .frame(width: 42, alignment: .leading)
                                Image(systemName: node.icon)
                                    .font(.gmIcon(12, weight: .semibold))
                                    .foregroundStyle(Theme.accentText)
                                    .frame(width: 16)
                                Text(node.text)
                                    .font(.gmBody)
                                    .foregroundStyle(Theme.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }

                // emptyText 只作补充说明：节点已经生成时绝不顶掉它们。
                if let emptyText = story.emptyText {
                    Text(emptyText)
                        .font(story.nodes.isEmpty ? .gmBody : .gmMeta)
                        .foregroundStyle(story.nodes.isEmpty ? Theme.secondaryText : Theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()
                    .overlay(Theme.line)

                HStack(spacing: Space.l) {
                    dayMetric("步数", value: ExperienceCalendar.number(story.steps))
                    dayMetric("最长专注", value: "\(story.focusMinutes) 分钟")
                    dayMetric("放下手机", value: "\(story.phoneDownCount) 次")
                    Spacer(minLength: 0)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opaqueCard(
                corner: 20,
                padding: 0,
                footprintTint: FootprintTint.color(for: "你这一天")
            )
        }
    }

    private func dayMetric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.gmNumeric(15, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
            Text(title)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
        }
    }
}

// MARK: - 周日：这一周

struct WeeklyRecapSection: View {
    let recap: WeeklyRecap
    @State private var shareURL: URL?
    @State private var rendering = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("这一周")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("周结算 · \(recap.weekStartText)")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            WeeklyRecapCard(recap: recap)
                .padding(.vertical, 2)

            HStack(spacing: Space.s) {
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Label("保存为图片", systemImage: "square.and.arrow.up")
                            .font(.gmCompactControl.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Theme.accentSoft))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        generateShareImage()
                    } label: {
                        HStack(spacing: 4) {
                            if rendering {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                            }
                            Text(rendering ? "正在生成…" : "生成分享图")
                        }
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Theme.accentSoft))
                    }
                    .buttonStyle(.plain)
                    .disabled(rendering)
                }

                Text("\(recap.workoutDays) 天有运动 · \(recap.diaryDays) 天写日记")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                Spacer(minLength: 0)
            }
        }
    }

    /// 分享图不再随 body / 页面出现自动渲染：只有用户点「生成分享图」时才做一次 3x PNG。
    private func generateShareImage() {
        guard !rendering, shareURL == nil else { return }
        rendering = true
        Task { @MainActor in
            let url = await renderShareImage()
            shareURL = url
            rendering = false
            if url != nil { Haptics.success() } else { Haptics.attention() }
        }
    }

    @MainActor
    private func renderShareImage() async -> URL? {
        let content = WeeklyRecapCard(recap: recap)
            .frame(width: 360)
            .padding(20)
            .background(Theme.bg)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("gamemate-week-\(recap.weekStartText).png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            AppLog.error("周结算图片生成失败：\(error.localizedDescription)")
            return nil
        }
    }
}

struct WeeklyRecapCard: View {
    let recap: WeeklyRecap
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: 6) {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.gmIcon(13, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text("鲸 · 周结算")
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.tertiaryText)
                Spacer(minLength: 0)
            }

            Text(recap.title)
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Space.l) {
                recapMetric("本周步数", value: ExperienceCalendar.number(recap.totalSteps))
                recapMetric("专注", value: "\(recap.focusMinutes) 分")
                recapMetric("最早起", value: recap.earliestRise)
                recapMetric("最晚睡", value: recap.latestSleep)
            }

            Text(recap.line)
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(2)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Theme.surface)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(FootprintTint.color(for: "这一周").opacity(scheme == .dark ? 0.12 : 0.06))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: GlassSoft.hairline)
            }
        }
    }

    private func recapMetric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.gmNumeric(16, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(title)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 第一次收藏册

struct FirstTimesSheet: View {
    let firsts: [FirstUnlock]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if firsts.isEmpty {
                    EmptyStateView(
                        icon: "sparkles",
                        title: "还没有第一次",
                        message: "第一次不是奖励，是它替你记住的一个日子。"
                    )
                    .card()
                    .padding(.horizontal, Space.l)
                } else {
                    VStack(spacing: Space.s) {
                        ForEach(firsts) { first in
                            row(first)
                        }
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.vertical, Space.s)
                }
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle("第一次收藏册")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func row(_ first: FirstUnlock) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: first.icon)
                .font(.gmIcon(16, weight: .semibold))
                .foregroundStyle(Theme.accentText)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.accentSoft))

            VStack(alignment: .leading, spacing: 3) {
                Text(first.title)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("\(dateText(first.unlockedAt)) · \(first.detail)")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if let evidence = first.evidence, !evidence.isEmpty {
                    Text("「\(evidence)」")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 18, padding: 0)
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter.string(from: date)
    }
}

// MARK: - 怪事册

struct OdditiesSheet: View {
    let onDelete: (Oddity) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Oddity]
    @State private var pending: Oddity?

    init(oddities: [Oddity], onDelete: @escaping (Oddity) -> Void) {
        self.onDelete = onDelete
        _items = State(initialValue: oddities)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if items.isEmpty {
                    EmptyStateView(
                        icon: "eye",
                        title: "还没攒够怪事",
                        message: "多写两句日记，它会记住那些重复出现的小习惯。"
                    )
                    .card()
                    .padding(.horizontal, Space.l)
                } else {
                    VStack(spacing: Space.s) {
                        ForEach(items) { oddity in
                            row(oddity)
                        }
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.vertical, Space.s)
                }
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle("怪事册")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .alert(
                "永久删除？",
                isPresented: Binding(
                    get: { pending != nil },
                    set: { if !$0 { pending = nil } }
                )
            ) {
                Button("删除", role: .destructive) {
                    if let pending {
                        onDelete(pending)
                        items.removeAll { $0.id == pending.id }
                    }
                    pending = nil
                }
                Button("取消", role: .cancel) { pending = nil }
            } message: {
                Text("删除后这一条不再出现，但可以在「我们」里恢复。")
            }
        }
    }

    private func row(_ oddity: Oddity) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                Text(oddity.text)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("「\(oddity.evidence)」")
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(3)

                Text("\(oddity.source) · \(dateText(oddity.createdAt))")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            Spacer(minLength: 0)

            Button {
                pending = oddity
            } label: {
                Image(systemName: "trash")
                    .font(.gmIcon(13, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("永久删除这条怪事")
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 18, padding: 0)
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter.string(from: date)
    }
}

// MARK: - 我们

struct UsStats: Equatable {
    var daysKnown: Int
    var chats: Int
    var memories: Int
    var mistakes: Int
}

struct UsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var stats = UsStats(daysKnown: 0, chats: 0, memories: 0, mistakes: 0)
    @State private var openLoops: [OpenLoop] = []
    @State private var deletedOddities: [Oddity] = []
    @State private var showFeelDebug = false
    /// Phase 3：关系档案页是资料库的第二个入口（第三个在设置里）
    @State private var showKnowledgeBase = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text("认识第 \(stats.daysKnown) 天")
                        .font(.gmPageTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .overlay {
                            ThreeFingerLongPress { showFeelDebug = true }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .accessibilityHidden(true)
                        }

                    Text("这些数字只在本机，没上传。")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)

                    VStack(spacing: 0) {
                        statRow("认识", value: "\(stats.daysKnown) 天", icon: "calendar")
                        Divider().overlay(Theme.line)
                        statRow("聊过", value: "\(stats.chats) 次", icon: "bubble.left.and.bubble.right")
                        Divider().overlay(Theme.line)
                        statRow("它记住的事", value: "\(stats.memories) 条", icon: "brain")
                        Divider().overlay(Theme.line)
                        statRow("它搞错过", value: "\(stats.mistakes) 次", icon: "arrow.uturn.backward")
                    }
                    .opaqueCard(corner: 20, padding: 0)

                    openLoopSection

                    knowledgeRow

                    deletedOdditySection

                    Text(usLine)
                        .font(.gmBody)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle("我们")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task { loadStats() }
            .sheet(isPresented: $showFeelDebug) {
                FeelDebugView()
            }
            .sheet(isPresented: $showKnowledgeBase) {
                KnowledgeBaseView()
            }
        }
    }

    /// 「我们」里的资料库入口：一句实话说明它是什么、有多少东西
    private var knowledgeRow: some View {
        Button {
            showKnowledgeBase = true
        } label: {
            HStack(spacing: Space.s) {
                Image(systemName: "books.vertical")
                    .font(.gmIcon(15, weight: .semibold))
                    .foregroundStyle(Theme.accentText)

                VStack(alignment: .leading, spacing: 2) {
                    Text("资料库")
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Text(knowledgeSummary)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.gmIcon(11, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
            .opaqueCard(corner: 18, padding: 0)
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityLabel("打开资料库")
    }

    private var knowledgeSummary: String {
        let stats = KnowledgeLibrary.shared.statistics
        return stats.isEmpty
            ? "收进来的 PDF、网页与回答都放这儿，对话里能直接检索引用"
            : stats.headline
    }

    private var openLoopSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text("还没聊完的事")
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("\(openLoops.count) 件")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            if openLoops.isEmpty {
                Text("暂时没有。想做的事、答应过的事，会在这里出现。")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opaqueCard(corner: 16, padding: 12)
            } else {
                ForEach(openLoops) { loop in
                    HStack(alignment: .top, spacing: Space.s) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(loop.content)
                                .font(.gmBody)
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("来自\(loop.source.title) · \(Format.zhDay(loop.createdAt))")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        Spacer(minLength: 0)
                        Button {
                            complete(loop)
                        } label: {
                            Image(systemName: "checkmark.circle")
                                .font(.gmIcon(18, weight: .semibold))
                                .foregroundStyle(Theme.accentText)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("标记完成")
                        Button {
                            remove(loop)
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(.gmIcon(18, weight: .semibold))
                                .foregroundStyle(Theme.tertiaryText)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除这件事")
                    }
                    .opaqueCard(corner: 16, padding: 12)
                }
            }
        }
    }

    @MainActor
    private func complete(_ loop: OpenLoop) {
        OpenLoopStore.shared.markDone(id: loop.id)
        withAnimation(GMotion.quick) {
            openLoops.removeAll { $0.id == loop.id }
        }
        GMHaptic.soft()
    }

    @MainActor
    private func remove(_ loop: OpenLoop) {
        OpenLoopStore.shared.dismiss(id: loop.id)
        withAnimation(GMotion.quick) {
            openLoops.removeAll { $0.id == loop.id }
        }
        GMHaptic.light()
    }

    /// 删掉的怪事：按 stableID 记档，随时能恢复（对应评测 P1-17）。
    @ViewBuilder
    private var deletedOdditySection: some View {
        if !deletedOddities.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack {
                    Text("我删掉的怪事")
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                    Text("\(deletedOddities.count) 条")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }

                ForEach(deletedOddities) { item in
                    HStack(spacing: Space.s) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.text)
                                .font(.gmBody)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                            Text("来自\(item.source) · \(Format.zhDay(item.createdAt))")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        Spacer(minLength: 0)
                        Button {
                            restoreOddity(item)
                        } label: {
                            Text("恢复")
                                .font(.gmCompactControl.weight(.semibold))
                                .foregroundStyle(Theme.accentText)
                                .padding(.horizontal, 8)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("恢复怪事 \(item.text)")
                    }
                    .opaqueCard(corner: 16, padding: 12)
                }
            }
        }
    }

    @MainActor
    private func restoreOddity(_ item: Oddity) {
        ExperienceStore.shared.restoreOddity(item)
        withAnimation(GMotion.quick) {
            deletedOddities.removeAll { $0.id == item.id }
        }
        GMHaptic.soft()
    }

    private var usLine: String {
        if stats.mistakes > 0 {
            return "它搞错过 \(stats.mistakes) 次，但每一次都留下了撤销记录。"
        }
        return "它还没搞错过，但这不代表它永远对。"
    }

    private func statRow(_ title: String, value: String, icon: String) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: icon)
                .font(.gmIcon(14, weight: .semibold))
                .foregroundStyle(Theme.accentText)
                .frame(width: 28, height: 28)
            Text(title)
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 0)
            Text(value)
                .font(.gmNumeric(15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 12)
    }

    @MainActor
    private func loadStats() {
        let experience = ExperienceStore.shared
        // 「聊过 N 次」走持久化累计：历史会话被删 / 被裁剪时数字也不会倒退。
        var observedChats = 0
        for meta in ConversationStore.shared.metas {
            observedChats += ConversationStore.shared.messages(for: meta.id)
                .filter { $0.role == .user }
                .count
        }
        stats = UsStats(
            // 和系统提示里的「认识第 N 天」共用 ExperienceStore 的首次启动时间
            daysKnown: RelationshipContext.daysKnown(firstLaunchAt: experience.data.firstLaunchAt),
            chats: RelationshipContext.cumulativeChatCount(observed: observedChats),
            memories: AssistantMemory.load().count,
            mistakes: ActionReceiptStore.shared.receipts.filter(\.undone).count
        )
        openLoops = OpenLoopStore.shared.openLoops()
            .sorted { $0.createdAt > $1.createdAt }
        deletedOddities = experience.deletedOddities
    }
}
