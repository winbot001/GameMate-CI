import SwiftUI
import UIKit

/// 简报详情：全屏单页阅读。
///
/// 正文直接交给 Phase 2 的 `MarkdownBubbleContent` 渲染（表格、代码块、长段落都能看），
/// 底部三个动作全部复用既有能力：导出（`AnswerExporter`）、收进资料库、带这篇继续问「鲸」。
struct BriefingDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let itemID: UUID
    var fallback: BriefingItem?

    @State private var inbox = BriefingInboxStore.shared
    @State private var showExport = false
    @State private var showTopics = false
    @State private var pendingDelete = false
    @State private var note: String?

    private var item: BriefingItem? {
        inbox.item(id: itemID) ?? fallback
    }

    private var exportDocument: AnswerExportDocument {
        AnswerExportDocument(
            question: item?.topicTitle ?? "简报",
            answer: item?.cleanedMarkdownBody ?? "",
            sources: item?.sources ?? [],
            date: item?.generatedAt ?? Date()
        )
    }

    var body: some View {
        Group {
            if let item {
                content(item)
            } else {
                ScrollView {
                    EmptyStateView(
                        icon: "tray",
                        title: "这份简报已经删掉了",
                        message: "回收件箱看看别的。"
                    )
                    .padding(.horizontal, Space.l)
                }
                .background(AppBackground())
            }
        }
        .navigationTitle(item?.topicTitle ?? "简报")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showTopics = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.gmIcon(15, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("订阅管理")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    pendingDelete = true
                } label: {
                    Image(systemName: "trash")
                        .font(.gmIcon(15, weight: .semibold))
                        .foregroundStyle(Theme.destructiveText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("删除这份简报")
            }
        }
        .onAppear { inbox.markRead(id: itemID) }
        .sheet(isPresented: $showExport) {
            AnswerExportSheet(document: exportDocument)
        }
        .sheet(isPresented: $showTopics) {
            BriefingTopicsView()
        }
        .confirmationDialog("删掉这份简报？", isPresented: $pendingDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                inbox.remove(id: itemID)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删掉之后不会再出现在收件箱里。")
        }
    }

    // MARK: - 正文

    private func content(_ item: BriefingItem) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    header(item)

                    MarkdownBubbleContent(
                        text: item.cleanedMarkdownBody,
                        isUser: false,
                        colorScheme: scheme,
                        contentMaxWidth: max(240, proxy.size.width - Space.l * 2 - Space.m * 2)
                    )
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opaqueCard(corner: 20, padding: 0)

                    sourceSection(item)

                    if let note {
                        Text(note)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .padding(.bottom, 96)
            }
            .scrollIndicators(.hidden)
        }
        .background(AppBackground())
        .safeAreaInset(edge: .bottom) {
            actionBar(item)
        }
    }

    private func header(_ item: BriefingItem) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(item.topicTitle)
                .font(.gmSection)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Space.s) {
                Text(Format.zhDateTime(item.generatedAt))
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                if item.savedToKnowledgeBase {
                    Text("· 已收进资料库")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.accentText)
                }
            }
        }
    }

    @ViewBuilder
    private func sourceSection(_ item: BriefingItem) -> some View {
        if !item.sources.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("来源")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)

                ForEach(item.sources) { source in
                    if let link = source.link {
                        Link(destination: link) {
                            HStack(spacing: Space.s) {
                                Image(systemName: "link")
                                    .font(.gmIcon(12, weight: .semibold))
                                    .foregroundStyle(Theme.accentText)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.title)
                                        .font(.gmBody)
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    if !source.domain.isEmpty {
                                        Text(source.domain)
                                            .font(.gmMeta)
                                            .foregroundStyle(Theme.tertiaryText)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.right")
                                    .font(.gmIcon(11, weight: .semibold))
                                    .foregroundStyle(Theme.tertiaryText)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    } else {
                        Text(source.title)
                            .font(.gmBody)
                            .foregroundStyle(Theme.secondaryText)
                            .frame(minHeight: 44, alignment: .leading)
                    }
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opaqueCard(corner: 20, padding: 0)
        }
    }

    // MARK: - 底部动作

    private func actionBar(_ item: BriefingItem) -> some View {
        HStack(spacing: Space.s) {
            actionButton(title: "导出", icon: "square.and.arrow.up") {
                showExport = true
            }

            actionButton(
                title: item.savedToKnowledgeBase ? "已在资料库" : "收进资料库",
                icon: item.savedToKnowledgeBase ? "books.vertical.fill" : "books.vertical"
            ) {
                saveToKnowledgeBase(item)
            }

            actionButton(title: "继续问鲸", icon: "bubble.left.and.bubble.right") {
                continueAsking(item)
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.line)
                .frame(height: 0.5)
        }
    }

    private func actionButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.gmIcon(15, weight: .semibold))
                Text(title)
                    .font(.gmMeta)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.accentText)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: - 动作实现

    private func saveToKnowledgeBase(_ item: BriefingItem) {
        if item.savedToKnowledgeBase {
            note = "这份简报已经在资料库里了"
            return
        }
        Task { @MainActor in
            guard let outcome = await KnowledgeLibrary.shared.importBriefing(item) else {
                note = KnowledgeLibrary.shared.lastError ?? "没能收进资料库，稍后再试"
                return
            }
            if outcome.isNew {
                inbox.markSavedToKnowledgeBase(id: item.id)
                note = "已收进资料库，之后可以在对话里检索引用"
            } else {
                inbox.markSavedToKnowledgeBase(id: item.id)
                note = "资料库里已经有这份内容了"
            }
        }
    }

    /// 带这篇简报继续问：先把收件箱收起来，再把正文作为引用带进全屏对话
    private func continueAsking(_ item: BriefingItem) {
        var context = AskContext()
        context.tab = "今天"
        context.pageDetail = "简报收件箱"
        context.itemTitle = item.topicTitle
        context.itemSubtitle = "简报 · " + Format.zhDateTime(item.generatedAt)

        let seeded = QuoteReference.prompt(question: "", quote: item.cleanedMarkdownBody)

        dismiss()
        Task { @MainActor in
            // 等收件箱这一层真的关掉，再打开全屏对话，避免两层互相覆盖
            try? await Task.sleep(nanoseconds: 320_000_000)
            ConversationRouter.open(.action(
                prompt: seeded,
                autoSend: false,
                context: context
            ))
        }
    }
}