import SwiftUI

/// 开始写入前的临时状态。关闭表单不会创建事项、待办或日记。
struct WorkDraft: Identifiable, Codable {
    var id = UUID()
    var source: WorkSource?
    var message: WorkMessageRef?
    var tasks: [String] = [""]
    var due: Date?
    var journal = ""
    var fromComposer = false
    var journalOnly = false
    var fromVoice = false
    var deferred = false
    var selectedTopic: WorkTopic?
    var proposedName = ""
    var wantsTasks: Bool?
    var wantsDiary: Bool?
}

extension WorkDraft {
    init(intent: WorkIntent, source: WorkSource?, reference: WorkMessageRef?, voice: Bool = false) {
        self.init(source: source, message: reference, tasks: intent.task.isEmpty ? [] : [intent.task],
                  due: intent.due, journal: intent.journal, fromComposer: !voice,
                  journalOnly: intent.task.isEmpty, fromVoice: voice)
    }

    func receiptMessage(_ receipt: ActionReceipt, topic: WorkTopic) -> ChatMessage? {
        guard fromComposer, let message else { return nil }
        return ChatMessage(id: message.messageID, role: .assistant,
                           parts: [.text("「\(topic.title)」\(receipt.summary)")],
                           workSource: WorkSource(topic: topic, title: source?.title, url: source?.url,
                                                  receiptID: receipt.id, documentID: source?.documentID))
    }
}

struct WorkComposer: View {
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(\.dismiss) private var dismiss
    let draft: WorkDraft
    let onSave: (ActionReceipt, WorkTopic) -> Void
    let onDeferred: () -> Void
    @State private var topic: WorkTopic?
    @State private var title = ""
    private struct Line: Identifiable {
        let id = UUID()
        var text: String
    }
    @State private var tasks: [Line]
    @State private var includeTasks: Bool
    @State private var includeDiary: Bool
    @State private var date: Date
    @State private var scheduled: Bool
    @State private var journal: String
    @State private var errorText: String?
    @State private var prepared = false
    @State private var submitted = false

    init(_ draft: WorkDraft, onDeferred: @escaping () -> Void = {},
         onSave: @escaping (ActionReceipt, WorkTopic) -> Void = { _, _ in }) {
        self.draft = draft
        self.onSave = onSave
        self.onDeferred = onDeferred
        _tasks = State(initialValue: (draft.tasks.isEmpty ? [""] : draft.tasks).map { Line(text: $0) })
        _includeTasks = State(initialValue: draft.wantsTasks ?? !draft.journalOnly)
        _includeDiary = State(initialValue: draft.wantsDiary ?? (draft.journalOnly || !draft.journal.isEmpty))
        _scheduled = State(initialValue: draft.due != nil)
        _date = State(initialValue: draft.due ?? Date())
        _journal = State(initialValue: draft.journal)
    }

    private var groups: [WorkGroup] {
        WorkGroup.collect(tasks: todos.items, entries: diary.entries)
    }
    private var cleanTasks: [String] {
        includeTasks ? tasks.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) } : []
    }
    private var valid: Bool {
        (includeDiary || includeTasks) && !cleanTasks.contains("") &&
        (!includeDiary || !journal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
        (topic != nil || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !cleanTasks.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("所属事项", selection: $topic) {
                        Text("新建事项").tag(WorkTopic?.none)
                        ForEach(groups) { group in
                            Text(group.topic.title).tag(Optional(group.topic))
                        }
                        if let topic, !groups.contains(where: { $0.id == topic.id }) {
                            Text(topic.title).tag(Optional(topic))
                        }
                    }
                    if topic == nil {
                        TextField(includeTasks ? "事项名称，默认用首条待办" : "事项名称", text: $title)
                    }
                    if let url = draft.source?.url {
                        Link(draft.source?.title ?? url.absoluteString, destination: url).lineLimit(2)
                    }
                } footer: {
                    if draft.fromComposer || draft.fromVoice {
                        Text("确认后才会添加记录。选择「稍后确认」会在本机保留草稿，可从今天或行动继续。")
                    }
                }
                if draft.fromComposer || draft.fromVoice {
                    Button("稍后确认", systemImage: "clock", action: deferDraft)
                }
                Section {
                    Toggle("添加待办", isOn: $includeTasks)
                    if includeTasks {
                        ForEach($tasks) { $line in
                            HStack {
                                TextField("要做什么", text: $line.text, axis: .vertical)
                                if tasks.count > 1 {
                                    Button { let id = line.id; tasks.removeAll { $0.id == id } } label: {
                                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                                    }.buttonStyle(.borderless).accessibilityLabel("移除此待办")
                                }
                            }
                        }
                        Button("再加一条", systemImage: "plus.circle") { tasks.append(Line(text: "")) }
                        Toggle("安排时间", isOn: $scheduled)
                        if scheduled { DatePicker("截止", selection: $date) }
                    }
                }
                Section {
                    Toggle("写入日记", isOn: $includeDiary)
                    if includeDiary {
                        TextField("日记正文", text: $journal, axis: .vertical).lineLimit(4...12)
                    }
                } footer: {
                    Text("同一事项下，已有的同名同时间待办和今天相同的日记会自动跳过。")
                }
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
            .navigationTitle("确认安排").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认保存", action: save).disabled(!valid || submitted)
                }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                topic = draft.deferred ? draft.selectedTopic : WorkGroup.suggested(in: groups, source: draft.source, message: draft.message)
                title = draft.deferred ? draft.proposedName : (draft.source?.title ?? (draft.journalOnly ? "日记" : ""))
            }
        }
    }

    private func deferDraft() {
        var later = draft
        later.tasks = tasks.map(\.text)
        later.journal = journal
        later.due = scheduled ? date : nil
        later.selectedTopic = topic
        later.proposedName = title
        later.wantsTasks = includeTasks
        later.wantsDiary = includeDiary
        later.deferred = true
        guard WorkInbox.shared.stage(later) else {
            errorText = WorkInbox.shared.issue
            return
        }
        onDeferred()
        dismiss()
    }

    private func save() {
        guard valid, !submitted else { return }
        submitted = true
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = topic ?? WorkTopic(title: name.isEmpty ? (cleanTasks.first ?? "") : name)
        let batch = WorkBatch(id: draft.id, topic: target, source: draft.source, message: draft.message,
                              titles: cleanTasks, due: scheduled ? date : nil, journal: includeDiary ? journal : "")
        do {
            let receipt = try WorkCoordinator.commit(batch, todos: todos, diary: diary)
            WorkInbox.shared.discard(draft.id)
            onSave(receipt, target)
            dismiss()
        } catch {
            submitted = false
            errorText = error.localizedDescription
        }
    }
}

/// 原有待办和日记编辑器也能把旧数据归入新事项，保留原始出处。
struct WorkLinkField: View {
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Binding var link: WorkLink?
    @State private var creating = false
    @State private var name = ""
    @State private var showSource = false

    var body: some View {
        let groups = WorkGroup.collect(tasks: todos.items, entries: diary.entries)
        VStack(alignment: .leading, spacing: 10) {
            Menu {
                Button("新建事项", systemImage: "plus") { name = ""; creating = true }
                ForEach(groups) { group in
                    Button(group.topic.title) { select(group.topic) }
                }
                if link?.topic != nil {
                    Button("解除关联", role: .destructive) {
                        if link?.source != nil || link?.message != nil { link?.topic = nil }
                        else { link = nil }
                    }
                }
            } label: {
                Label(link?.topic?.title ?? "关联事项", systemImage: "folder").lineLimit(1)
            }
            if let reference = link?.message {
                Button("查看来源消息", systemImage: "bubble.left.and.bubble.right") { showSource = true }
                    .buttonStyle(.borderless)
                    .sheet(isPresented: $showSource) { WorkMessageView(reference: reference) }
            }
            if let source = link?.source, let url = source.url {
                Link(source.title ?? url.absoluteString, destination: url).lineLimit(1)
            }
        }
        .alert("新建事项", isPresented: $creating) {
            TextField("事项名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("关联") {
                let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { select(WorkTopic(title: text)) }
            }
        }
    }

    private func select(_ topic: WorkTopic) {
        if link?.topic?.id == topic.id { return }
        link = WorkLink(topic: topic, source: link?.source, message: link?.message)
    }
}
