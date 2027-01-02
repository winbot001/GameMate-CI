import SwiftUI

/// 对话历史：大标题、搜索、按天分组，和演示的第三屏一致
struct ConversationListView: View {
    @Environment(\.dismiss) private var dismiss

    let model: AssistantViewModel
    var onSelected: ((UUID) -> Void)? = nil

    @State private var query = ""
    @State private var voiceHistory = false
    @State private var pendingDelete: ConversationMeta?

    private struct DaySection: Identifiable {
        let id: String
        let title: String
        let items: [ConversationMeta]
    }

    private var sections: [DaySection] {
        let calendar = Calendar.current
        let filtered = model.conversations.metas.filter { meta in
            guard !query.isEmpty else { return true }
            return meta.title.localizedCaseInsensitiveContains(query)
                || meta.preview.localizedCaseInsensitiveContains(query)
        }

        var today: [ConversationMeta] = []
        var yesterday: [ConversationMeta] = []
        var earlier: [ConversationMeta] = []

        for meta in filtered {
            if calendar.isDateInToday(meta.updatedAt) {
                today.append(meta)
            } else if calendar.isDateInYesterday(meta.updatedAt) {
                yesterday.append(meta)
            } else {
                earlier.append(meta)
            }
        }

        var result: [DaySection] = []
        if !today.isEmpty { result.append(DaySection(id: "today", title: "今天", items: today)) }
        if !yesterday.isEmpty { result.append(DaySection(id: "yesterday", title: "昨天", items: yesterday)) }
        if !earlier.isEmpty { result.append(DaySection(id: "earlier", title: "更早", items: earlier)) }
        return result
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.items) { meta in
                            Button {
                                model.switchTo(meta.id)
                                guard model.activeConversationID == meta.id else { return }
                                onSelected?(meta.id)
                                dismiss()
                            } label: {
                                row(meta)
                            }
                            .buttonStyle(.plain)
                            .disabled(model.isThinking || model.isSending)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("删除", role: .destructive) {
                                    pendingDelete = meta
                                }
                            }
                        }
                    } header: {
                        Text(section.title)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay {
                if sections.isEmpty {
                    ContentUnavailableView {
                        Label(
                            query.isEmpty ? "还没有对话" : "没有匹配的对话",
                            systemImage: query.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass"
                        )
                    } description: {
                        Text(query.isEmpty ? "问它一句话，这里就会留下记录" : "换个关键词试试")
                    }
                }
            }
            .alert("删除这段对话？", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )) {
                Button("取消", role: .cancel) { pendingDelete = nil }
                Button("删除", role: .destructive) {
                    if let meta = pendingDelete {
                        model.deleteConversation(meta.id)
                    }
                    pendingDelete = nil
                }
            } message: {
                Text("删除后不能恢复。")
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索")
            .sheet(isPresented: $voiceHistory) { VoiceHistorySheet() }
            .navigationTitle("对话历史")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { voiceHistory = true } label: {
                        Image(systemName: "phone.badge.waveform")
                    }.accessibilityLabel("通话记录")
                    Button {
                        model.startNewConversation()
                        if let id = model.activeConversationID { onSelected?(id) }
                        dismiss()
                    } label: {
                        Image(systemName: "plus")
                            .font(.gmIcon(17, weight: .semibold))
                    }
                    .disabled(model.isThinking || model.isSending)
                }
            }
        }
    }

    private func row(_ meta: ConversationMeta) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(meta.title)
                    .font(.gmCardTitle)
                    .foregroundStyle(meta.id == model.activeConversationID ? Theme.accentText : Theme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: Space.s)

                Text(timeText(meta.updatedAt))
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
            }

            if !meta.preview.isEmpty {
                Text(meta.preview)
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func timeText(_ date: Date) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = calendar.isDateInToday(date) || calendar.isDateInYesterday(date)
            ? "HH:mm"
            : "M月d日"
        return formatter.string(from: date)
    }
}
