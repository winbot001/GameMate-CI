import SwiftUI
import UIKit

/// 日记保存后的只读预览：像一页排版好的日记，不再直接进编辑框。
struct DiaryPreviewView: View {
    @Environment(DiaryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private let entryID: UUID
    private let initial: DiaryEntry
    @State private var editing = false

    init(entry: DiaryEntry) {
        entryID = entry.id
        initial = entry
    }

    private var entry: DiaryEntry {
        store.entries.first { $0.id == entryID } ?? initial
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.title.isEmpty ? "无题" : entry.title)
                            .font(.title.bold())
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(dateLine)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                    }

                    Rectangle()
                        .fill(Theme.stroke.opacity(0.45))
                        .frame(height: 1)

                    if !bodyText.isEmpty {
                        Text(bodyText)
                            .font(.body)
                            .lineSpacing(7)
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }

                    if !entry.images.isEmpty {
                        imageGrid
                    }

                    RecordSourceLinks(link: entry.workLink)
                        .font(.subheadline)
                    Text("\(bodyText.count) 字")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .whaleCard()
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("日记预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        var changed = entry
                        changed.isStarred.toggle()
                        store.update(changed)
                    } label: {
                        Image(systemName: entry.isStarred ? "star.fill" : "star")
                            .foregroundStyle(entry.isStarred ? Color.orange : .secondary)
                    }.accessibilityLabel(entry.isStarred ? "移除星标" : "添加星标")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("编辑") { editing = true }
                }
            }
            .sheet(isPresented: $editing) {
                DiaryEditorView(entry: entry)
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private var bodyText: String {
        let lines = entry.text.components(separatedBy: .newlines)
        guard let titleIndex = lines.firstIndex(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) else {
            return ""
        }
        return lines
            .dropFirst(titleIndex + 1)
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
    }

    private var dateLine: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: entry.date)
    }

    private var imageGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 120), spacing: Space.s)],
            spacing: Space.s
        ) {
            ForEach(entry.images, id: \.self) { name in
                LocalThumbnailImage(
                    path: DiaryImageStore.url(for: name).path,
                    height: 140
                )
            }
        }
        .padding(.top, Space.xs)
    }
}


/// 事项选择器只接收归属。原始出处单独只读展示，改选、解除时继续保留。
struct RecordWorkField: View {
    @Binding var link: WorkLink?

    private var topicBinding: Binding<WorkLink?> {
        Binding(get: {
            guard let topic = link?.topic else { return nil }
            return WorkLink(topic: topic)
        }, set: { change in
            guard change?.topic?.id != link?.topic?.id else { return }
            let original = link
            if change == nil && original?.source == nil && original?.message == nil {
                link = nil
            } else {
                link = WorkLink(topic: change?.topic, source: original?.source, message: original?.message)
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WorkLinkField(link: topicBinding).buttonStyle(.borderless)
            RecordSourceLinks(link: link)
        }
    }
}

private struct RecordSourceLinks: View {
    let link: WorkLink?
    @State private var message: WorkMessageRef?
    @State private var showSummary = false
    @State private var web: ReadingLink?
    @State private var library = KnowledgeLibrary.shared

    private var document: KnowledgeDocument? {
        if let id = link?.source?.documentID, let doc = library.cachedDocument(id: id) { return doc }
        guard let url = link?.source?.url else { return nil }
        return library.documents.first { $0.sourceURL == url.absoluteString && $0.sourceKind == .web }
    }

    private var story: WhaleStory? {
        guard let source = link?.source, source.url == nil else { return nil }
        if let id = source.storyID { return WhaleStory.collection.first { $0.id == id } }
        return source.title.flatMap { WhaleStory.story(for: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let ref = link?.message {
                Button("回看当时的问答", systemImage: "bubble.left.and.bubble.right") {
                    message = answer(for: ref)
                }.frame(minHeight: 44)
            }
            if let source = link?.source {
                if story != nil || document != nil || source.documentID != nil {
                    Button("查看原文摘要", systemImage: "doc.text.magnifyingglass") {
                        showSummary = true
                    }.frame(minHeight: 44)
                } else if let url = source.url {
                    Button { web = ReadingLink(url) } label: {
                        Label("查看原文 · " + (source.title ?? url.host ?? url.absoluteString),
                              systemImage: "arrow.up.right.square")
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }.frame(minHeight: 44)
                }
            }
        }
        .buttonStyle(.borderless)
        .sheet(item: $message) { WorkMessageView(reference: $0) }
        .sheet(item: $web) { SafariView(url: $0.url) }
        .sheet(isPresented: $showSummary) {
            if let source = link?.source {
                RecordSourceSummary(source: source, story: story, document: document)
            }
        }
    }

    /// 工具创建的记录可能关联提问。仅在该轮内寻找最终回复，避免展示另一轮的回答。
    private func answer(for reference: WorkMessageRef) -> WorkMessageRef {
        let messages = ConversationStore.shared.messages(for: reference.conversationID)
        guard let index = messages.firstIndex(where: { $0.id == reference.messageID }),
              messages[index].role == .user else { return reference }
        let turn = messages.dropFirst(index + 1).prefix { $0.role != .user }
        guard let reply = turn.last(where: { $0.role == .assistant && !$0.isWorkReceipt }) else {
            return reference
        }
        return WorkMessageRef(conversationID: reference.conversationID, messageID: reply.id)
    }
}

private struct RecordSourceSummary: View {
    let source: WorkSource
    let story: WhaleStory?
    let document: KnowledgeDocument?
    @Environment(\.dismiss) private var dismiss
    @State private var web: ReadingLink?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(source.title ?? document?.title ?? "来源资料").font(.title2.bold())
                    if let story {
                        Label(story.summary, systemImage: "sparkles").foregroundStyle(.blue)
                        Divider()
                        Text(story.text).lineSpacing(6).textSelection(.enabled)
                    } else if let document {
                        Text(document.sourceKind.title).font(.caption).foregroundStyle(.secondary)
                        Text(document.summary.isEmpty ? "可在资料库查看全文。" : document.summary)
                            .lineSpacing(6).textSelection(.enabled)
                    } else {
                        Text("资料库中没有找到这份摘要。").foregroundStyle(.secondary)
                    }
                    if let url = source.url {
                        Button("打开原文", systemImage: "arrow.up.right.square") { web = ReadingLink(url) }
                            .frame(minHeight: 44)
                    }
                    if let document {
                        NavigationLink {
                            KnowledgeDocumentDetailView(documentID: document.id)
                        } label: {
                            Label("查看资料库记录", systemImage: "books.vertical").frame(minHeight: 44)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding().whaleCard().padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("原文摘要").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(item: $web) { SafariView(url: $0.url) }
        }
        .presentationDragIndicator(.visible)
    }
}
