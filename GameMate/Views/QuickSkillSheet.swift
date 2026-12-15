import SwiftUI

/// 输入框「+」打开的快捷技能面板。
///
/// 顶部第一行是「相册 / 拍照 / 文件」三个附件入口，下面 6 个内置技能 +
/// 用户自定义技能；点一下就把任务模板交出去。
/// 需要补对象的技能（仓库名 / 游戏名 / 标的）先填进输入框并聚焦，不需要补充的直接发送。
struct QuickSkillSheet: View {
/// 技能统一产出对话请求：需要补对象的先填进输入框，不需要的直接发送。
    let onRequest: (AskRequest) -> Void
    /// 相册（PhotosPicker 在聊天页统一弹）
    var onAlbum: (() -> Void)? = nil
    /// 拍照（已由上层检查相机可用性）
    var onCamera: (() -> Void)? = nil
    /// 文件（.fileImporter 在聊天页统一弹）
    var onFiles: (() -> Void)? = nil
    /// 深度任务：显式进入四阶段模式，不干扰普通聊天
    var onDeepTask: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var store = QuickSkillStore.shared
    @State private var editing = false
    @State private var editorTarget: QuickSkill?
    @State private var creating = false

    private let columns = [
        GridItem(.flexible(), spacing: Space.m),
        GridItem(.flexible(), spacing: Space.m)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    batchBRow

                    if let onDeepTask {
                        deepTaskCard(onDeepTask)
                    }

                    HStack {
                        Text("快捷技能")
                            .font(.gmCompactPageTitle.weight(.bold))
                            .foregroundStyle(Theme.textPrimary)

                        Spacer(minLength: 0)

                        Button(editing ? "完成" : "编辑") {
                            withAnimation(.easeOut(duration: 0.18)) { editing.toggle() }
                        }
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }

                    LazyVGrid(columns: columns, spacing: Space.m) {
                        ForEach(store.all) { skill in
                            skillCard(skill)
                        }

                        newSkillCard
                    }

                    if store.canRestoreBuiltins {
                        Button {
                            store.restoreAllBuiltins()
                        } label: {
                            Label("恢复默认技能", systemImage: "arrow.counterclockwise")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.secondaryText)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.m)
                .padding(.bottom, Space.xl)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("快捷技能")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(GlassSoft.rSheet)
        .presentationDragIndicator(.visible)
        .sheet(item: $editorTarget) { skill in
            QuickSkillEditorSheet(
                skill: skill,
                onSave: { updated in store.update(updated) },
                onDelete: { store.remove(id: skill.id) }
            )
        }
        .sheet(isPresented: $creating) {
            QuickSkillEditorSheet(
                skill: nil,
                onSave: { created in store.update(created) },
                onDelete: nil
            )
        }
    }

    /// 附件三入口：相册 / 拍照 / 文件，每个都是一整块 ≥44pt 的可点区域
    private var batchBRow: some View {
        HStack(spacing: Space.m) {
            ForEach(BatchBSlot.allCases) { slot in
                Button {
                    guard isAvailable(slot) else { return }
                    Haptics.selection()
                    activate(slot)
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: slot.symbol)
                            .font(.gmIcon(16, weight: .medium))
                            .foregroundStyle(Theme.accentText)
                            .frame(width: 38, height: 38)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Theme.accentSoft)
                            )

                        Text(slot.title)
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isAvailable(slot))
                .opacity(isAvailable(slot) ? 1 : 0.45)
                .accessibilityLabel("从\(slot.title)添加附件")
            }
        }
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity)
        .background(Color.clear.glassPill())
    }

    /// 深度任务入口：显式可选模式，点进去先给计划再开跑
    private func deepTaskCard(_ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: Space.m) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.gmIcon(17, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.accentSoft)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("深度任务")
                        .font(.gmMeta.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("先拆计划，再并发调研，最后出离线图表报告")
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.gmIcon(11, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background {
                Color.clear.softControl(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("深度任务：先拆计划，再并发调研，最后生成离线报告")
    }

    private func isAvailable(_ slot: BatchBSlot) -> Bool {
        switch slot {
        case .album: return onAlbum != nil
        case .camera: return onCamera != nil
        case .files: return onFiles != nil
        }
    }

    private func activate(_ slot: BatchBSlot) {
        switch slot {
        case .album: onAlbum?()
        case .camera: onCamera?()
        case .files: onFiles?()
        }
    }

    private func skillCard(_ skill: QuickSkill) -> some View {
        Button {
            guard !editing else {
                editorTarget = skill
                return
            }
            // 展示仍是原来的列表；执行统一走注册表 + 分发器，模板与名称不变。
            let result = ActionDispatcher.dispatch(
                id: ActionRegistry.skillID(for: skill),
                context: ActionContext(tab: .home, origin: .chat)
            )
            switch result {
            case .needsInput(.seedPrompt(let text)):
                onRequest(.quickSkill(prompt: text, autoSend: false))
            case .openPage(.ask(let prompt, let autoSend)):
                guard let prompt else { return }
                onRequest(.quickSkill(prompt: prompt, autoSend: autoSend))
            default:
                return
            }
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: skill.symbol)
                        .font(.gmIcon(13, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle().fill(Theme.accentSoft)
                        )

                    Spacer(minLength: 0)

                    if editing {
                        Image(systemName: "pencil")
                            .font(.gmIcon(10, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                    } else if !skill.needsSubject {
                        Image(systemName: "arrow.up.right")
                            .font(.gmIcon(9, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }

                Text(skill.name)
                    .font(.gmMeta.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                Text(skill.summary)
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background {
                Color.clear
                    .softControl(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(skill.name)，\(skill.summary)")
    }

    private var newSkillCard: some View {
        Button {
            creating = true
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.gmIcon(15, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text("新建技能")
                    .font(.gmMeta.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .background {
                Color.clear
                    .softControl(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("新建技能")
    }

    private enum BatchBSlot: String, CaseIterable, Identifiable {
        case album, camera, files

        var id: String { rawValue }

        var title: String {
            switch self {
            case .album: return "相册"
            case .camera: return "拍照"
            case .files: return "文件"
            }
        }

        var symbol: String {
            switch self {
            case .album: return "photo.on.rectangle"
            case .camera: return "camera"
            case .files: return "folder"
            }
        }
    }
}

/// 新建 / 编辑一条技能。skill 为 nil 表示新建。
struct QuickSkillEditorSheet: View {
    let skill: QuickSkill?
    let onSave: (QuickSkill) -> Void
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var summary: String
    @State private var template: String
    @State private var needsSubject: Bool
    @State private var placeholder: String
    @State private var showDeleteConfirm = false

    init(
        skill: QuickSkill?,
        onSave: @escaping (QuickSkill) -> Void,
        onDelete: (() -> Void)?
    ) {
        self.skill = skill
        self.onSave = onSave
        self.onDelete = onDelete

        let base = skill ?? QuickSkill(
            id: "custom." + UUID().uuidString,
            name: "",
            summary: "",
            template: "",
            needsSubject: true,
            placeholder: "",
            isBuiltin: false,
            symbol: "bolt.fill"
        )
        _name = State(initialValue: base.name)
        _summary = State(initialValue: base.summary)
        _template = State(initialValue: base.template)
        _needsSubject = State(initialValue: base.needsSubject)
        _placeholder = State(initialValue: base.placeholder)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称与说明") {
                    TextField("例如：周报整理", text: $name)
                    TextField("一句话说明这个技能做什么", text: $summary)
                }

                Section {
                    TextEditor(text: $template)
                        .frame(minHeight: 140)
                        .font(.gmBody)
                } header: {
                    Text("任务模板")
                } footer: {
                    Text("这段会原样发给助手。写清要查什么、要什么格式，不要写人设或语气要求。")
                }

                Section {
                    Toggle("点开后在输入框补充对象", isOn: $needsSubject)
                    if needsSubject {
                        TextField("输入框提示，例如：owner/repo", text: $placeholder)
                    }
                } footer: {
                    Text("打开后：点技能会先把模板填进输入框等你补对象；关掉则点一下直接发送。")
                }

                if onDelete != nil {
                    Section {
                        Button("删除这个技能", role: .destructive) {
                            showDeleteConfirm = true
                        }
                    }
                }
            }
            .navigationTitle(skill == nil ? "新建技能" : "编辑技能")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { save() }
                        .disabled(!canSave)
                }
            }
            .confirmationDialog(
                "删除后不可恢复，内置技能可以在面板里恢复默认。",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
        .presentationDetents([.large])
    }

    private func save() {
        var next = skill ?? QuickSkill(
            id: "custom." + UUID().uuidString,
            name: name,
            summary: summary,
            template: template,
            needsSubject: needsSubject,
            placeholder: placeholder,
            isBuiltin: false,
            symbol: "bolt.fill"
        )
        next.name = name
        next.summary = summary
        next.template = template
        next.needsSubject = needsSubject
        next.placeholder = placeholder
        onSave(next)
        dismiss()
    }
}