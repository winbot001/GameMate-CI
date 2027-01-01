import SwiftUI
import UIKit
import UserNotifications

/// 设置 › 内容与通知 › 提醒与自动化：到期提醒、闹钟、用户自建定时任务与历史结果。
struct ProactiveCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(TodoStore.self) private var todos
    @State private var scheduled = ScheduledTaskStore.shared
    @State private var runs = ScheduledTaskRunStore.shared
    @State private var alarms: [AlarmScheduler.PendingAlarm] = []
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var pendingDeleteTask: ScheduledTask?
    @State private var pendingCancelAlarm: AlarmScheduler.PendingAlarm?

    var body: some View {
        let p = Mist.palette(scheme)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    reminderSection(p)
                    alarmSection(p)
                    taskSection(p)
                    resultSection(p)
                }
                .padding(.horizontal, MistMetric.hPadding)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(MistBackdrop(style: .soft))
            .navigationTitle("提醒与自动化")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task { await refresh() }
            .onAppear { runs.markAllRead() }
            .confirmationDialog(
                pendingDeleteTask.map { "删除定时任务「\($0.prompt)」？" } ?? "删除定时任务？",
                isPresented: Binding(get: { pendingDeleteTask != nil }, set: { if !$0 { pendingDeleteTask = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let task = pendingDeleteTask { scheduled.remove(id: task.id) }
                    pendingDeleteTask = nil
                }
                Button("取消", role: .cancel) { pendingDeleteTask = nil }
            } message: {
                Text("删除后该任务不再自动执行，历史结果保留。")
            }
            .confirmationDialog(
                "取消这个闹钟？",
                isPresented: Binding(get: { pendingCancelAlarm != nil }, set: { if !$0 { pendingCancelAlarm = nil } }),
                titleVisibility: .visible
            ) {
                Button("取消闹钟", role: .destructive) {
                    if let alarm = pendingCancelAlarm { AlarmScheduler.cancel(identifier: alarm.id) }
                    pendingCancelAlarm = nil
                    Task { await refresh() }
                }
                Button("保留", role: .cancel) { pendingCancelAlarm = nil }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private func refresh() async {
        alarms = await AlarmScheduler.pending()
        let status = await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
        notificationStatus = status
    }

    private var dueTodos: [TodoItem] {
        todos.active.filter { $0.dueDate != nil }.sorted { ($0.dueDate ?? Date()) < ($1.dueDate ?? Date()) }
    }

    private func sectionTitle(_ title: String, note: String? = nil, _ p: MistPalette) -> some View {
        HStack {
            Text(title).font(MistType.sectionTitle).foregroundStyle(p.textPrimary)
            Spacer(minLength: 0)
            if let note { Text(note).font(MistType.meta).foregroundStyle(p.textSecondary) }
        }
    }

    private func emptyRow(_ text: String, _ p: MistPalette) -> some View {
        Text(text)
            .font(MistType.body)
            .foregroundStyle(p.textSecondary)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mistPanel(cornerRadius: MistMetric.cardRadius)
    }

    private func rowCard<Content: View>(_ p: MistPalette, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, 14)
            .mistPanel(cornerRadius: MistMetric.cardRadius)
    }

    private func reminderSection(_ p: MistPalette) -> some View {
        Group {
            sectionTitle("通知权限", note: statusText, p)
            rowCard(p) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("到期提醒与定时任务通过系统通知送达")
                            .font(MistType.body)
                            .foregroundStyle(p.textPrimary)
                        Text("遵循现有静默时段与每日触达预算。")
                            .font(MistType.meta)
                            .foregroundStyle(p.textSecondary)
                    }
                    Spacer(minLength: 0)
                    if notificationStatus == .notDetermined {
                        Button("开启") {
                            Task {
                                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                                await Reminders.sync(todos.items)
                                await scheduled.resyncNotifications()
                                await refresh()
                            }
                        }
                        .font(MistType.compactControl.weight(.semibold))
                        .foregroundStyle(p.accent)
                        .frame(minHeight: 44)
                    } else if notificationStatus == .denied {
                        Button("去设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .font(MistType.compactControl.weight(.semibold))
                        .foregroundStyle(p.accent)
                        .frame(minHeight: 44)
                    }
                }
                .padding(.vertical, 10)
            }
            sectionTitle("到期提醒", note: "\(dueTodos.count) 条", p)
            if dueTodos.isEmpty {
                emptyRow("暂无到期提醒", p)
            } else {
                rowCard(p) {
                    ForEach(Array(dueTodos.prefix(6).enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: 10) {
                            Image(systemName: "bell")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(p.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(MistType.body.weight(.medium)).foregroundStyle(p.textPrimary).lineLimit(1)
                                Text(item.dueDate.map { Format.zhDateTime($0) } ?? "")
                                    .font(MistType.meta)
                                    .foregroundStyle(item.isOverdue ? p.up : p.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10)
                        if index < min(dueTodos.count, 6) - 1 {
                            Rectangle().fill(p.line).frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    private var statusText: String {
        switch notificationStatus {
        case .authorized: return "已允许"
        case .provisional: return "静默允许"
        case .denied: return "已拒绝"
        case .notDetermined: return "未设置"
        default: return "受限"
        }
    }

    private func alarmSection(_ p: MistPalette) -> some View {
        Group {
            sectionTitle("闹钟", note: "\(alarms.count) 个", p)
            if alarms.isEmpty {
                emptyRow("暂无闹钟。可以对鲸说「明天早上七点叫我」。", p)
            } else {
                rowCard(p) {
                    ForEach(Array(alarms.enumerated()), id: \.element.id) { index, alarm in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "alarm")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(p.accent)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(alarm.body.isEmpty ? "时间到了" : alarm.body)
                                    .font(MistType.body.weight(.medium))
                                    .foregroundStyle(p.textPrimary)
                                Text(alarm.date.map { Format.zhDateTime($0) } ?? "待触发")
                                    .font(MistType.meta)
                                    .foregroundStyle(p.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Button("取消") { pendingCancelAlarm = alarm }
                                .font(MistType.compactControl.weight(.semibold))
                                .foregroundStyle(p.up)
                                .frame(minHeight: 44)
                        }
                        .padding(.vertical, 8)
                        if index < alarms.count - 1 {
                            Rectangle().fill(p.line).frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    private func taskSection(_ p: MistPalette) -> some View {
        Group {
            sectionTitle("定时任务", note: "\(scheduled.tasks.count) 个", p)
            if scheduled.tasks.isEmpty {
                emptyRow("还没有定时任务。可以对鲸说「每天早上八点帮我整理 AI 新闻」。", p)
            } else {
                rowCard(p) {
                    ForEach(Array(scheduled.tasks.enumerated()), id: \.element.id) { index, task in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(p.accent)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.prompt)
                                    .font(MistType.body.weight(.medium))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(2)
                                Text(scheduled.describe(task))
                                    .font(MistType.meta)
                                    .foregroundStyle(p.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Button("删除", role: .destructive) { pendingDeleteTask = task }
                                .font(MistType.compactControl.weight(.semibold))
                                .foregroundStyle(p.up)
                                .frame(minHeight: 44)
                        }
                        .padding(.vertical, 8)
                        if index < scheduled.tasks.count - 1 {
                            Rectangle().fill(p.line).frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    private func resultSection(_ p: MistPalette) -> some View {
        Group {
            sectionTitle("历史结果", note: "\(runs.runs.count) 条", p)
            if runs.runs.isEmpty {
                emptyRow("还没有执行记录。定时任务到点后会在这里留下结果。", p)
            } else {
                ForEach(runs.runs.prefix(12)) { run in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(run.prompt)
                                .font(MistType.compactControl.weight(.semibold))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(Format.zhDateTime(run.createdAt))
                                .font(MistType.meta)
                                .foregroundStyle(p.textSecondary)
                        }
                        Text(run.text)
                            .font(MistType.body)
                            .foregroundStyle(run.failed ? p.up : p.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .mistPanel(cornerRadius: MistMetric.cardRadius)
                }
            }
        }
    }
}

/// 页内直嵌版本（保留旧调用名）
struct ProactiveCenterContent: View {
    var body: some View {
        ProactiveCenterView()
    }
}
