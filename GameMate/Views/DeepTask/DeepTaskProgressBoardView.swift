import SwiftUI

/// 执行中的实时进度板：可折叠、每步状态徽章、耗时、暂停 / 继续 / 取消，
/// 以及「中途插话」输入框。同一个视图有两种形态：
/// - `compact == true`：贴在对话页顶部的窄条，点一下进全屏；
/// - `compact == false`：全屏任务页里的完整面板。
struct DeepTaskProgressBoardView: View {
    let record: DeepTaskRecord
    var compact: Bool = false
    var onOpen: (() -> Void)? = nil

    @Environment(DeepTaskCenter.self) private var center
    @State private var expanded = true
    @State private var guidance = ""
    @FocusState private var guidanceFocused: Bool

    private var fraction: Double {
        guard record.totalSteps > 0 else { return 0 }
        return Double(record.terminalCount) / Double(record.totalSteps)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : Space.m) {
            header
            progressBar

            if compact {
                compactSummary
            } else if expanded {
                stepList
                controls
                guidanceComposer
                budgetLine
                verificationBlock
            }
        }
        .padding(compact ? Space.m : Space.l)
        .background {
            if compact {
                Color.clear.glassPill()
            } else {
                Color.clear.softControl(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .center, spacing: Space.s) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(record.status.title)
                    .font(.gmCompactControl.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(compact ? shortProgressText : record.progressText)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(compact ? 1 : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            if compact {
                if let onOpen {
                    Button {
                        Haptics.selection()
                        onOpen()
                    } label: {
                        HStack(spacing: 4) {
                            Text("查看")
                                .font(.gmCompactControl.weight(.semibold))
                            Image(systemName: "chevron.right")
                                .font(.gmIcon(10, weight: .semibold))
                        }
                        .foregroundStyle(Theme.accentText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开深度任务")
                }
            } else {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.gmIcon(13, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "收起任务进度" : "展开任务进度")
            }
        }
    }

    private var shortProgressText: String {
        switch record.status {
        case .running, .paused:
            return "步骤 \(record.terminalCount)/\(record.totalSteps)"
        default:
            return record.verification?.summaryLine ?? record.progressText
        }
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.stroke.opacity(0.6))
                Capsule()
                    .fill(Theme.gradient)
                    .frame(width: max(0, proxy.size.width * fraction))
            }
        }
        .frame(height: 5)
        .accessibilityLabel("任务进度")
        .accessibilityValue("\(Int(fraction * 100))%")
    }

    // MARK: - 紧凑形态

    private var compactSummary: some View {
        HStack(spacing: Space.xs) {
            Text("\(record.doneCount) 步完成")
            if record.degradedCount > 0 {
                Text("· \(record.degradedCount) 步降级")
            }
            if let verification = record.verification {
                Text("· \(verification.sourceCount) 个来源")
            }
            Spacer(minLength: 0)
        }
        .font(.gmMicroBadge)
        .foregroundStyle(Theme.tertiaryText)
    }

    // MARK: - 完整形态

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(record.plan.steps) { step in
                stepRow(step)
            }
        }
    }

    private func stepRow(_ step: DeepTaskStep) -> some View {
        let note = record.note(stepID: step.id)
        return HStack(alignment: .top, spacing: Space.s) {
            Image(systemName: step.status.symbol)
                .font(.gmIcon(13, weight: .semibold))
                .foregroundStyle(color(for: step.status))
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(step.displayTitle)
                        .font(.gmMeta.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    Text(step.toolHint.title)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                    Spacer(minLength: 0)
                    Text(step.status.title)
                        .font(.gmMicroBadge)
                        .foregroundStyle(color(for: step.status))
                }

                if let note {
                    HStack(spacing: 6) {
                        Text(note.metaLine)
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.tertiaryText)
                        if step.retryCount > 0 {
                            Text("重试 \(step.retryCount) 次")
                                .font(.gmMicroBadge)
                                .foregroundStyle(Theme.warning)
                        }
                        Spacer(minLength: 0)
                    }
                }

                if let errorNote = step.errorNote ?? note?.errorNote, !errorNote.isEmpty {
                    Text(errorNote)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.warning)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private var controls: some View {
        HStack(spacing: Space.s) {
            switch record.status {
            case .running:
                actionButton(title: "暂停", icon: "pause.fill", enabled: true) {
                    center.pause()
                }
                actionButton(title: "取消", icon: "xmark", enabled: true, destructive: true) {
                    center.cancel()
                }
            case .paused, .awaitingApproval:
                actionButton(title: "继续执行", icon: "play.fill", enabled: true) {
                    center.resumeExecution()
                }
                actionButton(title: "取消", icon: "xmark", enabled: true, destructive: true) {
                    center.cancel()
                }
            case .verifying:
                HStack(spacing: Space.s) {
                    ProgressView().controlSize(.small)
                    Text("正在自检并生成报告…")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                }
            case .completed, .failed, .canceled:
                if record.report != nil, let onOpen {
                    actionButton(title: "查看报告", icon: "doc.text.magnifyingglass", enabled: true) {
                        onOpen()
                    }
                }
            case .planning:
                HStack(spacing: Space.s) {
                    ProgressView().controlSize(.small)
                    Text("正在拆解目标…")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func actionButton(
        title: String,
        icon: String,
        enabled: Bool,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            guard enabled else { return }
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.gmIcon(11, weight: .semibold))
                Text(title)
                    .font(.gmCompactControl.weight(.semibold))
            }
            .foregroundStyle(destructive ? Theme.destructiveText : Theme.accentText)
            .padding(.horizontal, Space.m)
            .frame(minWidth: 44, minHeight: 44)
            .background {
                Capsule().fill((destructive ? Theme.coral : Theme.accent).opacity(0.10))
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(title)
    }

    private var guidanceComposer: some View {
        HStack(spacing: Space.s) {
            TextField("中途补充指令，例如：把竞品 C 换成 D", text: $guidance)
                .font(.gmMeta)
                .focused($guidanceFocused)
                .submitLabel(.send)
                .onSubmit(sendGuidance)
                .padding(.horizontal, Space.m)
                .frame(minHeight: 44)
                .background {
                    Color.clear.softInset(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

            Button(action: sendGuidance) {
                Image(systemName: "arrow.up")
                    .font(.gmIcon(14, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Theme.gradient))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(guidance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(guidance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
            .accessibilityLabel("发出中途指令")
        }
    }

    private func sendGuidance() {
        let text = guidance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guidance = ""
        guidanceFocused = false
        Haptics.selection()
        Task { await center.injectGuidance(text) }
    }

    private var budgetLine: some View {
        Text("并发 \(record.budget.maxConcurrency) · 单步 \(Int(record.budget.stepTimeoutSeconds)) 秒 · 全程上限 \(Int(record.budget.maxTotalDurationSeconds / 60)) 分钟 · 最多 \(record.budget.maxSteps) 步")
            .font(.gmMicroBadge)
            .foregroundStyle(Theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var verificationBlock: some View {
        if let verification = record.verification {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: verification.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.gmIcon(12, weight: .semibold))
                        .foregroundStyle(verification.passed ? Theme.success : Theme.warning)
                    Text(verification.summaryLine)
                        .font(.gmMeta.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(verification.issues.prefix(4).enumerated()), id: \.offset) { _, issue in
                    Text("· " + issue)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !verification.fixedIssues.isEmpty {
                    Text("已定向修补：\(verification.fixedIssues.count) 处缺口")
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }

    // MARK: - 配色

    private var statusColor: Color {
        switch record.status {
        case .running, .planning, .verifying: return Theme.accent
        case .paused, .awaitingApproval: return Theme.warning
        case .completed: return Theme.success
        case .failed: return Theme.destructiveText
        case .canceled: return Theme.tertiaryText
        }
    }

    private func color(for status: DeepTaskStepStatus) -> Color {
        switch status {
        case .done: return Theme.success
        case .degraded: return Theme.warning
        case .skipped: return Theme.tertiaryText
        case .running, .retrying: return Theme.accent
        case .pending: return Theme.secondaryText
        }
    }
}