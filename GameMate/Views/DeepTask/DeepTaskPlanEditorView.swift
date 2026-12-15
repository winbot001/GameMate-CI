import SwiftUI

/// 阶段 1 的「可编辑步骤清单卡」：先给计划，再开跑。
///
/// 用户可以删掉不需要的步骤、追加一步、改标题 / 检索词 / 工具，也可以直接改总目标。
/// 点「开始执行」才进入阶段 2——不会一上来就替用户烧 API 额度。
struct DeepTaskPlanEditorView: View {
    let record: DeepTaskRecord

    @Environment(DeepTaskCenter.self) private var center
    @State private var goal: String
    @State private var plan: DeepTaskPlan
    @State private var isAdding = false
    @State private var newTitle = ""
    @State private var newTool: DeepTaskToolKind = .webSearch
    @FocusState private var newTitleFocused: Bool

    init(record: DeepTaskRecord) {
        self.record = record
        _goal = State(initialValue: record.goal)
        _plan = State(initialValue: record.plan)
    }

    private var canStart: Bool {
        !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !plan.steps.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                summaryCard
                goalCard
                stepsCard

                if let errorNote = record.errorNote, !errorNote.isEmpty {
                    Text(errorNote)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("先确认计划再开跑：每一步都会真的去查，查不到会如实降级，不会编数据。")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.l)
            .padding(.bottom, 96)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            startBar
        }
    }

    // MARK: - 摘要 / 目标

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "wand.and.stars")
                    .font(.gmIcon(13, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text("计划已就绪")
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("\(plan.steps.count) 步")
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.tertiaryText)
            }

            Text(plan.summary)
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Text("最多 \(record.budget.maxSteps) 步 · 并发 \(record.budget.maxConcurrency) · 单步 \(Int(record.budget.stepTimeoutSeconds)) 秒")
                .font(.gmMicroBadge)
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var goalCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("要调研的目标")
                .font(.gmSection)
                .foregroundStyle(Theme.textPrimary)

            TextField("例如：对比三款开源 RAG 框架的检索效果与部署成本", text: $goal, axis: .vertical)
                .font(.gmBody)
                .lineLimit(2...6)
                .padding(Space.m)
                .background {
                    Color.clear.softInset(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .onChange(of: goal) { _, value in
                    center.updateGoal(value)
                }
        }
    }

    // MARK: - 步骤

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("执行步骤")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isAdding.toggle()
                        newTitleFocused = isAdding
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isAdding ? "chevron.up" : "plus")
                            .font(.gmIcon(11, weight: .semibold))
                        Text(isAdding ? "收起" : "追加一步")
                            .font(.gmCompactControl.weight(.semibold))
                    }
                    .foregroundStyle(Theme.accentText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if isAdding {
                addStepRow
            }

            ForEach($plan.steps) { $step in
                stepCard($step)
            }

            if plan.steps.isEmpty {
                Text("计划空了，点「追加一步」至少加一步才能开跑。")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func stepCard(_ step: Binding<DeepTaskStep>) -> some View {
        let index = plan.steps.firstIndex(where: { $0.id == step.wrappedValue.id }) ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Space.s) {
                Text("\(index + 1)")
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Theme.accentSoft))

                Menu {
                    ForEach(DeepTaskToolKind.allCases) { kind in
                        Button {
                            step.wrappedValue.toolHint = kind
                        } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: step.wrappedValue.toolHint.symbol)
                            .font(.gmIcon(10, weight: .semibold))
                        Text(step.wrappedValue.toolHint.title)
                            .font(.gmMicroBadge)
                    }
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(Theme.accentSoft))
                    .contentShape(Capsule())
                }
                .accessibilityLabel("这一步用哪个工具")

                Spacer(minLength: 0)

                Button {
                    Haptics.selection()
                    withAnimation(.easeOut(duration: 0.16)) {
                        removeStep(id: step.wrappedValue.id)
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.gmIcon(12, weight: .semibold))
                        .foregroundStyle(Theme.destructiveText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删掉这一步")
            }

            TextField("这一步要做什么", text: step.title)
                .font(.gmBody.weight(.medium))
                .textFieldStyle(.plain)

            TextField("检索词 / 查询目标", text: step.query)
                .font(.gmMeta)
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.secondaryText)

            if !step.wrappedValue.expectedOutput.isEmpty {
                Text(step.wrappedValue.expectedOutput)
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Color.clear.softControl(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var addStepRow: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            TextField("新步骤，例如：核对官方定价页", text: $newTitle)
                .font(.gmBody)
                .focused($newTitleFocused)
                .padding(.horizontal, Space.m)
                .frame(minHeight: 44)
                .background {
                    Color.clear.softInset(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

            HStack(spacing: Space.s) {
                Menu {
                    ForEach(DeepTaskToolKind.allCases) { kind in
                        Button {
                            newTool = kind
                        } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: newTool.symbol)
                            .font(.gmIcon(10, weight: .semibold))
                        Text(newTool.title)
                            .font(.gmCompactControl)
                    }
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, Space.m)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(Theme.accentSoft))
                    .contentShape(Capsule())
                }

                Spacer(minLength: 0)

                Button {
                    appendStep()
                } label: {
                    Text("加进计划")
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, Space.l)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(Theme.gradient))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
            }
        }
        .padding(Space.m)
        .background {
            Color.clear.softControl(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - 底部开跑

    private var startBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Theme.stroke)
                .frame(height: 1)

            Button {
                guard canStart else { return }
                Haptics.success()
                center.updateGoal(goal)
                center.approvePlan(plan)
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "play.fill")
                        .font(.gmIcon(14, weight: .semibold))
                    Text("开始执行 · \(plan.steps.count) 步")
                        .font(.gmControl.weight(.semibold))
                }
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Capsule().fill(Theme.gradient))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canStart)
            .opacity(canStart ? 1 : 0.45)
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
            .accessibilityLabel("开始执行深度任务")
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - 操作

    private func appendStep() {
        let text = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let step = DeepTaskStep(
            id: "custom-" + String(UUID().uuidString.prefix(8)),
            title: text,
            query: text,
            toolHint: newTool,
            expectedOutput: "",
            dependsOn: [],
            status: .pending
        )
        plan.steps.append(step)
        newTitle = ""
        isAdding = false
        Haptics.selection()
    }

    private func removeStep(id: String) {
        let removedIndex = plan.steps.firstIndex(where: { $0.id == id })
        plan.steps.removeAll { $0.id == id }
        for index in plan.steps.indices {
            plan.steps[index].dependsOn.removeAll { $0 == id }
        }
        // 删掉中间步骤后，后面步骤的依赖可能指向已删项：本地只保留仍存在的前序步骤
        if removedIndex != nil {
            let valid = Set(plan.steps.map(\.id))
            for index in plan.steps.indices {
                plan.steps[index].dependsOn = plan.steps[index].dependsOn.filter { valid.contains($0) }
            }
        }
    }
}