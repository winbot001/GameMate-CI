import SwiftUI

/// 深度任务全屏流程页：拆解 → 确认计划 → 执行进度 → 交付卡。
///
/// 入口在对话输入框的「+」面板（也可以从顶部菜单的任务历史进来）。
/// 普通聊天路径完全不经过这里：不开深度任务就不会有任何额外提示词或额外请求。
struct DeepTaskFlowView: View {
    /// 从输入框带进来的目标（可为空）
    var initialGoal: String = ""

    @Environment(DeepTaskCenter.self) private var center
    @Environment(\.dismiss) private var dismiss

    @State private var goalDraft = ""
    @State private var showHistory = false
    /// Phase 4 云端引擎：配对了才会有第二种跑法
    @State private var cloudConfig = CloudBridgeConfig.shared
    @State private var cloudTasks = CloudDeepTaskCenter.shared

    /// 这一次要不要走云端
    private var usesCloudEngine: Bool {
        cloudConfig.isReady && cloudConfig.preferCloudForDeepTasks
    }

    var body: some View {
        NavigationStack {
            Group {
                if usesCloudEngine, let cloudActive = cloudTasks.active {
                    cloudContent(cloudActive)
                } else if let active = center.active {
                    activeContent(active)
                } else {
                    goalEntry
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("深度任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .font(.gmControl.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.selection()
                        showHistory = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.gmIcon(16, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("深度任务历史")
                }
            }
            .sheet(isPresented: $showHistory) {
                DeepTaskHistoryView()
            }
            .onAppear {
                if center.active == nil, goalDraft.isEmpty {
                    goalDraft = initialGoal
                }
            }
        }
    }

    // MARK: - 各阶段

    @ViewBuilder
    private func activeContent(_ active: DeepTaskRecord) -> some View {
        switch active.status {
        case .planning:
            planning

        case .awaitingApproval:
            DeepTaskPlanEditorView(record: active)

        case .running, .verifying:
            ScrollView {
                VStack(spacing: Space.m) {
                    DeepTaskProgressBoardView(record: active)
                    if active.report != nil {
                        DeepTaskReportCardView(record: active)
                    }
                }
                .padding(Space.l)
            }

        case .paused:
            ScrollView {
                VStack(spacing: Space.m) {
                    DeepTaskProgressBoardView(record: active)
                    if active.report != nil {
                        DeepTaskReportCardView(record: active)
                    }
                    hintBox("已经完成的步骤成果都保留着，点「继续执行」会跳过它们，只跑剩下的。")
                }
                .padding(Space.l)
            }

        case .completed:
            ScrollView {
                VStack(spacing: Space.m) {
                    if active.report != nil {
                        DeepTaskReportCardView(record: active)
                    } else {
                        hintBox("任务跑完了，但报告没生成出来，可以在历史里再打开一次。")
                    }
                    DeepTaskProgressBoardView(record: active)
                }
                .padding(Space.l)
            }

        case .failed, .canceled:
            ScrollView {
                VStack(spacing: Space.m) {
                    hintBox(active.errorNote ?? "这次没跑完。已经完成的步骤成果都保留着。")
                    DeepTaskProgressBoardView(record: active)
                    if active.pendingCount > 0 {
                        Button {
                            Haptics.success()
                            center.resumeExecution()
                        } label: {
                            Text("继续执行剩下的 \(active.pendingCount) 步")
                                .font(.gmControl.weight(.semibold))
                                .foregroundStyle(Theme.onAccent)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Capsule().fill(Theme.gradient))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("继续执行剩下的步骤")
                    }
                }
                .padding(Space.l)
            }
        }
    }

    private var planning: some View {
        VStack(spacing: Space.m) {
            ProgressView()
            Text("正在把目标拆成可执行的步骤…")
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 新建入口

    private var goalEntry: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("一次跑完复杂调研")
                        .font(.gmPageTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("先给可编辑的计划，再按依赖并发查实据，跑完自动质检并生成离线 HTML 报告。中途可以暂停、续跑，也可以插话改方向。")
                        .font(.gmBody)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("要调研什么")
                        .font(.gmSection)
                        .foregroundStyle(Theme.textPrimary)

                    TextField(
                        "例如：对比三款开源 RAG 框架的检索效果、社区活跃度与部署成本，给出选型建议",
                        text: $goalDraft,
                        axis: .vertical
                    )
                    .font(.gmBody)
                    .lineLimit(3...8)
                    .padding(Space.m)
                    .background {
                        Color.clear.softInset(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .accessibilityLabel("深度任务目标")
                }

                // Phase 4：配对了才出现「本地 / 云端」。没配对时这里一个字都不多。
                if cloudConfig.isReady {
                    VStack(alignment: .leading, spacing: Space.s) {
                        CloudEngineCapsule(mode: usesCloudEngine ? .cloud : .local) { mode in
                            cloudConfig.setPreferCloudForDeepTasks(mode == .cloud)
                        }
                        Text(usesCloudEngine
                             ? "提交后可以直接关掉 App，云端跑完再回来接着看；超时或断网可以一键回退本地。"
                             : "全部在本机跑，断网也能用；计划可以先改再开跑。")
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.tertiaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Button {
                    let goal = goalDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !goal.isEmpty else { return }
                    Haptics.selection()
                    if usesCloudEngine {
                        Task {
                            if await cloudTasks.submit(goal: goal) {
                                cloudTasks.startPolling()
                            }
                        }
                    } else {
                        Task { await center.startNewTask(goal: goal) }
                    }
                } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: usesCloudEngine ? "cloud.fill" : "wand.and.stars")
                            .font(.gmIcon(14, weight: .semibold))
                        Text(primaryActionTitle)
                            .font(.gmControl.weight(.semibold))
                    }
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(Theme.gradient))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isPrimaryActionDisabled)
                .opacity(goalDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                .accessibilityLabel(primaryActionTitle)

                if let error = primaryErrorText, !error.isEmpty {
                    Text(error)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 4) {
                    if usesCloudEngine {
                        Label("交给腾讯云 Hermes 跑，关掉 App 也不会停", systemImage: "cloud")
                        Label("提交后用任务 id 轮询，回来接着看进度", systemImage: "arrow.triangle.2.circlepath")
                        Label("云端不可用时可一键回退到本地执行", systemImage: "arrow.uturn.backward")
                    } else {
                        Label("全部在本机跑，任务是本地 JSON，报告是离线单文件 HTML", systemImage: "lock.shield")
                        Label("默认最多 12 步、并发 3、单步 25 秒、全程 5 分钟硬上限", systemImage: "gauge.with.dots.needle.33percent")
                        Label("查不到就如实标成缺口，不编参数，也不会拖垮整个任务", systemImage: "exclamationmark.bubble")
                    }
                }
                .font(.gmMicroBadge)
                .foregroundStyle(Theme.tertiaryText)

                Button {
                    Haptics.selection()
                    showHistory = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.gmIcon(11, weight: .semibold))
                        Text("查看过往深度任务")
                            .font(.gmCompactControl.weight(.semibold))
                    }
                    .foregroundStyle(Theme.accentText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - 云端引擎（Phase 4）

    private var primaryActionTitle: String {
        if usesCloudEngine {
            return cloudTasks.isBusy ? "正在提交…" : "交给云端跑完"
        }
        return center.isPlanning ? "正在拆解…" : "先拆一份计划"
    }

    private var isPrimaryActionDisabled: Bool {
        let blank = goalDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return blank || (usesCloudEngine ? cloudTasks.isBusy : center.isPlanning)
    }

    private var primaryErrorText: String? {
        usesCloudEngine ? cloudTasks.lastError : center.lastError
    }

    /// 云端口任务面板：进度 + 成品 + 取消 + 回退本地。
    @ViewBuilder
    private func cloudContent(_ snapshot: CloudTaskSnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.s) {
                    Image(systemName: "cloud.fill")
                        .font(.gmIcon(15, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                    Text(snapshot.status.title)
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                    if snapshot.status.isActive {
                        ProgressView().controlSize(.small)
                    }
                }

                ProgressView(value: snapshot.clampedProgress)
                    .tint(Theme.accent)

                Text(snapshot.progressText)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(snapshot.goal)
                    .font(.gmBody)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if let note = snapshot.errorNote, !note.isEmpty {
                    hintBox(note)
                }

                if let record = cloudTasks.record(for: snapshot) {
                    DeepTaskReportCardView(record: record)
                }

                if snapshot.status.isActive {
                    Button {
                        Haptics.selection()
                        Task { await cloudTasks.cancelActive() }
                    } label: {
                        HStack(spacing: Space.s) {
                            Image(systemName: "stop.circle")
                                .font(.gmIcon(13, weight: .semibold))
                            Text("取消云端任务")
                                .font(.gmControl.weight(.semibold))
                        }
                        .foregroundStyle(Theme.warning)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.clear.insetCapsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消云端任务")
                }

                if cloudTasks.lastFailure != nil {
                    hintBox("云端这条路这次没走通。可以一键改回本地执行，目标与已拿到的内容都不丢。")
                    Button {
                        fallbackToLocal(snapshot)
                    } label: {
                        HStack(spacing: Space.s) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.gmIcon(13, weight: .semibold))
                            Text("改用本地执行")
                                .font(.gmControl.weight(.semibold))
                        }
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Capsule().fill(Theme.gradient))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("改用本地引擎执行这个任务")
                }

                Button {
                    Haptics.selection()
                    cloudTasks.stopPolling()
                    cloudTasks.dismissActive()
                } label: {
                    Text("收起")
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(Space.l)
        }
        .task(id: snapshot.id) {
            cloudTasks.startPolling()
        }
        .onDisappear {
            cloudTasks.stopPolling()
        }
    }

    /// 一键回退：把目标原样交给本地引擎，云端面板收起。
    private func fallbackToLocal(_ snapshot: CloudTaskSnapshot) {
        Haptics.selection()
        let goal = snapshot.goal
        goalDraft = goal
        cloudTasks.stopPolling()
        cloudTasks.dismissActive()
        Task { await center.startNewTask(goal: goal) }
    }

    // MARK: - 小零件

    private func hintBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            Image(systemName: "info.circle")
                .font(.gmIcon(13, weight: .semibold))
                .foregroundStyle(Theme.accentText)
            Text(text)
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}