import SwiftUI

struct WhaleSearch: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var library = KnowledgeLibrary.shared
    @State private var threads = ConversationStore.shared
    @State private var query = ""
    @State private var opened: WorkTopic?
    @State private var task: TodoItem?
    @State private var journal: DiaryEntry?
    @State private var article: KnowledgeDocument?
    @State private var briefing: BriefingItem?
    @FocusState private var typing: Bool

    private func match(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        let groups = WorkGroup.collect(tasks: todos.items, entries: diary.entries)
        let empty = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let topics = groups.filter { empty || match($0.topic.title) }
        let items = todos.items.filter { empty ? !$0.isDone : match($0.title) }
        let entries = diary.sorted.filter { empty || match($0.text) }
        let docs = library.documents.filter { empty || match($0.title + $0.summary) }
        let conversations = threads.metas.filter { empty || match($0.title + $0.preview) }
        let reports = BriefingInboxStore.shared.items.filter { empty || match($0.topicTitle + $0.cleanedMarkdownBody) }
        NavigationStack {
            List {
                if !topics.isEmpty {
                    Section("事项") {
                        ForEach(topics.prefix(empty ? 3 : topics.count)) { group in
                            row(group.topic.title, "folder") { opened = group.topic }
                        }
                    }
                }
                if !items.isEmpty {
                    Section("行动") {
                        ForEach(items.prefix(empty ? 3 : items.count)) { item in
                            row(item.title, item.isDone ? "checkmark.circle.fill" : "circle") { task = item }
                        }
                    }
                }
                if !conversations.isEmpty {
                    Section("对话") {
                        ForEach(conversations.prefix(empty ? 3 : conversations.count)) { meta in
                            row(meta.title, "bubble.left") {
                                dismiss()
                                AppRouter.shared.openAsk(seed: AskSeed(prompt: nil, conversationID: meta.id))
                            }
                        }
                    }
                }
                if !entries.isEmpty {
                    Section("日记") {
                        ForEach(entries.prefix(empty ? 3 : entries.count)) { entry in
                            row(entry.title.isEmpty ? entry.bodyPreview : entry.title, "book") { journal = entry }
                        }
                    }
                }
                if !docs.isEmpty {
                    Section("资料库") {
                        ForEach(docs.prefix(empty ? 3 : docs.count)) { doc in
                            row(doc.title, doc.sourceKind.symbol) { article = doc }
                        }
                    }
                }
                if !reports.isEmpty {
                    Section("简报") {
                        ForEach(reports.prefix(empty ? 3 : reports.count)) { report in
                            row(report.topicTitle, "newspaper") { briefing = report }
                        }
                    }
                }
                if topics.isEmpty && items.isEmpty && conversations.isEmpty && entries.isEmpty && docs.isEmpty && reports.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationTitle("搜索").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .safeAreaInset(edge: .top) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("事项、待办、对话、日记和资料", text: $query).focused($typing).submitLabel(.search)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 13))
                .padding(.horizontal, 16).padding(.vertical, 6)
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { typing = true }
            .sheet(item: $opened) { WorkDetailView(topic: $0, origin: "今天") }
            .sheet(item: $task) { TodoEditorView(item: $0) }
            .sheet(item: $journal) { DiaryEditorView(entry: $0) }
            .sheet(item: $article) { doc in NavigationStack { KnowledgeDocumentDetailView(documentID: doc.id, fallback: doc) } }
            .sheet(item: $briefing) { BriefingInboxView(initialItemID: $0.id) }
        }
    }

    private func row(_ text: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: icon).lineLimit(2).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }
}
