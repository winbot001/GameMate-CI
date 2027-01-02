import SwiftUI

/// 从待办与事项即时投影。每个事项保留最近一次完成，独立待办不因同名而合并。
struct WorkCompletion: Identifiable {
    let item: TodoItem
    let group: WorkGroup?
    var id: UUID { item.id }

    static func recent(tasks: [TodoItem], entries: [DiaryEntry]) -> [WorkCompletion] {
        let groups = WorkGroup.collect(tasks: tasks, entries: entries)
        var results = groups.compactMap { group -> WorkCompletion? in
            guard let last = group.completedTasks.first else { return nil }
            return WorkCompletion(item: last, group: group)
        }
        results += tasks.filter { $0.isDone && $0.workLink?.topic == nil }
            .map { WorkCompletion(item: $0, group: nil) }
        return results.sorted {
            let lhs = $0.item.completedAt ?? $0.item.createdAt
            let rhs = $1.item.completedAt ?? $1.item.createdAt
            return lhs == rhs ? $0.id.uuidString < $1.id.uuidString : lhs > rhs
        }
    }
}

@MainActor @Observable
final class WorkReviewRoute {
    static let shared = WorkReviewRoute()
    var activity = false
    func showActivity() {
        activity = true
        AppRouter.shared.select(.notes)
    }

    var review = false
    var today = false

    func showCompleted() {
        review = true
        AppRouter.shared.select(.notes)
    }

    func showToday() {
        today = true
        AppRouter.shared.select(.actions)
    }
}

struct FootprintSummary: View {
    @State private var memoryTopic: WorkTopic?
    @State private var reading: WhaleStory?
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var opened: WorkTopic?
    @State private var standalone: TodoItem?
    @State private var expanded = false
    @State private var message: WorkMessageRef?
    @State private var entry: DiaryEntry?

    var body: some View {
        let recent = WorkCompletion.recent(tasks: todos.items, entries: diary.entries)
        HStack {
                Text("已完成").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Text("\(todos.completed.count) 项").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("今日待办") { WorkReviewRoute.shared.showToday() }
                    .font(.subheadline).frame(minHeight: 44)
            }
        VStack(alignment: .leading, spacing: 8) {
            if recent.isEmpty {
                Text("完成待办后，可以在这里回顾进度。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(recent.prefix(expanded ? recent.count : 3)) { record in
                if record.id != recent.first?.id { Divider() }
                completionRow(record)
            }
            if recent.count > 3 {
                Button(expanded ? "收起" : "显示全部 \(recent.count) 条") { expanded.toggle() }
                    .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .whaleCard()
        .sheet(item: $memoryTopic) { topic in
            WorkMemoryEditor(topic: topic, initial: WorkInbox.shared.memories.first { $0.id == topic.id }?.note ?? "")
        }
        .sheet(item: $message) { WorkMessageView(reference: $0) }
        .sheet(item: $entry) { DiaryPreviewView(entry: $0) }
        .sheet(item: $reading) { article in
            WhaleReadingSheet(item: article.news, category: article.category, cover: article.id)
        }
        .sheet(item: $opened) { WorkDetailView(topic: $0, origin: "足迹") }
        .sheet(item: $standalone) { TodoEditorView(item: $0) }

        if let linked = recent.first(where: { $0.group != nil }), let group = linked.group {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("关联记录").font(.headline)
                    Spacer()
                    Text(group.remaining.isEmpty ? "已完成" : "进行中").font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 3) {
                    let preferred = linked.item.workLink?.source
                    let article = preferred?.offlineArticle ?? (preferred?.url == nil ? group.links.compactMap { $0.source?.offlineArticle }.first : nil)
                    if let article {
                        Button { reading = article } label: { step("原文", icon: "newspaper") }
                        line
                    } else if let url = preferred?.url ?? group.sources.first?.url {
                        Link(destination: url) { step("原文", icon: "newspaper") }
                        line
                    }
                    if let ref = linked.item.workLink?.message ?? group.messages.first {
                        Button { message = ref } label: { step("鲸的回答", icon: "sparkles") }
                        line
                    }
                    Button { standalone = linked.item } label: { step("待办详情", icon: "checklist") }
                    line
                    Button {
                        if let latest = group.entries.first { entry = latest }
                        else { opened = group.topic }
                    } label: { step("足迹", icon: "book.fill") }
                }
                Divider()
                Button { opened = group.topic } label: {
                    Label(group.topic.title, systemImage: "folder").lineLimit(2).font(.subheadline)
                }
            }.padding(16).whaleCard()
        }
    }

    private var line: some View {
        Rectangle().fill(Color.secondary.opacity(0.35)).frame(height: 1).padding(.bottom, 20)
    }

    private func step(_ text: String, icon: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(.blue).font(.body)
                .frame(width: 42, height: 42).background(.blue.opacity(0.1), in: Circle())
            Text(text).font(.caption).foregroundStyle(.secondary)
        }.fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private func completionRow(_ record: WorkCompletion) -> some View {
        Button {
            if let group = record.group { opened = group.topic }
            else { standalone = record.item }
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.item.title).lineLimit(2)
                    if let date = record.item.completedAt {
                        Text(date, format: .dateTime.month().day().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let group = record.group {
                        let done = group.tasks.count - group.remaining.count
                        Text("\(group.topic.title) · \(done)/\(group.tasks.count) 已完成")
                            .font(.subheadline).lineLimit(2)
                        ProgressView(value: Double(done), total: Double(group.tasks.count))
                            .accessibilityLabel("事项进度")
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if let group = record.group {
            HStack {
                if let next = group.remaining.first {
                    Text("下一步  \(next.title)").lineLimit(2)
                } else {
                    Text("全部完成").foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button { memoryTopic = group.topic } label: {
                    Image(systemName: "brain.head.profile").frame(width: 44, height: 44)
                }
                .accessibilityLabel("事项记忆，\(group.topic.title)")
                Button("继续问鲸") {
                    AppRouter.shared.openAsk(seed: askAboutWork(group, from: "足迹"))
                }
                .frame(minHeight: 44)
                .accessibilityLabel("围绕\(group.topic.title)继续问鲸")
            }
            .font(.subheadline)
        }
    }
}

struct WhaleRecordSearch: View {
    @Binding var query: String
    let prompt: String
    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $query).submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
                }.accessibilityLabel("清空搜索")
            }
        }.padding(.horizontal, 13).frame(minHeight: 44)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct JournalRecordCard: View {
    @Environment(DiaryStore.self) private var diary
    let entry: DiaryEntry
    let open: () -> Void
    @State private var linked: WorkTopic?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "book").foregroundStyle(.purple)
                Text("日记 · \(entry.date.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    var changed = entry
                    changed.isStarred.toggle()
                    diary.update(changed)
                    Haptics.selection()
                } label: {
                    Image(systemName: entry.isStarred ? "star.fill" : "star")
                        .foregroundStyle(entry.isStarred ? Color.orange : Color.secondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(entry.isStarred ? "移除星标" : "添加星标")
            }
            Button(action: open) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.title.isEmpty ? "图片日记" : entry.title).font(.headline).lineLimit(2)
                    if !entry.bodyPreview.isEmpty {
                        Text(entry.bodyPreview).lineSpacing(4).lineLimit(3)
                    }
                    if let name = entry.images.first {
                        LocalThumbnailImage(path: DiaryImageStore.url(for: name).path, height: 130)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let url = entry.workLink?.source?.url {
                Divider()
                Link(destination: url) {
                    Label(entry.workLink?.source?.title ?? url.absoluteString, systemImage: "link")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            } else if let topic = entry.workLink?.topic {
                Divider()
                Button { linked = topic } label: {
                    Label(topic.title, systemImage: "folder").font(.subheadline).lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16).whaleCard()
        .sheet(item: $linked) { WorkDetailView(topic: $0, origin: "足迹") }
    }
}

struct FootprintLibrary: View {
    let openLibrary: () -> Void
    let openDocument: (KnowledgeDocument) -> Void
    @State private var library = KnowledgeLibrary.shared
    @State private var query = ""
    @State private var loaded = false
    @State private var directory = false
    @State private var filter: KnowledgeSourceKind?

    private var matches: [KnowledgeDocument] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return library.documents.filter { doc in
            guard filter == nil || doc.sourceKind == filter else { return false }
            return text.isEmpty || doc.title.localizedCaseInsensitiveContains(text) ||
                doc.sourceKind.title.localizedCaseInsensitiveContains(text) ||
                doc.summary.localizedCaseInsensitiveContains(text) ||
                doc.sourceURL?.localizedCaseInsensitiveContains(text) == true ||
                doc.tags.contains { $0.localizedCaseInsensitiveContains(text) }
        }
    }

    var body: some View {
        let documents = matches
        HStack {
            Button("全部事项", systemImage: "folder") { directory = true }
            Spacer()
            Button("导入与管理", action: openLibrary)
        }.font(.subheadline).frame(minHeight: 44)
            .sheet(isPresented: $directory) { WorkDirectoryView() }
            .task {
                await library.reload()
                loaded = true
            }
        HStack {
            WhaleRecordSearch(query: $query, prompt: "搜索原文和笔记")
            Menu {
                Picker("来源", selection: $filter) {
                    Text("全部来源").tag(KnowledgeSourceKind?.none)
                    ForEach(KnowledgeSourceKind.allCases) { source in
                        Label(source.title, systemImage: source.symbol).tag(Optional(source))
                    }
                }
            } label: {
                Image(systemName: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel("筛选来源")
        }
        if let notice = library.recoveryNotice ?? library.lastError {
            Text(notice).font(.footnote).foregroundStyle(.secondary)
        }
        if !loaded {
            ProgressView().frame(maxWidth: .infinity)
        } else {
            let originals = documents.filter { $0.sourceKind == .web || $0.sourceKind == .briefing }
            let answers = documents.filter { $0.sourceKind == .chatAnswer || $0.sourceKind == .note }
            let files = documents.filter { $0.sourceKind == .pdf || $0.sourceKind == .file }
            if filter != nil || !query.isEmpty {
                block(filter?.title ?? "匹配的资料", documents, emptyHint: "没有匹配的资料。")
            } else {
                block("收藏原文", originals, emptyHint: nil)
                block("鲸的笔记", answers, emptyHint: "在回答下方点「存资料」，就能在这里找回。")
                if !files.isEmpty { block("导入的文件", files, emptyHint: nil) }
            }
        }
    }

    @ViewBuilder private func block(_ title: String, _ docs: [KnowledgeDocument], emptyHint: String?) -> some View {
        HStack {
            Text(title).font(.title3.bold())
            Text("\(docs.count)").foregroundStyle(.secondary)
        }
        VStack(spacing: 0) {
            if docs.isEmpty {
                if let emptyHint {
                    Text(emptyHint).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(20)
                } else {
                    Button("去探索收藏文章") { AppRouter.shared.select(.discover) }
                        .frame(maxWidth: .infinity, minHeight: 56)
                }
            }
            ForEach(docs) { document in
                if document.id != docs.first?.id { Divider().padding(.leading, 52) }
                Button { openDocument(document) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: document.sourceKind.symbol).foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(document.title).font(.headline).lineLimit(2)
                            Text(document.sourceKind.title + " · " + document.dateText)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(14).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.whaleCard()
    }
}
