import SwiftUI
import UIKit

/// 订阅管理：开关、改时间 / 频率、加关键词、新增（自定义或三个预设）/ 编辑 / 删除主题，
/// 以及「恢复三个默认主题」。
struct BriefingTopicsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var inbox = BriefingInboxStore.shared
    @State private var editing: BriefingTopic?
    @State private var showKindPicker = false
    @State private var pendingDelete: BriefingTopic?
    @State private var note: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    PageHeader(
                        title: "订阅管理",
                        subtitle: "到点自动生成，回前台还会静默补跑"
                    ) {
                        Button {
                            showKindPicker = true
                        } label: {
                            Label("新增", systemImage: "plus")
                                .font(.gmCompactControl)
                                .foregroundStyle(Theme.accentText)
                                .padding(.horizontal, 8)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("新增订阅")
                    }

                    if let note {
                        Text(note)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    if inbox.topics.isEmpty {
                        EmptyStateView(
                            icon: "text.badge.plus",
                            title: "还没有订阅主题",
                            message: "新增一个主题，到点就会收到一份简报。"
                        )
                    }

                    ForEach(inbox.topics) { topic in
                        topicRow(topic)
                    }

                    footerSection
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.xs)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle("订阅管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .frame(minHeight: 44)
                }
            }
            .confirmationDialog("新增订阅", isPresented: $showKindPicker, titleVisibility: .visible) {
                Button("新增自定义订阅…") {
                    // 先建草稿，用户点「保存」才真正落盘；取消不会留下空订阅
                    editing = BriefingTopic(kind: .custom)
                }
                // 三个预设主题 + HelloGitHub 可选来源（不在默认订阅里，但可以手动新增）
                ForEach(BriefingTopicKind.presets + [.helloGitHub]) { kind in
                    Button(kind.title) {
                        editing = BriefingTopic(kind: kind)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("自定义订阅可以自己写主题和要求；预设主题与 HelloGitHub 也都只用真实数据，抓不到会如实说明。")
            }
            .confirmationDialog(
                "删掉「\(pendingDelete?.title ?? "")」？",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let target = pendingDelete {
                        inbox.removeTopic(id: target.id)
                        note = "已取消订阅「\(target.title)」"
                        reschedule()
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("已经生成的简报还会留在收件箱里。")
            }
            .sheet(item: $editing) { topic in
                BriefingTopicEditorView(
                    topic: topic,
                    isNew: inbox.topic(id: topic.id) == nil
                ) { updated in
                    inbox.upsert(updated)
                    reschedule()
                    note = "已保存订阅「\(updated.title)」"
                }
            }
        }
    }

    // MARK: - 单行

    private func topicRow(_ topic: BriefingTopic) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Image(systemName: topic.kind.symbol)
                    .font(.gmIcon(14, weight: .semibold))
                    .foregroundStyle(topic.isEnabled ? Theme.accentText : Theme.tertiaryText)

                Button {
                    editing = topic
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(topic.title)
                            .font(.gmCardTitle)
                            .foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        Text(topic.scheduleText)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Toggle("", isOn: Binding(
                    get: { topic.isEnabled },
                    set: {
                        inbox.setEnabled($0, forTopicID: topic.id)
                        reschedule()
                    }
                ))
                .labelsHidden()
                .tint(Theme.accent)
                .accessibilityLabel("开启「\(topic.title)」")
            }

            Text(topic.listDescription)
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(topic.kind.isCustom ? 3 : 4)
                .fixedSize(horizontal: false, vertical: true)

            if let badge = topic.kindBadge {
                Text(badge)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.accentText)
            }

            if topic.kind.needsKeywords, !topic.keywords.isEmpty {
                Text("关键词：" + topic.keywords.joined(separator: "、"))
                    .font(.gmMeta)
                    .foregroundStyle(Theme.accentText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Space.s) {
                Button {
                    editing = topic
                } label: {
                    Text("编辑")
                        .font(.gmCompactControl)
                        .foregroundStyle(Theme.accentText)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    pendingDelete = topic
                } label: {
                    Text("删除")
                        .font(.gmCompactControl)
                        .foregroundStyle(Theme.destructiveText)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
    }

    // MARK: - 底部

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Button {
                inbox.resetTopics()
                note = "已恢复三个默认主题"
                reschedule()
            } label: {
                Label("恢复默认主题", systemImage: "arrow.counterclockwise")
                    .font(.gmControl)
                    .foregroundStyle(Theme.accentText)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opaqueCard(corner: 18, padding: 0)

            Text("23:00–07:00 是夜间静默时段，这段时间不会生成、也不会发通知；白天回到 App 会自动补跑。自定义订阅和预设主题走同一条生成与推送管线。")
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func reschedule() {
        BriefingScheduler.scheduleNext()
    }
}

/// 单条主题的编辑页：标题、时间 / 重复频率、关键词、自定义要求与数据来源、开关。
struct BriefingTopicEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let topic: BriefingTopic
    var isNew: Bool = false
    var onSave: (BriefingTopic) -> Void

    private enum Frequency: Hashable {
        case daily
        case workdays
        case weekly
    }

    @State private var title: String
    @State private var prompt: String
    @State private var customBase: BriefingCustomBase
    @State private var time: Date
    @State private var frequency: Frequency
    @State private var weeklyDays: Set<Int>
    @State private var keywordsText: String
    @State private var isEnabled: Bool

    /// 周一在前、周日在后，符合中文习惯；取值仍是 1=周日 … 7=周六
    private let weekdayOrder = [2, 3, 4, 5, 6, 7, 1]

    init(topic: BriefingTopic, isNew: Bool = false, onSave: @escaping (BriefingTopic) -> Void) {
        self.topic = topic
        self.isNew = isNew
        self.onSave = onSave
        let initialTitle = topic.kind.isCustom && topic.prompt.isEmpty && isNew ? "" : topic.title
        _title = State(initialValue: initialTitle)
        _prompt = State(initialValue: topic.prompt)
        _customBase = State(initialValue: topic.customBase)
        _keywordsText = State(initialValue: topic.keywords.joined(separator: "、"))
        _isEnabled = State(initialValue: topic.isEnabled)
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = topic.hour
        components.minute = topic.minute
        let date = Calendar.current.date(from: components) ?? Date()
        _time = State(initialValue: date)

        if let weekdays = topic.weekdays, !weekdays.isEmpty {
            if weekdays == BriefingTopic.workdays {
                _frequency = State(initialValue: .workdays)
                _weeklyDays = State(initialValue: [])
            } else {
                _frequency = State(initialValue: .weekly)
                _weeklyDays = State(initialValue: Set(weekdays))
            }
        } else {
            _frequency = State(initialValue: .daily)
            _weeklyDays = State(initialValue: [])
        }
    }

    private var trimmedPrompt: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        if topic.kind.isCustom && trimmedPrompt.isEmpty { return false }
        if frequency == .weekly && weeklyDays.isEmpty { return false }
        return true
    }

    private var navigationTitleText: String {
        if topic.kind.isCustom {
            return isNew ? "新增自定义订阅" : "编辑自定义订阅"
        }
        return isNew ? "新增主题" : "编辑主题"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(topic.kind.isCustom ? "自定义订阅" : "主题") {
                    TextField(topic.kind.isCustom ? "标题（留空会取主题内容开头）" : "主题名称", text: $title)
                        .font(.gmBody)
                    Text(topic.kind.explainer)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                }

                if topic.kind.isCustom {
                    Section("主题内容与要求") {
                        TextField(
                            "例如：每天早上 8 点推送 AI 行业重要新闻摘要",
                            text: $prompt,
                            axis: .vertical
                        )
                        .font(.gmBody)
                        .lineLimit(4...10)
                        if trimmedPrompt.isEmpty {
                            Text("请填写你希望推送的主题或要求。")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        Text("这段内容会作为生成指令随真实抓到的素材交给模型；只用抓到的真实数据，抓不到的部分会如实写没拿到，不编造。")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    Section("基础类型") {
                        Picker("数据来源", selection: $customBase) {
                            ForEach(BriefingCustomBase.allCases) { base in
                                Text(base.title).tag(base)
                            }
                        }
                        Text(customBase.explainer)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }

                Section("什么时候生成") {
                    DatePicker(
                        "生成时间",
                        selection: $time,
                        displayedComponents: .hourAndMinute
                    )
                    .datePickerStyle(.compact)

                    Picker("重复频率", selection: $frequency) {
                        Text("每天").tag(Frequency.daily)
                        Text("工作日（周一至周五）").tag(Frequency.workdays)
                        Text("每周指定几天").tag(Frequency.weekly)
                    }
                    .onChange(of: frequency) { _, newValue in
                        if newValue == .weekly, weeklyDays.isEmpty {
                            weeklyDays = [Calendar.current.component(.weekday, from: time)]
                        }
                    }

                    if frequency == .weekly {
                        HStack(spacing: 6) {
                            ForEach(weekdayOrder, id: \.self) { day in
                                weekdayChip(day)
                            }
                        }
                        if weeklyDays.isEmpty {
                            Text("至少选一天，或者把重复频率改成每天。")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                    }

                    Toggle("启用这个订阅", isOn: $isEnabled)
                        .tint(Theme.accent)
                }

                if topic.kind.needsKeywords {
                    Section("关注的关键词") {
                        TextField("用顿号、逗号或空格分开，最多 8 个", text: $keywordsText, axis: .vertical)
                            .font(.gmBody)
                            .lineLimit(1...3)
                        Text("每个关键词都会去检索近期动态，最多取前 3 个。")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(navigationTitleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .frame(minHeight: 44)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .frame(minHeight: 44)
                        .disabled(!canSave)
                }
            }
        }
    }

    private func weekdayChip(_ day: Int) -> some View {
        let selected = weeklyDays.contains(day)
        return Button {
            if selected {
                weeklyDays.remove(day)
            } else {
                weeklyDays.insert(day)
            }
        } label: {
            Text(weekdayName(day))
                .font(.gmCompactControl)
                .foregroundStyle(selected ? Theme.accentText : Theme.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(
                    selected ? Theme.accent.opacity(0.14) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("周" + weekdayName(day))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func weekdayName(_ day: Int) -> String {
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        guard (1...7).contains(day) else { return "" }
        return names[day - 1]
    }

    private func save() {
        guard canSave else { return }
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        var updated = topic
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if topic.kind.isCustom {
            let cleanedPrompt = BriefingTopic.cleanedPrompt(prompt)
            updated.prompt = cleanedPrompt
            updated.title = cleanedTitle.isEmpty
                ? BriefingTopic.suggestedTitle(from: cleanedPrompt)
                : cleanedTitle
            updated.customBase = customBase
            updated.keywords = []
        } else {
            updated.title = cleanedTitle.isEmpty ? topic.kind.title : cleanedTitle
            updated.prompt = ""
            updated.keywords = BriefingTopic.cleanedKeywords(splitKeywords(keywordsText))
        }
        updated.hour = min(max(components.hour ?? topic.hour, 0), 23)
        updated.minute = min(max(components.minute ?? topic.minute, 0), 59)
        switch frequency {
        case .daily:
            updated.weekdays = nil
        case .workdays:
            updated.weekdays = BriefingTopic.workdays
        case .weekly:
            updated.weekdays = BriefingTopic.cleanedWeekdays(Array(weeklyDays))
        }
        updated.isEnabled = isEnabled
        onSave(updated)
        dismiss()
    }

    /// 顿号 / 逗号 / 空格 / 换行都能当分隔符
    private func splitKeywords(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: "、,，;；\n\t "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
