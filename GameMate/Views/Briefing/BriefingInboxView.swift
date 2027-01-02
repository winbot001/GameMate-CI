import SwiftUI
import UIKit

/// 简报收件箱：按日期分组的列表 + 订阅管理入口。
///
/// 入口有三条，落到同一个页面：今天页顶部的克制入口卡（有未读才显式说「有 N 份新简报」）、
/// 通知点击、`gamemate://inbox` 深链。**不新增底部 Tab。**
struct BriefingInboxView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var inbox = BriefingInboxStore.shared
    @State private var runner = BriefingRunner.shared
    @State private var detailTarget: BriefingItem?
    @State private var showTopics = false
    @State private var pendingDelete: BriefingItem?
    @State private var generating = false
    @State private var note: String?

    /// 从通知 / 深链进来时，直接定位到某一条
    var initialItemID: UUID? = nil

    private var groups: [BriefingDayGroup] {
        inbox.groupedByDay
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    PageHeader(
                        title: "简报收件箱",
                        subtitle: subtitleLine
                    ) {
                        Button {
                            showTopics = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.gmIcon(15, weight: .semibold))
                                .foregroundStyle(Theme.accentText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("订阅管理")

                        if inbox.unreadCount > 0 {
                            Button {
                                inbox.markAllRead()
                            } label: {
                                Text("全部已读")
                                    .font(.gmCompactControl)
                                    .foregroundStyle(Theme.accentText)
                                    .padding(.horizontal, 6)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("全部标为已读")
                        }
                    }

                    if let note {
                        Text(note)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    pendingRow

                    if inbox.isEmpty {
                        EmptyStateView(
                            icon: "tray",
                            title: "还没有简报",
                            message: "点右上角设置订阅主题与时间。到点之后，即使没打开 App，回来也会静默补跑一次。"
                        )
                    } else {
                        ForEach(groups) { group in
                            daySection(group)
                        }
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.xs)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle("简报收件箱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .frame(minHeight: 44)
                }
            }
            .onAppear(perform: openInitialItemIfNeeded)
            .sheet(isPresented: $showTopics) {
                BriefingTopicsView()
            }
            .navigationDestination(item: $detailTarget) { item in
                BriefingDetailView(itemID: item.id, fallback: item)
            }
            .confirmationDialog(
                "删掉这份简报？",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let target = pendingDelete {
                        inbox.remove(id: target.id)
                        note = "已删除《\(target.topicTitle)》"
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("删掉之后不会再出现在收件箱里，重新生成要等下一个订阅时间点。")
            }
        }
    }

    private var subtitleLine: String {
        let unread = inbox.unreadCount
        let total = inbox.items.count
        guard total > 0 else { return "订阅 \(inbox.enabledTopics.count) 个主题" }
        return unread > 0
            ? "\(unread) 份未读 · 共 \(total) 份"
            : "共 \(total) 份 · 都读过了"
    }

    // MARK: - 待生成提示

    @ViewBuilder
    private var pendingRow: some View {
        let pending = runner.pendingTopicCount()
        if pending > 0 {
            HStack(spacing: Space.s) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.gmIcon(13, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text("有 \(pending) 个主题到点了还没生成")
                    .font(.gmBody)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Button {
                    Task { await generateNow() }
                } label: {
                    Text(generating ? "生成中" : "现在补跑")
                        .font(.gmCompactControl)
                        .foregroundStyle(Theme.accentText)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(generating)
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 52)
            .opaqueCard(corner: 18, padding: 0)
        }
    }

    // MARK: - 按日期分组

    private func daySection(_ group: BriefingDayGroup) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(BriefingRules.groupTitle(forDayKey: group.dayKey))
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("\(group.items.count) 份")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            ForEach(group.items) { item in
                row(item)
            }
        }
    }

    private func row(_ item: BriefingItem) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            Button {
                open(item)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: Space.s) {
                        if !item.isRead {
                            Circle()
                                .fill(Theme.accent)
                                .frame(width: 7, height: 7)
                        }
                        Text(item.topicTitle)
                            .font(.gmCardTitle)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(item.timeText)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                    }

                    Text(item.displaySummary)
                        .font(.gmBody)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: Space.s) {
                        if item.savedToKnowledgeBase {
                            Label("已收进资料库", systemImage: "books.vertical.fill")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.accentText)
                        }
                        if !item.sources.isEmpty {
                            Label("\(item.sources.count) 个来源", systemImage: "link")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableCardStyle())

            Button {
                pendingDelete = item
            } label: {
                Image(systemName: "trash")
                    .font(.gmIcon(14, weight: .semibold))
                    .foregroundStyle(Theme.destructiveText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除这份简报")
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
    }

    // MARK: - 动作

    private func open(_ item: BriefingItem) {
        inbox.markRead(id: item.id)
        detailTarget = item
    }

    private func openInitialItemIfNeeded() {
        guard let initialItemID, detailTarget == nil else { return }
        guard let item = inbox.item(id: initialItemID) else { return }
        inbox.markRead(id: item.id)
        detailTarget = item
    }

    private func generateNow() async {
        guard !generating else { return }
        generating = true
        defer { generating = false }
        let produced = await runner.runCatchUp()
        if produced.isEmpty {
            note = runner.lastError ?? "这次没到点的主题，或者已经到了夜间静默时段"
        } else {
            note = "补跑了 \(produced.count) 份简报"
        }
    }
}