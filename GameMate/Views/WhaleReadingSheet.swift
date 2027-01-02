import SwiftUI

struct WhaleReadingSheet: View {
    let item: NewsItem
    let category: String
    let cover: Int
    var summarize: (() -> Void)? = nil
    var openSource: (() -> Void)? = nil
    var leaveParent: (() -> Void)? = nil
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var inbox = BriefingInboxStore.shared
    @State private var subscriptionPrompt = false
    @State private var detail: WorkTopic?
    @Environment(\.dismiss) private var dismiss
    @State private var plan: WorkDraft?
    @State private var library = KnowledgeLibrary.shared
    @State private var saving = false
    @State private var notice: String?
    @State private var unsave = false
    @State private var showSummary = false
    private var story: WhaleStory? { item.link == nil ? WhaleStory.story(for: item.title) : nil }
    private var source: WorkSource {
        WorkSource(title: item.title, url: item.link, documentID: saved?.id, storyID: story?.id)
    }
    private var related: WorkGroup? {
        let groups = WorkGroup.collect(tasks: todos.items, entries: diary.entries)
        guard let match = WorkGroup.suggested(in: groups, source: source, message: nil) else { return nil }
        return groups.first { $0.id == match.id }
    }
    private var subscription: BriefingTopic? {
        inbox.topics.first { $0.kind == .keywordDigest && $0.keywords == [category] }
    }
    private var subscribed: Bool { subscription?.isEnabled == true }
    private var saved: KnowledgeDocument? {
        library.documents.first { doc in
            guard doc.sourceKind == .web else { return false }
            if let link = item.link { return doc.sourceURL == link.absoluteString }
            return doc.title == item.title && doc.sourceURL == nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    WhaleCover(index: cover, url: item.imageURL)
                        .frame(height: 212).clipShape(RoundedRectangle(cornerRadius: 20))
                    HStack {
                        Text("\(item.source) · \(category)").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button(subscribed ? "已订阅" : "订阅") { subscriptionPrompt = true }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                    Text(item.title).font(.title.bold()).fixedSize(horizontal: false, vertical: true)
                    if showSummary, let story {
                        Label(story.summary, systemImage: "sparkles")
                            .foregroundStyle(Color.accentColor).padding().whaleCard()
                    }
                    Text(item.summary.isEmpty ? "打开来源阅读完整文章。" : item.summary)
                        .font(.body).lineSpacing(7).textSelection(.enabled)
                    Button("写阅读日记", systemImage: "square.and.pencil") {
                        plan = WorkDraft(source: source, journalOnly: true)
                    }
                    if leaveParent == nil, let group = related {
                        Button("查看事项 · " + group.topic.title, systemImage: "folder") { detail = group.topic }
                    }
                    if let openSource, item.link != nil {
                        Button("打开来源", systemImage: "arrow.up.right.square", action: openSource)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("阅读").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "chevron.left") }.accessibilityLabel("返回")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { if saved != nil { unsave = true } else { save() } } label: {
                        Image(systemName: saved == nil ? "bookmark" : "bookmark.fill")
                    }.accessibilityLabel(saved == nil ? "收藏到资料库" : "移除收藏").disabled(saving)
                }
                if let url = item.link {
                    ToolbarItem(placement: .primaryAction) { ShareLink(item: url) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                    HStack(spacing: 16) {
                        Button("总结", systemImage: "text.alignleft") {
                            if story != nil { showSummary.toggle() }
                            else { summarize?() }
                        }
                        Button("转待办", systemImage: "plus.circle") {
                            plan = WorkDraft(source: source,
                                             tasks: [story?.action ?? "阅读" + item.title])
                        }
                        Spacer(minLength: 0)
                        Button("问鲸", systemImage: "sparkles") {
                            var context = AskContext(tab: "探索", pageDetail: category, itemTitle: item.title,
                                                     itemSubtitle: String(item.summary.prefix(1600)), itemURL: item.link)
                            let group = related
                            context.itemImageURL = item.imageURL
                            context.itemDocumentID = saved?.id
                            context.itemStoryID = story?.id
                            context.workTopic = group?.topic
                            let thread = group?.recentConversation(in: ConversationStore.shared.metas)
                            dismiss()
                            leaveParent?()
                            AppRouter.shared.openAsk(seed: AskSeed(prompt: nil, context: context, conversationID: thread))
                        }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 50)
                }.padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
            }
            .sheet(item: $plan) { WorkComposer($0) }
            .sheet(item: $detail) { topic in
                WorkDetailView(topic: topic, origin: "探索", exitDirectory: nil)
            }
            .confirmationDialog(subscribed ? "暂停订阅「" + category + "」？" : "订阅「" + category + "」每日简报？",
                                isPresented: $subscriptionPrompt, titleVisibility: .visible) {
                Button(subscribed ? "暂停订阅" : "确认订阅") { updateSubscription() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("可在足迹的设置与说明里管理主题、生成时间和订阅状态。")
            }
            .confirmationDialog("同时从资料库移除这篇收藏？", isPresented: $unsave, titleVisibility: .visible) {
                Button("移除收藏", role: .destructive) {
                    if let saved {
                        Task {
                            let removed = await library.remove(documentID: saved.id, recordReceipt: true)
                            notice = removed ? "已移除收藏" : "移除失败，请重试"
                        }
                    }
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
                if value.startLocation.x < 25 && value.translation.width > 84 &&
                    abs(value.translation.height) < 44 { dismiss() }
            })
        }
        .presentationDragIndicator(.visible)
    }

    private func updateSubscription() {
        if let existing = subscription {
            inbox.setEnabled(!existing.isEnabled, forTopicID: existing.id)
        } else {
            inbox.addTopic(kind: .keywordDigest, keywords: [category], title: category, hour: 8)
        }
        BriefingScheduler.scheduleNext()
        notice = subscribed ? "已订阅，查看探索中的已订阅栏目" : "已暂停订阅"
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            let body = item.summary.isEmpty ? item.title : item.summary
            let result = await library.insert(text: body, title: item.title, kind: .web,
                                              sourceURL: item.link?.absoluteString, tags: [category, item.source])
            notice = result == nil ? library.lastError ?? "未能收藏" : "已保存到足迹 · 资料库"
        }
    }
}
