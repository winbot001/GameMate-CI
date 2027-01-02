import SwiftUI

struct TodoEditorView: View {
    @Environment(TodoStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var notes: String
    @State private var workLink: WorkLink?
    @State private var priority: TodoItem.Priority
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var isFlagged: Bool
    @State private var isDone: Bool
    @State private var repeatRule: RepeatRule?
    @State private var showVoice = false
    @State private var calendarMessage: String?
    @State private var syncingCalendar = false
    @State private var confirmDiscard = false

    private let original: TodoItem?
    private struct Pending: Codable {
        let original: TodoItem?
        let item: TodoItem
        let rawTitle: String
    }
    @State private var finished = false
    @State private var restored = false
    private var draftFile: URL { RecordDrafts.file("todo", original?.id) }

    init(item: TodoItem?, initialDueDate: Date? = nil) {
        let base = item ?? TodoItem()
        _title = State(initialValue: base.title)
        _notes = State(initialValue: base.notes)
        _workLink = State(initialValue: base.workLink)
        _priority = State(initialValue: base.priority)
        _hasDueDate = State(initialValue: base.dueDate != nil || initialDueDate != nil)
        _dueDate = State(initialValue: base.dueDate ?? initialDueDate ?? Date())
        _isFlagged = State(initialValue: base.isFlagged)
        _isDone = State(initialValue: base.isDone)
        _repeatRule = State(initialValue: base.repeatRule)
        original = item
    }

    private var isEditing: Bool { original != nil }

    private var isDirty: Bool {
        let base = original ?? TodoItem()
        if title != base.title || notes != base.notes || workLink != base.workLink
            || isFlagged != base.isFlagged || priority != base.priority || isDone != base.isDone {
            return true
        }
        let baseHasDue = original?.dueDate != nil
        if hasDueDate != baseHasDue { return true }
        guard hasDueDate else { return false }
        if repeatRule != base.repeatRule { return true }
        if let originalDue = original?.dueDate,
           abs(originalDue.timeIntervalSince(dueDate)) > 1 {
            return true
        }
        return false
    }

    var body: some View {
        NavigationStack {
            Form {
                if restored {
                    Label("已恢复上次收起的草稿", systemImage: "doc.text").font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    HStack(alignment: .top, spacing: Space.s) {
                        TextField("要做什么？", text: $title, axis: .vertical)
                            .font(.gmBody.weight(.medium))
                        Button {
                            showVoice = true
                        } label: {
                            Image(systemName: "waveform")
                                .font(.gmIcon(20, weight: .medium))
                                .foregroundStyle(Theme.accentText)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Section("备注") {
                    TextField("可选，多行也可以", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }

                Section {
                    Toggle(isOn: $isFlagged) { Label("旗标", systemImage: "flag.fill").foregroundStyle(.orange) }
                    RecordWorkField(link: $workLink)
                }

                Section("时间") {
                    Toggle("设置截止时间", isOn: $hasDueDate)
                    if hasDueDate {
                        DatePicker("截止", selection: $dueDate, displayedComponents: [.date, .hourAndMinute])
                    }
                }

                if hasDueDate {
                    Section {
                        Picker("重复", selection: $repeatRule) {
                            Text("不重复").tag(RepeatRule?.none)
                            ForEach(RepeatRule.allCases) { rule in
                                Text(rule.title).tag(RepeatRule?.some(rule))
                            }
                        }
                    } header: {
                        Text("重复")
                    } footer: {
                        Text("划掉这条时，会自动按这个周期排下一次。")
                            .font(.gmMeta)
                    }
                }

                Section("优先级") {
                    Picker("优先级", selection: $priority) {
                        ForEach(TodoItem.Priority.allCases) { level in
                            Text(level.label).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if hasDueDate {
                    Section {
                        Button {
                            saveAndAddToCalendar()
                        } label: {
                            Label(
                                (original?.calendarEventID == nil) ? "保存并加入系统日历" : "保存并更新系统日历",
                                systemImage: "calendar.badge.plus"
                            )
                        }
                        .disabled(syncingCalendar)
                    } footer: {
                        Text("会写成一条系统日历事件；重复待办会同步成重复事件。")
                            .font(.gmMeta)
                    }
                }

                if isEditing {
                    Section {
                        Toggle("已完成", isOn: $isDone)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(isEditing ? "编辑待办" : "新待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if isDirty {
                            confirmDiscard = true
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(syncingCalendar)
                }
            }
        }
        .sheet(isPresented: $showVoice) {
            VoiceInputSheet(hint: "说说要做什么，说完自动填进标题") { spoken in
                title += (title.isEmpty ? "" : " ") + spoken
            }
        }
        .alert(
            "系统日历",
            isPresented: Binding(
                get: { calendarMessage != nil },
                set: { if !$0 { calendarMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) { calendarMessage = nil }
        } message: {
            Text(calendarMessage ?? "")
        }
        .alert(
            "放弃未保存的修改？",
            isPresented: $confirmDiscard
        ) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃", role: .destructive) {
                discard()
                dismiss()
            }
        } message: {
            Text("关闭后这次的修改不会保存。")
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
        .interactiveDismissDisabled(syncingCalendar)
        .presentationDragIndicator(.visible)
        .onAppear { restore() }
        .onDisappear {
            if !finished && isDirty {
                RecordDrafts.keep(Pending(original: original, item: makeItem(), rawTitle: title), at: draftFile)
            }
        }
    }

    private func restore() {
        guard !restored, let data = try? Data(contentsOf: draftFile),
              let pending = try? JSONDecoder().decode(Pending.self, from: data),
              pending.original == original else { return }
        restored = true
        let item = pending.item
        title = pending.rawTitle
        notes = item.notes
        workLink = item.workLink
        isFlagged = item.isFlagged
        isDone = item.isDone
        priority = item.priority
        hasDueDate = item.dueDate != nil
        if let due = item.dueDate { dueDate = due }
        repeatRule = item.repeatRule
    }

    private func discard() {
        finished = true
        try? FileManager.default.removeItem(at: draftFile)
    }

    private func makeItem() -> TodoItem {
        var item = original ?? TodoItem()
        item.workLink = workLink
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.title = trimmed.isEmpty ? "未命名待办" : trimmed
        item.notes = notes
        item.priority = priority
        item.dueDate = hasDueDate ? dueDate : nil
        item.isFlagged = isFlagged
        item.isDone = isDone
        item.repeatRule = hasDueDate ? repeatRule : nil
        return item
    }

    private func persist(_ item: TodoItem) {
        discard()
        if isEditing {
            var updated = item
            updated.completedAt = isDone ? (item.completedAt ?? Date()) : nil
            let previous = original
            store.update(updated)
            if let previous,
               let index = store.items.firstIndex(where: { $0.id == previous.id }) {
                ActionReceiptStore.shared.record(
                    action: "todo.update",
                    target: updated.title,
                    summary: "更新待办「\(updated.title)」",
                    payload: .restoreTodo(previous, index: index)
                )
            }
        } else {
            store.add(item)
            ActionReceiptStore.shared.record(
                action: "todo.add",
                target: item.title,
                summary: "新建待办「\(item.title)」",
                payload: .removeTodo(item.id)
            )
        }
        Haptics.success()
    }

    private func save() {
        persist(makeItem())
        dismiss()
    }

    @MainActor
    private func saveAndAddToCalendar() {
        guard !syncingCalendar else { return }
        let item = makeItem()
        syncingCalendar = true

        Task { @MainActor in
            defer { syncingCalendar = false }
            do {
                let identifier = try await CalendarWriter.sync(item)
                var updated = item
                updated.calendarEventID = identifier
                persist(updated)
                dismiss()
            } catch {
                calendarMessage = FriendlyError.text(error)
            }
        }
    }
}
