import SwiftUI

/// 首页只提供快捷操作。读文章、打开简报、资料库与编辑页复用同一份来源。
struct WhaleBriefingActions: View {
    let report: BriefingItem?
    let fallback: WhaleStory
    @State private var library = KnowledgeLibrary.shared
    @State private var draft: WorkDraft?
    @State private var saving = false
    @State private var problem: String?
    @State private var confirmRemoval = false

    private var saved: KnowledgeDocument? {
        library.documents.first { doc in
            if let report { return doc.sourceKind == .briefing && doc.title == report.knowledgeTitle }
            return doc.sourceKind == .web && doc.title == fallback.title && doc.sourceURL == nil
        }
    }

    private var source: WorkSource {
        WorkSource(title: report?.topicTitle ?? fallback.title,
                   url: report?.sources.compactMap(\.link).first, documentID: saved?.id,
                   storyID: report == nil ? fallback.id : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { controls }
                VStack(alignment: .leading) { controls }
            }.font(.subheadline.weight(.medium)).buttonStyle(.borderless)
            if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
        }
        .sheet(item: $draft) { WorkComposer($0) }
        .confirmationDialog("从资料库移除这篇收藏？", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("移除收藏", role: .destructive) {
                guard let saved else { return }
                changeBookmark(removing: saved)
            }
        }
    }

    @ViewBuilder private var controls: some View {
        Button("让鲸总结", systemImage: "sparkles") {
            let text = report?.cleanedMarkdownBody ?? fallback.text
            let context = AskContext(tab: "今天", pageDetail: "每日简报", itemTitle: source.title,
                                     itemSubtitle: String(text.prefix(1600)), itemURL: source.url,
                                     itemDocumentID: source.documentID, itemStoryID: source.storyID)
            AppRouter.shared.openAsk(seed: AskSeed(prompt: "总结这篇文章，给我一个可执行的下一步。",
                                                   autoSend: true, context: context))
        }.frame(minHeight: 44)
        Button("转待办", systemImage: "plus.circle") {
            let task = report.map { "阅读" + $0.topicTitle } ?? fallback.action
            draft = WorkDraft(source: source, tasks: [task])
        }.frame(minHeight: 44)
        Button(saved == nil ? "收藏" : "已收藏", systemImage: saved == nil ? "bookmark" : "bookmark.fill") {
            if saved != nil { confirmRemoval = true }
            else { changeBookmark(removing: nil) }
        }.disabled(saving).frame(minHeight: 44)
    }

    private func changeBookmark(removing doc: KnowledgeDocument?) {
        guard !saving else { return }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            let ok: Bool
            if let doc {
                ok = await library.remove(documentID: doc.id, recordReceipt: true)
            } else if let report {
                ok = await library.importBriefing(report) != nil
            } else {
                ok = await library.insert(text: fallback.text, title: fallback.title, kind: .web,
                                          tags: [fallback.category, fallback.author]) != nil
            }
            guard ok else { problem = library.lastError ?? "修改收藏失败，请重试"; return }
            if let report { BriefingInboxStore.shared.markSavedToKnowledgeBase(id: report.id, saved: doc == nil) }
        }
    }
}

struct WhaleTodaySteps: View {
    @State private var activity = ActivityMonitorService.shared
    @State private var experience = ExperienceStore.shared

    var body: some View {
        let count = max(activity.snapshot.steps, experience.todayDay().steps)
        Button {
            WorkReviewRoute.shared.showActivity()
        } label: {
            HStack {
                Label("今日步数", systemImage: "figure.walk").font(.headline).foregroundStyle(.orange)
                Spacer()
                if count > 0 {
                    Text(count, format: .number).font(.title3.bold().monospacedDigit())
                    Text("步").foregroundStyle(.secondary)
                } else {
                    Text("查看足迹").foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
            }
            .padding(16).frame(minHeight: 60).contentShape(Rectangle()).whaleCard()
        }.buttonStyle(.plain)
    }
}
