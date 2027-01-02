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
        let source = links.compactMap(\.source).first { $0.url != nil || $0.storyID != nil || $0.documentID != nil }
        return AskContext(tab: tab, pageDetail: "事项", itemTitle: source?.title ?? topic.title, itemURL: source?.url,
                          todoTitle: remaining.first?.title, workTopic: topic,
                          itemDocumentID: source?.documentID, itemStoryID: source?.storyID)
    }

    func recentConversation(in metas: [ConversationMeta]) -> UUID? {
        let linked = Set(messages.map(\.conversationID))
        return metas.filter { meta in
            if let id = meta.workTopicID { return id == topic.id }
            return linked.contains(meta.id)
        }.max { $0.updatedAt < $1.updatedAt }?.id
    }
}

enum ActionWindow: String, CaseIterable, Identifiable {
    case today = "今天", tomorrow = "明天", later = "以后", unscheduled = "未排期"
    var id: Self { self }

    static func window(for item: TodoItem, now: Date, calendar: Calendar = .current) -> Self {
        guard let due = item.dueDate else { return .unscheduled }
        let today = calendar.startOfDay(for: now)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
              let later = calendar.date(byAdding: .day, value: 2, to: today) else { return .today }
        if due < tomorrow { return .today }
        return due < later ? .tomorrow : .later
    }

    func defaultDue(now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .today:
            let hourLater = now.addingTimeInterval(3600)
            return calendar.isDate(hourLater, inSameDayAs: now) ? hourLater : now
        case .tomorrow, .later:
            let day = calendar.date(byAdding: .day, value: self == .tomorrow ? 1 : 2, to: now) ?? now
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)
        case .unscheduled: return nil
        }
    }
}

private struct WorkSummary: View {
    let group: WorkGroup
    var body: some View {
        let total = group.tasks.count
        let finished = group.completedTasks.count
        HStack(spacing: 12) {
            if let story = group.links.compactMap({ $0.source?.offlineArticle }).first {
                WhaleCover(index: story.id)
                    .frame(width: 48, height: 50).clipShape(RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(group.topic.title).font(.headline).lineLimit(2)
                Text("\(finished)/\(total) 已完成 · \(group.messages.count) 次问答 · \(group.entries.count) 篇日记")
                    .font(.caption).foregroundStyle(.secondary)
                if total > 0 {
                    ProgressView(value: Double(finished), total: Double(total)).tint(.blue)
                        .accessibilityLabel("事项进度")
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }.multilineTextAlignment(.leading).contentShape(Rectangle())
    }
}

private struct WorkTaskRow: View {
    @Environment(TodoStore.self) private var todos
    @State private var deleting = false
    @State private var linkedTopic: WorkTopic?
    let item: TodoItem
    var compact = false
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button { todos.toggle(item); Haptics.selection() } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(item.isDone ? Color.blue : Color(uiColor: .tertiaryLabel))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(item.isDone ? "恢复待办" : "完成待办")
            Button(action: edit) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).lineLimit(3).strikethrough(item.isDone)
                            .foregroundStyle(item.isDone ? Color.secondary : .primary)
                        if !compact {
                            if !item.notes.isEmpty {
                                Text(item.notes).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                            if !subtitle.isEmpty {
                                Text(subtitle).font(.caption).foregroundStyle(item.isOverdue ? Color.red : Color.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 3)
                    if compact && item.isFlagged { Image(systemName: "flag.fill").foregroundStyle(.orange).accessibilityLabel("已标旗") }
                    if compact, let date = item.dueDate {
                        Text(date, format: .dateTime.hour().minute())
                            .font(.subheadline).foregroundStyle(item.isOverdue ? Color.red : Color.secondary)
                    }
                }.multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
            }
            if !compact && !item.isDone {
                Button(action: toggleFlag) {
                    Image(systemName: item.isFlagged ? "flag.fill" : "flag")
                        .font(.body)
                        .foregroundStyle(item.isFlagged ? Color.orange : Color.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(item.isFlagged ? "移除旗标" : "添加旗标")
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("删除", systemImage: "trash", role: .destructive) { deleting = true }
            flagButton.tint(.orange)
        }
        .sheet(item: $linkedTopic) { WorkDetailView(topic: $0, origin: "行动") }
        .contextMenu {
            if let topic = item.workLink?.topic {
                Button("查看关联事项", systemImage: "folder") { linkedTopic = topic }
            }
            Button("编辑", systemImage: "pencil", action: edit)
            flagButton
            Button(item.isDone ? "恢复待办" : "完成", systemImage: "checkmark.circle") { todos.toggle(item) }
            Button("删除", systemImage: "trash", role: .destructive) { deleting = true }
        }
        .confirmationDialog("删除「\(item.title)」？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                guard let index = todos.items.firstIndex(where: { $0.id == item.id }) else { return }
                var previous = todos.items[index]
                previous.calendarEventID = nil
                todos.remove(id: item.id)
                ActionReceiptStore.shared.record(action: "todo.delete", target: item.title,
                    summary: "删除待办「\(item.title)」", payload: .restoreTodo(previous, index: index))
            }
            Button("取消", role: .cancel) {}
        }
    }
    private var flagButton: some View {
        Button(item.isFlagged ? "移除旗标" : "添加旗标",
               systemImage: item.isFlagged ? "flag.slash" : "flag", action: toggleFlag)
    }
    private func toggleFlag() {
        guard var current = todos.items.first(where: { $0.id == item.id }) else { return }
        current.isFlagged.toggle()
        todos.update(current)
        Haptics.selection()
    }
    private var subtitle: String {
        var details: [String] = []
        if let due = item.dueDate {
            details.append(Calendar.current.isDateInToday(due) ? due.formatted(date: .omitted, time: .shortened) : Format.zhDateTime(due))
        }
        if let topic = item.workLink?.topic { details.append(topic.title) }
        else if item.workLink?.message != nil { details.append("来自鲸的回答") }
        return details.joined(separator: " · ")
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
    @State private var directory = false

    var body: some View {
        let group = WorkGroup.current(tasks: todos.items, entries: diary.entries)
        let today = todos.todayItems
        VStack(alignment: .leading, spacing: 12) {
            WorkInboxSection()
            HStack {
                Text(group?.remaining.isEmpty == true ? "最近事项" : "继续推进").font(.title3.bold())
                Spacer()
                Button { directory = true } label: {
                    HStack(spacing: 4) {
                        Text("全部事项")
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.font(.subheadline)
                }
                    .frame(minHeight: 44)
            }
            VStack(spacing: 12) {
                if let group {
                    Button { opened = group.topic } label: { WorkSummary(group: group) }.buttonStyle(.plain)
                } else {
                    Button("创建第一个事项", systemImage: "folder.badge.plus") { adding = true }
                }
                Divider()
                HStack {
                    if let next = group?.remaining.first {
                        Text("下一步  " + next.title).font(.subheadline).lineLimit(2)
                    } else if let group, !group.tasks.isEmpty {
                        Label("全部完成", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.subheadline)
                    }
                    Spacer(minLength: 4)
                    Button("问鲸", systemImage: "sparkles") {
                        if let group { AppRouter.shared.openAsk(seed: askAboutWork(group, from: "今天")) }
                        else { AppRouter.shared.openAsk(context: AskContext(tab: "今天")) }
                    }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            }
            .padding(16).whaleCard()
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
                    WorkTaskRow(item: item, compact: true) { editing = item }
                }
                if today.count > 3 {
                    Button("查看全部待办") { WorkReviewRoute.shared.showToday() }
                        .frame(minHeight: 44)
                }
            }
            .padding(16).whaleCard()
        }
        .sheet(item: $opened) { WorkDetailView(topic: $0, origin: "今天") }
        .sheet(isPresented: $directory) { WorkDirectoryView() }
        .sheet(item: $editing) { TodoEditorView(item: $0) }
        .sheet(isPresented: $adding) { WorkComposer(WorkDraft(due: ActionWindow.today.defaultDue(now: Date()))) }
    }
}

struct WorkDirectoryView: View {
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var adding = false

    private var groups: [WorkGroup] {
        WorkGroup.collect(tasks: todos.items, entries: diary.entries).filter { group in
            query.isEmpty || group.topic.title.localizedCaseInsensitiveContains(query) ||
            group.tasks.contains { $0.title.localizedCaseInsensitiveContains(query) || $0.notes.localizedCaseInsensitiveContains(query) } ||
            group.entries.contains { $0.text.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if groups.isEmpty {
                    ContentUnavailableView("没有匹配的事项", systemImage: "folder", description: Text("新建事项，或在待办、日记编辑器中关联已有记录。"))
                }
                ForEach(groups) { group in
                    NavigationLink(value: group.topic) { WorkSummary(group: group).padding(.vertical, 4) }
                }
            }
            .navigationTitle("全部事项")
            .searchable(text: $query, prompt: "事项、待办或日记")
            .navigationDestination(for: WorkTopic.self) { topic in
                WorkDetailView(topic: topic, exitDirectory: { dismiss() })
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("新建事项", systemImage: "plus") { adding = true } }
            }
        }
        .sheet(isPresented: $adding) { WorkComposer(WorkDraft()) }
    }
}

struct WorkDashboardView: View {
    @Environment(TodoStore.self) private var todos
    @State private var router = AppRouter.shared
    @State private var window = ActionWindow.today
    @State private var now = Date()
    @State private var editing: TodoItem?
    @State private var plan: WorkDraft?
    @State private var calendar = false
    @State private var directory = false
    @State private var done = false

    private func tasks(_ span: ActionWindow) -> [TodoItem] {
        todos.active.filter { ActionWindow.window(for: $0, now: now) == span }
    }
    private var title: String {
        switch window {
        case .today, .tomorrow: return (window.defaultDue(now: now) ?? now).formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN")))
        case .later: return "以后的安排"
        case .unscheduled: return "未排期"
        }
    }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("行动").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("全部事项") { directory = true }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
            Picker("日期", selection: $window) {
                ForEach(ActionWindow.allCases) { span in
                    let count = tasks(span).count
                    Text(count > 0 ? "\(span.rawValue) \(count)" : span.rawValue).tag(span)
                }
            }.pickerStyle(.segmented).sensoryFeedback(.selection, trigger: window)
            WorkInboxSection()
            HStack {
                Button { calendar = true } label: {
                    HStack(spacing: 6) {
                        Text(title).font(.title3.bold())
                        Image(systemName: "calendar").font(.subheadline)
                    }
                }.foregroundStyle(.primary).accessibilityLabel("待办周历")
                Spacer()
                Button("帮我安排", systemImage: "sparkles") {
                    let names = tasks(window).prefix(12).map(\.title).joined(separator: "、")
                    let prompt = "帮我安排\(window.rawValue)的待办，按轻重缓急建议时间和下一步。" + (names.isEmpty ? "" : "\n\(names)")
                    router.openAsk(prompt: prompt, context: AskContext(tab: "行动", pageDetail: window.rawValue), autoSend: false)
                }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
        }.padding(.top, 6)
    }

    var body: some View {
        let active = tasks(window)
        VStack(alignment: .leading, spacing: 0) {
            List {
                controls.buttonStyle(.borderless).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                Section {
                    if active.isEmpty {
                        Label("暂无待办", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    }
                    ForEach(active) { item in
                        WorkTaskRow(item: item) { editing = item }.padding(.vertical, 3)
                    }
                }
                if !todos.completed.isEmpty {
                    Section {
                        DisclosureGroup("已完成 \(todos.completed.count)", isExpanded: $done) {
                            ForEach(todos.completed) { item in
                                WorkTaskRow(item: item) { editing = item }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(12)
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollContentBackground(.hidden)
            HStack {
                Button("新建待办", systemImage: "plus.circle") {
                    plan = WorkDraft(due: window.defaultDue(now: now))
                }
                .font(.headline).frame(minHeight: 50)
                Spacer()
                if !todos.completed.isEmpty {
                    Button("查看足迹", systemImage: "checkmark.circle") {
                        WorkReviewRoute.shared.showCompleted()
                    }.font(.subheadline).frame(minHeight: 50)
                }
            }.padding(.horizontal, 20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .sheet(item: $editing) { TodoEditorView(item: $0) }
        .sheet(item: $plan) { WorkComposer($0) }
        .sheet(isPresented: $directory) { WorkDirectoryView() }
        .sheet(isPresented: $calendar) { LegacyTodoListView() }
        .onChange(of: WorkReviewRoute.shared.today, initial: true) { _, requested in
            guard requested else { return }
            WorkReviewRoute.shared.today = false
            window = .today
            done = false
        }
        .onAppear { locate() }
        .onChange(of: router.pendingWorkTodoID) { _, _ in locate() }
        .onChange(of: router.tab) { _, _ in locate() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in now = Date() }
    }
    private func locate() {
        now = Date()
        guard router.tab == .actions, let id = router.pendingWorkTodoID else { return }
        router.pendingWorkTodoID = nil
        editing = todos.items.first { $0.id == id }
        if let editing { window = ActionWindow.window(for: editing, now: now) }
    }
}

struct WorkDetailView: View {
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(\.dismiss) private var dismiss
    let topic: WorkTopic
    var origin = "行动"
    var exitDirectory: (() -> Void)? = nil
    @State private var editing: TodoItem?
    @State private var journal: DiaryEntry?
    @State private var message: WorkMessageRef?
    @State private var plan: WorkDraft?

    @State private var reading: WhaleStory?

    private func leave() {
        if let exitDirectory { exitDirectory() } else { dismiss() }
    }

    var body: some View {
        Group {
            if exitDirectory == nil { NavigationStack { detail } }
            else { detail }
        }
        .sheet(item: $plan) { WorkComposer($0) }
        .sheet(item: $editing) { TodoEditorView(item: $0) }
        .sheet(item: $journal) { DiaryPreviewView(entry: $0) }
        .sheet(item: $reading) { item in
            WhaleReadingSheet(item: item.news, category: item.category, leaveParent: leave)
        }
        .sheet(item: $message) { WorkMessageView(reference: $0) }
    }

    private var detail: some View {
        let group = WorkGroup.collect(tasks: todos.items, entries: diary.entries).first { $0.id == topic.id }
        return List {
                if let group {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.topic.title).font(.title.bold())
                            Text("已完成 \(group.completedTasks.count) / \(group.tasks.count) 项")
                                .font(.subheadline).foregroundStyle(.secondary)
                            ProgressView(value: Double(group.completedTasks.count), total: Double(max(group.tasks.count, 1)))
                            if let next = group.remaining.first { Text("下一步 · \(next.title)").font(.subheadline) }
                        }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                    ForEach(WhaleStory.collection.filter { story in
                        group.links.contains { $0.source?.storyID == story.id }
                    }) { story in
                        Button { reading = story } label: { Label("原文 · " + story.title, systemImage: "newspaper") }
                    }
                    if !group.sources.isEmpty {
                        Section {
                            ForEach(group.sources, id: \.url) { source in
                                if let url = source.url {
                                    Link(destination: url) {
                                        Label("原文 · " + (source.title ?? url.absoluteString), systemImage: "link").lineLimit(2)
                                    }
                                }
                            }
                        }
                    }
                    Section("待办") {
                        ForEach(group.remaining) { item in WorkTaskRow(item: item) { editing = item } }
                        Button("添加下一步", systemImage: "plus.circle") {
                            plan = WorkDraft(source: WorkSource(topic: group.topic))
                        }
                        if !group.completedTasks.isEmpty {
                            ForEach(group.completedTasks) { item in WorkTaskRow(item: item) { editing = item } }
                        }
                    }
                    if !group.messages.isEmpty {
                        Section("问答 \(group.messages.count)") {
                            ForEach(group.messages) { ref in
                                Button { message = ref } label: { WorkMessagePreview(reference: ref) }
                            }
                        }
                    }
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
                    WorkMemorySection(group: group)
                } else {
                    Text("这里已没有关联的记录。").foregroundStyle(.secondary)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let group {
                    HStack {
                        Button {
                            let seed = askAboutWork(group, from: origin)
                            leave()
                            AppRouter.shared.openAsk(seed: seed)
                        } label: {
                            Label("围绕这件事问鲸", systemImage: "sparkles")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 46)
                                .foregroundStyle(.white).background(Color.blue, in: Capsule())
                        }
                        Button {
                            leave()
                            let context = group.askContext(from: origin)
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 400_000_000)
                                AppRouter.shared.requestCall(context: context)
                            }
                        } label: {
                            Image(systemName: "phone").font(.title3).frame(width: 48, height: 48)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                        }.accessibilityLabel("围绕这件事通话")
                    }.padding(.horizontal, 18).padding(.vertical, 10).background(.regularMaterial)
                }
            }
            .navigationTitle("事项详情").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { leave() } } }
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
