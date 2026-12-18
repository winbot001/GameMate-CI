import SwiftUI

/// 记忆独立成页：三层透明画像「鲸眼里的你」。
struct MemoryView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MemoryContent()
                .navigationTitle("鲸眼里的你")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
    }
}

/// 记忆列表本体：长期偏好 / 近期惦记 / 行为规律，可编辑、升级、置顶、删除、手动新增。
struct MemoryContent: View {
    @State private var facts: [AssistantMemoryFact] = []
    @State private var showClearConfirm = false
    @State private var editor: MemoryEditorTarget?

    fileprivate struct MemoryEditorTarget: Identifiable {
        enum Mode {
            case add(layer: AssistantMemoryFact.Layer)
            case edit(AssistantMemoryFact)
        }

        let id = UUID()
        let mode: Mode
    }

    private var groups: [(layer: AssistantMemoryFact.Layer, items: [AssistantMemoryFact])] {
        AssistantMemoryFact.Layer.allCases.compactMap { layer in
            let items = facts.filter { $0.layer == layer }
            return items.isEmpty ? nil : (layer, items)
        }
    }

    private var expiredCount: Int {
        facts.filter(\.isExpired).count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                intro

                if facts.isEmpty {
                    emptyState
                } else {
                    ForEach(groups, id: \.layer) { group in
                        layerSection(group.layer, items: group.items)
                    }
                }

                Button {
                    editor = MemoryEditorTarget(mode: .add(layer: .longTerm))
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.gmIcon(11, weight: .bold))
                        Text("手动加一条记忆")
                            .font(.gmControl)
                    }
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Theme.accentSoft))
                }
                .buttonStyle(.plain)

                if !facts.isEmpty {
                    Button("清空全部记忆", role: .destructive) {
                        showClearConfirm = true
                    }
                    .font(.gmControl)
                    .foregroundStyle(Theme.destructiveText)
                }
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xxl)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .alert("清空全部记忆？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                MemoryHub.shared.forgetAll(layer: .profile)
                MemoryHub.shared.forgetAll(layer: .recent)
                MemoryHub.shared.forgetAll(layer: .pattern)
                reload()
            }
        } message: {
            Text("只会清掉本机保存的记录，不影响对话历史。")
        }
        .sheet(item: $editor) { target in
            MemoryEditorSheet(target: target.mode) {
                reload()
            }
        }
        .task { reload() }
    }

    private func reload() {
        // 顺手清理过期的「近期惦记」
        facts = MemoryHub.shared.memoryFacts()
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.s) {
                Image(systemName: "lock.shield")
                    .font(.gmIcon(12, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                    .padding(.top, 2)
                Text("这些是鲸眼里的你：长期偏好、最近在惦记的事、以及它总结的行为规律。只存在本机，删掉之后下一次对话就不再带上。")
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Space.m) {
                LayerChip(layer: .longTerm, count: facts.filter { $0.layer == .longTerm }.count)
                LayerChip(layer: .recentFocus, count: facts.filter { $0.layer == .recentFocus }.count)
                LayerChip(layer: .patterns, count: facts.filter { $0.layer == .patterns }.count)
                Spacer(minLength: 0)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: GlassSoft.rLarge, padding: 0)
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "brain",
            title: "还没有记忆",
            message: "直接说「记住我不吃辣」就会记下来"
        )
        .card()
    }

    private func layerSection(_ layer: AssistantMemoryFact.Layer, items: [AssistantMemoryFact]) -> some View {
        SectionBox(
            layer.title,
            note: "\(items.count) 条" + (layer == .recentFocus ? " · 7 天自然淡出" : "")
        ) {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, fact in
                    row(fact)
                    if index < items.count - 1 {
                        Rectangle()
                            .fill(Theme.line.opacity(0.6))
                            .frame(height: 0.5)
                            .padding(.leading, Space.m)
                    }
                }
            }
            .opaqueCard(corner: GlassSoft.rLarge, padding: 0)
        }
    }

    private func row(_ fact: AssistantMemoryFact) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            Image(systemName: fact.layer.symbol)
                .font(.gmIcon(11, weight: .semibold))
                .foregroundStyle(fact.layer == .patterns ? Theme.indigo : Theme.accentText)
                .frame(width: 20)
                .padding(.top, 3)

            VStack(alignment: .leading, spacing: 3) {
                Text(fact.text)
                    .font(.gmBody)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Text(metaText(fact))
                        .font(.gmNumeric(13, weight: .regular))
                        .foregroundStyle(Theme.tertiaryText)
                    if fact.pinned {
                        Text("置顶")
                            .font(.gmMeta.weight(.medium))
                            .foregroundStyle(Theme.journal)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Theme.journal.opacity(0.14)))
                    }
                }
            }

            Spacer(minLength: 0)

            Menu {
                Button {
                    editor = MemoryEditorTarget(mode: .edit(fact))
                } label: {
                    Label("编辑", systemImage: "pencil")
                }

                Button {
                    MemoryHub.shared.setPinned(id: fact.id, pinned: !fact.pinned)
                    reload()
                } label: {
                    Label(fact.pinned ? "取消置顶" : "置顶", systemImage: "pin")
                }

                if fact.layer == .recentFocus {
                    Button {
                        MemoryHub.shared.promoteToLongTerm(id: fact.id)
                        reload()
                    } label: {
                        Label("升级为长期偏好", systemImage: "arrow.up.circle")
                    }
                }

                Divider()

                Button(role: .destructive) {
                    MemoryHub.shared.forget(id: fact.id)
                    reload()
                } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.gmIcon(13, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("记忆操作")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }

    private func metaText(_ fact: AssistantMemoryFact) -> String {
        var parts: [String] = [Format.relative(fact.lastTouched)]
        if fact.layer == .recentFocus, let expiresAt = fact.expiresAt {
            let days = max(0, Calendar.current.dateComponents([.day], from: Date(), to: expiresAt).day ?? 0)
            parts.append("还有 \(days) 天淡出")
        }
        return parts.joined(separator: " · ")
    }
}

private struct LayerChip: View {
    let layer: AssistantMemoryFact.Layer
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: layer.symbol)
                .font(.gmIcon(9, weight: .semibold))
            Text("\(layer.title) \(count)")
                .font(.gmMeta.weight(.medium))
        }
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Theme.secondaryText.opacity(0.10)))
    }
}

/// 新增 / 编辑记忆的小弹层
private struct MemoryEditorSheet: View {
    let target: MemoryContent.MemoryEditorTarget.Mode
    let onSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @State private var layer: AssistantMemoryFact.Layer = .longTerm
    @State private var kind: AssistantMemoryFact.Kind = .preference
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("一句话，例如：用户常驻上海 / 最近在准备面试", text: $text, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section {
                    Picker("归属", selection: $layer) {
                        ForEach(AssistantMemoryFact.Layer.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    if layer != .patterns {
                        Picker("类型", selection: $kind) {
                            Text("偏好").tag(AssistantMemoryFact.Kind.preference)
                            Text("人物").tag(AssistantMemoryFact.Kind.person)
                            Text("事件").tag(AssistantMemoryFact.Kind.event)
                        }
                    }
                } footer: {
                    Text(layer == .recentFocus ? "近期惦记默认 7 天后自动淡出，之后可升级为长期偏好。" : "长期偏好会一直带入对话；行为规律由鲸自己归纳。")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private var title: String {
        switch target {
        case .add: return "新增记忆"
        case .edit: return "编辑记忆"
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if case .edit(let fact) = target {
            text = fact.text
            layer = fact.layer
            kind = fact.kind
        }
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch target {
        case .add:
            MemoryHub.shared.addMemory(trimmed, kind: layer == .patterns ? .event : kind, layer: layer)
        case .edit(let fact):
            MemoryHub.shared.updateMemory(id: fact.id, text: trimmed)
        }
        onSave()
        dismiss()
    }
}