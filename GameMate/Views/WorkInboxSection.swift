import SwiftUI

/// 同一待确认列表在今天和行动展示，真正写入仍由 WorkComposer 完成。
struct WorkInboxSection: View {
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var inbox = WorkInbox.shared
    @State private var reviewing: WorkDraft?
    @State private var dropping: WorkDraft?
    @State private var saved: WorkTopic?
    @State private var opened: WorkTopic?
    @State private var expanded = false

    var body: some View {
        if !inbox.pending.isEmpty || inbox.hasIssue || saved != nil {
            VStack(alignment: .leading, spacing: 10) {
                if let issue = inbox.issue {
                    Label(issue, systemImage: "exclamationmark.triangle").font(.subheadline)
                }
                if !inbox.pending.isEmpty {
                    Label("待确认 \(inbox.pending.count)", systemImage: "tray.full.fill")
                        .font(.headline).foregroundStyle(Color.accentColor)
                    ForEach(Array(inbox.pending.prefix(expanded ? inbox.pending.count : 3))) { draft in
                        HStack {
                            Button { reviewing = draft } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: draft.fromVoice ? "phone.fill" : "bubble.left.fill")
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(label(for: draft)).lineLimit(2).font(.body)
                                        Text(detail(for: draft)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            Button(role: .destructive) { dropping = draft } label: {
                                Image(systemName: "trash").frame(width: 44, height: 44)
                            }.accessibilityLabel("删除待确认安排")
                        }.buttonStyle(.plain)
                    }
                    if inbox.pending.count > 3 {
                        Button(expanded ? "收起" : "查看全部待确认安排") { expanded.toggle() }.buttonStyle(.borderless)
                    }
                }
                if let saved, WorkGroup.collect(tasks: todos.items, entries: diary.entries).contains(where: { $0.id == saved.id }) {
                    HStack {
                        Button { opened = saved } label: {
                            Label("查看「\(saved.title)」", systemImage: "checkmark.circle.fill").lineLimit(1)
                        }
                        Spacer()
                        Button { self.saved = nil } label: { Image(systemName: "xmark").frame(width: 44,height: 44) }
                            .accessibilityLabel("关闭保存提示")
                    }.buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            .sheet(item: $reviewing) { draft in
                WorkComposer(draft, onSave: { receipt, topic in
                    if let ref = draft.message, let note = draft.receiptMessage(receipt, topic: topic) {
                        assistant.recordLocalWork(note, in: ref.conversationID, clearDraft: false)
                    }
                    saved = topic
                    Haptics.success()
                })
            }
            .sheet(item: $opened) { WorkDetailView(topic: $0) }
            .confirmationDialog("删除这份待确认安排？", isPresented: Binding(
                get: { dropping != nil }, set: { if !$0 { dropping = nil } }
            ), titleVisibility: .visible, presenting: dropping) { draft in
                Button("删除草稿", role: .destructive) { inbox.discard(draft.id) }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func label(for draft: WorkDraft) -> String {
        if draft.wantsTasks != false,
           let first = draft.tasks.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return first
        }
        return "日记草稿"
    }

    private func detail(for draft: WorkDraft) -> String {
        var pieces = [draft.fromVoice ? "实时对话" : "问鲸"]
        if let topic = draft.deferred ? draft.selectedTopic : draft.source?.topic { pieces.append(topic.title) }
        if draft.wantsTasks != false, let due = draft.due {
            pieces.append(due.formatted(.dateTime.month().day().hour().minute()))
        }
        if draft.wantsDiary ?? !draft.journal.isEmpty { pieces.append("含日记") }
        return pieces.joined(separator: " · ")
    }
}

struct WorkMemorySection: View {
    let group: WorkGroup
    @State private var inbox = WorkInbox.shared
    @State private var editing = false
    @State private var forgetting = false
    private var memory: WorkMemory? { inbox.memories.first { $0.id == group.id } }

    var body: some View {
        Section {
            if let memory {
                Text(memory.note)
            }
            Button(memory == nil ? "记住这件事" : "编辑记忆", systemImage: "brain.head.profile") {
                editing = true
            }
            if memory != nil {
                Button("忘记这条记忆", role: .destructive) { forgetting = true }
            }
            if let issue = inbox.issue { Text(issue).font(.footnote) }
        } header: { Text("事项记忆") } footer: {
            Text("再次围绕这件事问鲸时，会结合你保存的要点和最新进度。完成状态自动更新，不会写进固定要点。")
        }
        .sheet(isPresented: $editing) {
            WorkMemoryEditor(topic: group.topic, initial: memory?.note ?? "")
        }
        .confirmationDialog("忘记这条事项记忆？", isPresented: $forgetting, titleVisibility: .visible) {
            Button("忘记", role: .destructive) { inbox.forget(group.id) }
        }
    }
}

private struct WorkMemoryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var issue: String?
    let topic: WorkTopic

    init(topic: WorkTopic, initial: String) {
        self.topic = topic
        _text = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("例如，评审前先做两版配色对比", text: $text, axis: .vertical).lineLimit(4...10)
                    Text("\(text.count)/400").font(.caption).foregroundStyle(.secondary)
                    if let issue { Text(issue).foregroundStyle(.red) }
                } header: { Text(topic.title) } footer: {
                    Text("要点保存在本机。在此事项内使用模型时，会随问题发送给所选模型。可在记忆与规则中删除。")
                }
            }
            .navigationTitle("事项记忆").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if WorkInbox.shared.remember(topic, note: text) { dismiss() }
                        else { issue = WorkInbox.shared.issue }
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > 400)
                }
            }
        }
    }
}

struct WorkMemoryLibrary: View {
    @State private var inbox = WorkInbox.shared
    @State private var editing: WorkMemory?
    @State private var forgetting: WorkMemory?

    var body: some View {
        if !inbox.memories.isEmpty || inbox.hasIssue {
            VStack(alignment: .leading, spacing: 12) {
                Label("事项记忆", systemImage: "folder").font(.headline)
                if let issue = inbox.issue { Text(issue).font(.footnote) }
                ForEach(inbox.memories) { memory in
                    HStack {
                        Button { editing = memory } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(memory.topic.title).font(.headline)
                                Text(memory.note).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                        Button(role: .destructive) { forgetting = memory } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }.accessibilityLabel("忘记「\(memory.topic.title)」")
                    }
                }
            }.padding(16).mistPanel(cornerRadius: 20)
            .sheet(item: $editing) { WorkMemoryEditor(topic: $0.topic, initial: $0.note) }
            .confirmationDialog("忘记这条事项记忆？", isPresented: Binding(
                get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }
            ), titleVisibility: .visible, presenting: forgetting) { memory in
                Button("忘记", role: .destructive) { inbox.forget(memory.id) }
            }
        }
    }
}
