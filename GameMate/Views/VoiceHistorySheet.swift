import SwiftUI

/// 通话记录留在设备，安排只通过同一个 WorkComposer 确认。
struct VoiceHistorySheet: View {
    var initial: VoiceCallRecord? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var archive = VoiceCallArchive.shared

    var body: some View {
        NavigationStack {
            Group {
                if let initial {
                    VoiceReport(record: initial, close: { dismiss() })
                } else {
                    VoiceLogs(close: { dismiss() })
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
                if initial != nil {
                    ToolbarItem(placement: .primaryAction) {
                        NavigationLink {
                            VoiceLogs(close: { dismiss() })
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }.accessibilityLabel("通话记录")
                    }
                }
            }
        }.tint(.blue)
    }
}

private struct VoiceLogs: View {
    let close: () -> Void
    @State private var archive = VoiceCallArchive.shared
    @State private var deletion: VoiceCallRecord?
    var body: some View {
        List {
            if let issue = archive.issue { Text(issue).foregroundStyle(.orange) }
            if archive.records.isEmpty {
                ContentUnavailableView("还没有通话记录", systemImage: "phone", description: Text("通话结束后，可在这里查看文字和安排。"))
            } else {
                Section {
                    ForEach(archive.records) { record in
                        NavigationLink {
                            VoiceReport(record: record, close: close)
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "phone.arrow.up.right").foregroundStyle(.blue)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(record.title).font(.headline).lineLimit(1)
                                    Text(record.endedAt.formatted(date: .abbreviated, time: .shortened)
                                         + " · " + VoiceCallRecord.clock(record.duration))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 4)
                        }
                        .swipeActions {
                            Button("删除", systemImage: "trash", role: .destructive) { deletion = record }
                        }
                    }
                } footer: {
                    Text("只在本机保留最近 50 次通话的文字，不保存录音。删除记录不会删除已有的待办或日记。")
                }
            }
        }
        .navigationTitle("通话记录").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("删除这次通话的文字和小结？", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), titleVisibility: .visible, presenting: deletion) { record in
            Button("删除记录", role: .destructive) { archive.delete(record.id) }
        }
    }
}

private struct VoiceReport: View {
    let record: VoiceCallRecord
    let close: () -> Void
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var archive = VoiceCallArchive.shared
    @State private var inbox = WorkInbox.shared
    @State private var reviewing: WorkDraft?
    @State private var opened: WorkTopic?
    @State private var saved = false

    private var live: VoiceCallRecord { archive.records.first { $0.id == record.id } ?? record }
    private var drafts: [WorkDraft] {
        live.drafts.compactMap { id in inbox.pending.first { $0.id == id } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("已结束 · \(VoiceCallRecord.clock(live.duration)) · \(live.turns.count) 轮对话",
                      systemImage: "phone.arrow.up.right").font(.subheadline).foregroundStyle(.blue)
                if let issue = archive.issue ?? inbox.issue { Text(issue).foregroundStyle(.orange) }
                VStack(alignment: .leading, spacing: 12) {
                    Text(live.title).font(.title2.bold())
                    Text(live.summary).lineSpacing(4).lineLimit(6)
                    if !live.turns.isEmpty {
                        NavigationLink {
                            transcript
                        } label: {
                            HStack {
                                Text("通话文字")
                                Image(systemName: "chevron.right").font(.caption)
                            }.frame(minHeight: 44)
                        }
                    }
                }.reportCard()
                if !drafts.isEmpty {
                    Text("待确认").font(.title2.bold())
                    ForEach(drafts) { draft in pendingCard(draft) }
                }
                if saved { Label("已保存，可在行动和足迹查看", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                if !live.turns.isEmpty {
                    HStack(spacing: 20) {
                        Button("转待办", systemImage: "plus.circle") { propose(diary: false) }
                        Button("写日记", systemImage: "square.and.pencil") { propose(diary: true) }
                    }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
                VStack(spacing: 0) {
                    if let topic = live.topic {
                        row("查看所属事项", icon: "folder") { opened = topic }
                        Divider()
                    }
                    row("继续文字对话", icon: "bubble.left.and.bubble.right", action: resumeChat)
                    Divider()
                    row("再次通话", icon: "phone") {
                        let context = self.context
                        close()
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            AppRouter.shared.requestCall(context: context)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            }.padding(18).frame(maxWidth: 660)
        }
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("通话小结").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $opened) { WorkDetailView(topic: $0) }
        .sheet(item: $reviewing) { draft in
            WorkComposer(draft, onDeferred: {
                var revised = live
                if !revised.drafts.contains(draft.id) { revised.drafts.append(draft.id) }
                archive.save(revised)
            }, onSave: { _, topic in
                var revised = live
                var origin = revised.source ?? WorkSource()
                origin.topic = topic
                revised.source = origin
                revised.title = topic.title
                archive.save(revised)
                saved = true
            })
        }
    }

    private var context: AskContext {
        AskContext(tab: "足迹", pageDetail: "通话记录", itemTitle: live.topic?.title ?? live.source?.title,
                   itemURL: live.source?.url, workTopic: live.topic)
    }

    private func resumeChat() {
        let linked = WorkGroup.collect(tasks: todos.items, entries: diary.entries).first { $0.id == live.topic?.id }
        var seed = linked.map { askAboutWork($0, from: "足迹") } ?? AskSeed(prompt: nil, context: context)
        if let last = live.turns.last {
            let excerpt = last.reply.isEmpty ? last.question : last.reply
            seed.prompt = "接着刚才的通话聊聊「\(excerpt.prefix(180))」"
        }
        close()
        AppRouter.shared.openAsk(seed: seed)
    }

    private func propose(diary: Bool) {
        let task = String((live.turns.last?.question ?? live.title).prefix(120))
        let intent = WorkIntent(task: diary ? "" : task, due: nil, journal: diary ? live.summary : "")
        reviewing = WorkDraft(intent: intent, source: live.source, reference: nil, voice: true)
    }

    private var transcript: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(live.turns) { turn in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("我").foregroundStyle(.secondary).font(.subheadline)
                        Text(turn.question).textSelection(.enabled)
                        if !turn.reply.isEmpty {
                            Text("鲸").foregroundStyle(.blue).font(.subheadline)
                            Text(turn.reply).textSelection(.enabled)
                        }
                    }.reportCard()
                }
            }.padding(18)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("通话文字").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button("继续文字对话", action: resumeChat)
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding()
        }
    }

    private func pendingCard(_ draft: WorkDraft) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if draft.wantsTasks != false && !draft.tasks.isEmpty {
                ForEach(draft.tasks.indices, id: \.self) { index in
                    Label(draft.tasks[index], systemImage: "checkmark.square.fill")
                        .font(.headline).tint(.blue)
                }
                if let due = draft.due {
                    Text(due, format: .dateTime.year().month().day().hour().minute())
                        .font(.subheadline).foregroundStyle(.secondary).padding(.leading, 30)
                }
            }
            if draft.wantsDiary != false && !draft.journal.isEmpty {
                if !draft.tasks.isEmpty { Divider() }
                Label("日记", systemImage: "book").font(.headline).tint(.purple)
                Text(draft.journal).foregroundStyle(.secondary).padding(.leading, 30).lineLimit(3)
            }
            Button { reviewing = draft } label: {
                Text("编辑并确认").font(.headline).frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(.white).background(Color.blue, in: Capsule())
            }.buttonStyle(.plain)
        }.reportCard()
    }

    private func row(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundStyle(.blue).frame(width: 24)
                Text(label).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.footnote)
            }.frame(minHeight: 54).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private extension View {
    func reportCard() -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            .shadow(color: .black.opacity(0.05), radius: 9, y: 4)
    }
}
