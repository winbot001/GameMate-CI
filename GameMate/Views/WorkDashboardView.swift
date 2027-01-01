import SwiftUI

extension WorkGroup {
    var completedTasks: [TodoItem] {
        tasks.filter(\.isDone).sorted {
            ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt)
        }
    }

    static func current(tasks: [TodoItem], entries: [DiaryEntry]) -> WorkGroup? {
        collect(tasks: tasks, entries: entries).first
    }

    func askContext(from tab: String) -> AskContext {
        AskContext(tab: tab, pageDetail: "事项", itemTitle: topic.title, itemURL: sources.first?.url,
                   todoTitle: remaining.first?.title, workTopic: topic)
    }

    func recentConversation(in metas: [ConversationMeta]) -> UUID? {
        let linked = Set(messages.map(\.conversationID))
        return metas.filter { meta in
            if let id = meta.workTopicID { return id == topic.id }
            return linked.contains(meta.id)
        }.max { $0.updatedAt < $1.updatedAt }?.id
    }
}

private struct WorkSummary: View {
    let group: WorkGroup
    var showsDisclosure = true

    var body: some View {
        let total = group.tasks.count
        let finished = group.completedTasks
        let next = group.remaining.first
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                Text(group.topic.title).font(.headline).lineLimit(2)
                Spacer()
                if showsDisclosure {
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text("\(group.messages.count) 条消息 · \(group.entries.count) 篇日记")
                .font(.caption).foregroundStyle(.secondary)
            if total > 0 {
                HStack {
                    ProgressView(value: Double(finished.count), total: Double(total))
                        .accessibilityLabel("事项进度")
                    Text("\(finished.count)/\(total) 已完成")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if let recent = finished.first {
                Label(recent.title, systemImage: "checkmark.circle.fill")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    .accessibilityLabel("最近完成，\(recent.title)")
            }
            if let next {
                Text("下一步  \(next.title)").font(.subheadline.weight(.medium)).lineLimit(2)
            } else {
                Text(total == 0 ? "尚未添加待办" : "全部完成")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct WorkTaskRow: View {
    @Environment(TodoStore.self) private var todos
    let item: TodoItem
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button { todos.toggle(item) } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(item.isDone ? Color.accentColor : Color.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(item.isDone ? "恢复待办" : "完成待办")
            Button(action: edit) {
                HStack {
                    Text(item.title).lineLimit(2).strikethrough(item.isDone)
                    Spacer()
                    if let date = item.dueDate {
                        Text(date, format: .dateTime.month().day().hour().minute())
                            .font(.caption).foregroundStyle(item.isOverdue ? Color.red : Color.secondary)
                    }
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }
}

@MainActor
func askAboutWork(_ group: WorkGroup, from tab: String = "行动") -> AskSeed {
    AskSeed(prompt: nil, context: group.askContext(from: tab),
            conversationID: group.recentConversation(in: ConversationStore.shared.metas))
}

struct WorkTodaySection: View {
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var opened: WorkTopic?
    @State private var editing: TodoItem?
    @State private var adding = false

    var body: some View {
        let group = WorkGroup.current(tasks: todos.items, entries: diary.entries)
        let today = todos.todayItems
        VStack(alignment: .leading, spacing: 12) {
            WorkInboxSection()
            HStack {
                Text(group?.remaining.isEmpty == true ? "最近事项" : "继续推进").font(.title3.bold())
                Spacer()
                Button("全部事项") { AppRouter.shared.select(.actions) }
                    .frame(minHeight: 44)
            }
            VStack(spacing: 12) {
                if let group {
                    Button { opened = group.topic } label: { WorkSummary(group: group) }.buttonStyle(.plain)
                } else {
                    Button("创建第一个事项", systemImage: "folder.badge.plus") { adding = true }
                }
                Divider()
                Button("问鲸", systemImage: "sparkles") {
                    if let group { AppRouter.shared.openAsk(seed: askAboutWork(group, from: "今天")) }
                    else { AppRouter.shared.openAsk(context: AskContext(tab: "今天")) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
            }
            .workCard()
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("今日待办").font(.headline)
                    Text("\(today.count)").foregroundStyle(.secondary)
                    Spacer()
                    Button { adding = true } label: {
                        Image(systemName: "plus.circle").font(.title2).frame(width: 44, height: 44)
                    }.accessibilityLabel("新增待办")
                }
                if today.isEmpty { Text("今天没有待办").foregroundStyle(.secondary) }
                ForEach(today.prefix(3)) { item in
                    WorkTaskRow(item: item) { editing = item }
                }
                if today.count > 3 {
                    Button("查看全部待办") { AppRouter.shared.select(.actions) }
                        .frame(minHeight: 44)
                }
            }
            .workCard()
        }
        .sheet(item: $opened) { WorkDetailView(topic: $0, origin: "今天") }
        .sheet(item: $editing) { TodoEditorView(item: $0) }
        .sheet(isPresented: $adding) { WorkComposer(WorkDraft(due: Date().addingTimeInterval(3600))) }
    }
}

private extension View {
    func workCard() -> some View {
        padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.055), radius: 9, y: 4)
    }
}

struct WorkDashboardView: View {
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var router = AppRouter.shared
    @State private var opened: WorkTopic?
    @State private var editing: TodoItem?
    @State private var adding = false
    @State private var calendar = false
    @State private var done = false
    @State private var query = ""

    var body: some View {
        let groups = WorkGroup.collect(tasks: todos.items, entries: diary.entries).filter(matches)
        let active = todos.active.filter(matches)
        let completed = todos.completed.filter(matches)
        NavigationStack {
            List {
                if query.isEmpty {
                    WorkInboxSection()
                        .buttonStyle(.borderless)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                Section("事项") {
                    if groups.isEmpty {
                        Text(query.isEmpty ? "把相关待办、对话和日记放进同一件事。" : "没有匹配的事项")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(groups) { group in
                        Button { opened = group.topic } label: { WorkSummary(group: group).padding(.vertical, 5) }
                            .buttonStyle(.plain)
                    }
                }
                taskSection("今天及逾期", active.filter { item in
                    guard let date = item.dueDate else { return false }
                    return date < Date() || Calendar.current.isDateInToday(date)
                })
                taskSection("稍后", active.filter { item in
                    guard let date = item.dueDate else { return false }
                    return date >= Date() && !Calendar.current.isDateInToday(date)
                })
                taskSection("未排期", active.filter { $0.dueDate == nil })
                if !completed.isEmpty {
                    DisclosureGroup("已完成 \(completed.count)", isExpanded: $done) { rows(completed) }
                }
            }
            .navigationTitle("行动")
            .searchable(text: $query, prompt: "事项、待办或日记")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("待办周历", systemImage: "calendar") { calendar = true }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("新建事项", systemImage: "plus") { adding = true }
                }
            }
        }
        .sheet(item: $opened) { WorkDetailView(topic: $0) }
        .sheet(item: $editing) { TodoEditorView(item: $0) }
        .sheet(isPresented: $adding) { WorkComposer(WorkDraft()) }
        .sheet(isPresented: $calendar) { LegacyTodoListView() }
        .onAppear { locate() }
        .onChange(of: router.pendingWorkTodoID) { _, _ in locate() }
        .onChange(of: router.tab) { _, _ in locate() }
    }

    private func locate() {
        guard router.tab == .actions, let id = router.pendingWorkTodoID else { return }
        router.pendingWorkTodoID = nil
        editing = todos.items.first { $0.id == id }
    }

    private func matches(_ task: TodoItem) -> Bool {
        query.isEmpty || task.title.localizedCaseInsensitiveContains(query) ||
            task.notes.localizedCaseInsensitiveContains(query)
    }

    private func matches(_ group: WorkGroup) -> Bool {
        query.isEmpty || group.topic.title.localizedCaseInsensitiveContains(query) ||
            group.tasks.contains(where: matches) ||
            group.entries.contains { $0.text.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder private func taskSection(_ label: String, _ tasks: [TodoItem]) -> some View {
        if !tasks.isEmpty { Section(label) { rows(tasks) } }
    }

    private func rows(_ tasks: [TodoItem]) -> some View {
        ForEach(tasks) { item in WorkTaskRow(item: item) { editing = item } }
    }
}

struct WorkDetailView: View {
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(\.dismiss) private var dismiss
    let topic: WorkTopic
    var origin = "行动"
    @State private var editing: TodoItem?
    @State private var journal: DiaryEntry?
    @State private var message: WorkMessageRef?
    @State private var plan: WorkDraft?

    var body: some View {
        let group = WorkGroup.collect(tasks: todos.items, entries: diary.entries).first { $0.id == topic.id }
        NavigationStack {
            List {
                if let group {
                    Section {
                        WorkSummary(group: group, showsDisclosure: false)
                        Button("继续问鲸", systemImage: "sparkles") {
                            let seed = askAboutWork(group, from: origin)
                            dismiss()
                            AppRouter.shared.openAsk(seed: seed)
                        }
                    }
                    Section("待办") {
                        ForEach(group.remaining) { item in WorkTaskRow(item: item) { editing = item } }
                        Button("添加下一步", systemImage: "plus.circle") {
                            plan = WorkDraft(source: WorkSource(topic: group.topic))
                        }
                        if !group.completedTasks.isEmpty {
                            DisclosureGroup("已完成 \(group.completedTasks.count)") {
                                ForEach(group.completedTasks) { item in WorkTaskRow(item: item) { editing = item } }
                            }
                        }
                    }
                    WorkMemorySection(group: group)
                    Section("日记") {
                        ForEach(group.entries) { entry in
                            Button { journal = entry } label: {
                                VStack(alignment: .leading) {
                                    Text(entry.title.isEmpty ? "图片日记" : entry.title).lineLimit(2)
                                    Text(entry.date, style: .date).font(.caption).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                        Button("写日记", systemImage: "square.and.pencil") {
                            plan = WorkDraft(source: WorkSource(topic: group.topic), journalOnly: true)
                        }
                    }
                    if !group.documents.isEmpty {
                        Section("资料库") {
                            ForEach(group.documents, id: \.documentID) { source in
                                if let id = source.documentID {
                                    NavigationLink(source.title ?? "打开资料") {
                                        KnowledgeDocumentDetailView(documentID: id)
                                    }
                                }
                            }
                        }
                    }
                    if !group.sources.isEmpty {
                        Section("原文") {
                            ForEach(group.sources, id: \.url) { source in
                                if let url = source.url { Link(source.title ?? url.absoluteString, destination: url) }
                            }
                        }
                    }
                    if !group.messages.isEmpty {
                        Section("关联消息") {
                            ForEach(group.messages) { ref in
                                Button { message = ref } label: { WorkMessagePreview(reference: ref) }
                            }
                        }
                    }
                } else {
                    Text("这里已没有关联的记录。").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("事项详情").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .sheet(item: $plan) { WorkComposer($0) }
        .sheet(item: $editing) { TodoEditorView(item: $0) }
        .sheet(item: $journal) { DiaryEditorView(entry: $0) }
        .sheet(item: $message) { WorkMessageView(reference: $0) }
    }
}

private struct WorkMessagePreview: View {
    let reference: WorkMessageRef
    @State private var text = "查看消息"
    var body: some View {
        Label(text, systemImage: "bubble.left.and.bubble.right").lineLimit(2)
            .task(id: reference) {
                let records = ConversationStore.shared.messages(for: reference.conversationID)
                text = records.first { $0.id == reference.messageID }?.text ?? "来源消息已移除"
            }
    }
}

struct WorkMessageView: View {
    let reference: WorkMessageRef
    @Environment(\.dismiss) private var dismiss
    @State private var messages: [ChatMessage] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                if let index = messages.firstIndex(where: { $0.id == reference.messageID }) {
                    let message = messages[index]
                    VStack(alignment: .leading, spacing: 16) {
                        if message.role == .assistant, !message.isWorkReceipt,
                           let question = messages[..<index].last(where: { $0.role == .user }) {
                            Text(question.text).foregroundStyle(.secondary)
                        }
                        Text(message.text).textSelection(.enabled)
                        if let id = message.workSource?.documentID {
                            NavigationLink("查看资料库中的回答") { KnowledgeDocumentDetailView(documentID: id) }
                        }
                        Text(message.date, style: .date).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
                } else {
                    ContentUnavailableView("来源消息已移除", systemImage: "bubble.left")
                }
            }
            .navigationTitle("来源消息").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .task(id: reference) { messages = ConversationStore.shared.messages(for: reference.conversationID) }
    }
}
