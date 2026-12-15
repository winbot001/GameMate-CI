import SwiftUI

/// 深度任务历史：过往未完成 / 已完成的任务都能在这里找到，
/// 点开就能从断点继续跑，往左滑可以删掉。
struct DeepTaskHistoryView: View {
    @Environment(DeepTaskCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: DeepTaskIndexEntry?

    var body: some View {
        NavigationStack {
            Group {
                if center.history.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(center.history) { entry in
                            row(entry)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 4, leading: Space.l, bottom: 4, trailing: Space.l))
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        pendingDelete = entry
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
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
            }
            .task { center.refreshHistory() }
            .confirmationDialog(
                "删除后这份任务的步骤与报告都会从本机移除。",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let entry = pendingDelete {
                        center.deleteRecord(id: entry.id)
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: Space.s) {
            Image(systemName: "tray")
                .font(.gmIcon(28, weight: .regular))
                .foregroundStyle(Theme.tertiaryText)
            Text("还没有深度任务")
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)
            Text("在对话输入框的「+」里打开「深度任务」，把大问题拆成几步慢慢查。")
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ entry: DeepTaskIndexEntry) -> some View {
        Button {
            Haptics.selection()
            center.openRecord(id: entry.id)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: Space.s) {
                    Image(systemName: statusSymbol(entry.status))
                        .font(.gmIcon(12, weight: .semibold))
                        .foregroundStyle(statusColor(entry.status))
                    Text(entry.goal)
                        .font(.gmBody.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }

                HStack(spacing: Space.xs) {
                    Text(entry.status.title)
                        .font(.gmMicroBadge)
                        .foregroundStyle(statusColor(entry.status))
                    Text("·")
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                    Text(entry.progressText)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                    if entry.hasReport {
                        Text("· 有报告")
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.accentText)
                    }
                    Spacer(minLength: 0)
                    Text(Format.zhDateTime(entry.updatedAt))
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Color.clear.softControl(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.goal)，\(entry.status.title)")
    }

    private func statusSymbol(_ status: DeepTaskStatus) -> String {
        switch status {
        case .planning, .awaitingApproval: return "wand.and.stars"
        case .running: return "arrow.triangle.2.circlepath"
        case .paused: return "pause.circle"
        case .verifying: return "checkmark.seal"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .canceled: return "xmark.circle"
        }
    }

    private func statusColor(_ status: DeepTaskStatus) -> Color {
        switch status {
        case .completed: return Theme.success
        case .failed: return Theme.destructiveText
        case .running, .verifying: return Theme.accent
        case .awaitingApproval, .paused: return Theme.warning
        case .planning, .canceled: return Theme.tertiaryText
        }
    }
}