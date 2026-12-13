import SwiftUI
import UIKit

/// 订阅管理：开关、改时间、加关键词、新增/删除主题，以及「恢复三个默认主题」。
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
                        .accessibilityLabel("新增调研主题")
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
            .confirmationDialog("选一个主题类型", isPresented: $showKindPicker, titleVisibility: .visible) {
                ForEach(BriefingTopicKind.allCases) { kind in
                    Button(kind.title) {
                        let topic = inbox.addTopic(kind: kind)
                        editing = topic
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("三种主题都只用真实数据，抓不到就如实写没拿到。")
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
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("已经生成的简报还会留在收件箱里。")
            }
            .sheet(item: $editing) { topic in
                BriefingTopicEditorView(topic: topic) { updated in
                    inbox.upsert(updated)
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
                    set: { inbox.setEnabled($0, forTopicID: topic.id) }
                ))
                .labelsHidden()
                .tint(Theme.accent)
                .accessibilityLabel("开启「\(topic.title)」")
            }

            Text(topic.kind.explainer)
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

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
            } label: {
                Label("恢复默认主题", systemImage: "arrow.counterclockwise")
                    .font(.gmControl)
                    .foregroundStyle(Theme.accentText)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opaqueCard(corner: 18, padding: 0)

            Text("23:00–07:00 是夜间静默时段，这段时间不会生成、也不会发通知；白天回到 App 会自动补跑。")
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 单条主题的编辑页：标题、时间、关键词、开关。
struct BriefingTopicEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let topic: BriefingTopic
    var onSave: (BriefingTopic) -> Void

    @State private var title: String
    @State private var time: Date
    @State private var keywordsText: String
    @State private var isEnabled: Bool

    init(topic: BriefingTopic, onSave: @escaping (BriefingTopic) -> Void) {
        self.topic = topic
        self.onSave = onSave
        _title = State(initialValue: topic.title)
        _keywordsText = State(initialValue: topic.keywords.joined(separator: "、"))
        _isEnabled = State(initialValue: topic.isEnabled)
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = topic.hour
        components.minute = topic.minute
        let date = Calendar.current.date(from: components) ?? Date()
        _time = State(initialValue: date)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("主题") {
                    TextField("主题名称", text: $title)
                        .font(.gmBody)
                    Text(topic.kind.explainer)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                }

                Section("每天什么时候生成") {
                    DatePicker(
                        "生成时间",
                        selection: $time,
                        displayedComponents: .hourAndMinute
                    )
                    .datePickerStyle(.compact)
                    Toggle("启用这个主题", isOn: $isEnabled)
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
            .navigationTitle("编辑主题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .frame(minHeight: 44)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func save() {
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        var updated = topic
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.title = cleanedTitle.isEmpty ? topic.kind.title : cleanedTitle
        updated.hour = min(max(components.hour ?? topic.hour, 0), 23)
        updated.minute = min(max(components.minute ?? topic.minute, 0), 59)
        updated.isEnabled = isEnabled
        updated.keywords = BriefingTopic.cleanedKeywords(splitKeywords(keywordsText))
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