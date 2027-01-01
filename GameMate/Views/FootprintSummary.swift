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

struct FootprintSummary: View {
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var opened: WorkTopic?
    @State private var standalone: TodoItem?
    @State private var expanded = false

    var body: some View {
        let recent = WorkCompletion.recent(tasks: todos.items, entries: diary.entries)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近完成").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("全部待办") { AppRouter.shared.select(.actions) }
                    .font(.subheadline).frame(minHeight: 44)
            }
            if recent.isEmpty {
                Text("完成待办后，可以在这里回顾进度。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(recent.prefix(expanded ? recent.count : 3)) { record in
                Divider()
                completionRow(record)
            }
            if recent.count > 3 {
                Button(expanded ? "收起" : "显示全部 \(recent.count) 条") { expanded.toggle() }
                    .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .mistPanel(cornerRadius: MistMetric.cardRadius)
        .sheet(item: $opened) { WorkDetailView(topic: $0, origin: "足迹") }
        .sheet(item: $standalone) { TodoEditorView(item: $0) }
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

/// 这里直接用资料库的可观察列表，全文搜索、导入与删除仍由现有管理页处理。
struct FootprintLibrary: View {
    let openLibrary: () -> Void
    let openDocument: (KnowledgeDocument) -> Void
    @State private var library = KnowledgeLibrary.shared
    @State private var query = ""
    @State private var loaded = false

    private var matches: [KnowledgeDocument] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return library.documents }
        return library.documents.filter {
            $0.title.localizedCaseInsensitiveContains(text) ||
            $0.sourceKind.title.localizedCaseInsensitiveContains(text) ||
            $0.summary.localizedCaseInsensitiveContains(text)
        }
    }

    var body: some View {
        let documents = matches
        HStack {
            Text("资料 \(documents.count)").font(.headline)
            Spacer()
            Button("导入与管理", action: openLibrary).frame(minHeight: 44)
        }
        .task {
            await library.reload()
            loaded = true
        }
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索标题、来源或摘要", text: $query)
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("清空搜索")
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 12)
        .mistPanel(cornerRadius: 14)

        if let notice = library.recoveryNotice ?? library.lastError {
            Text(notice).font(.footnote).foregroundStyle(.secondary)
        }
        if documents.isEmpty {
            if !loaded {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                Text(query.isEmpty ? "收藏的资料和保存的回答会出现在这里。" : "没有匹配的资料。")
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(documents) { document in
            Button { openDocument(document) } label: {
                HStack(spacing: 12) {
                    Image(systemName: document.sourceKind.symbol).foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(document.title).font(.headline).lineLimit(2)
                        Text("\(document.sourceKind.title) · \(document.createdAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(14)
                .mistPanel(cornerRadius: MistMetric.cardRadius)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
