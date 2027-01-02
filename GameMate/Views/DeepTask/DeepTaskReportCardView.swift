import SwiftUI
import UIKit

/// 成品交付卡：报告标题、执行摘要、自验货结果、可勾选的行动清单、
/// 以及全屏阅读 / 导出 PDF / 分享 HTML / 收进资料库四个操作（热区全部 ≥44pt）。
struct DeepTaskReportCardView: View {
    let record: DeepTaskRecord

    @Environment(TodoStore.self) private var todos
    @Environment(DeepTaskCenter.self) private var center

    @State private var selectedActions: Set<Int> = []
    @State private var showReader = false
    @State private var shareItems: [Any] = []
    @State private var isSharing = false
    @State private var isExporting = false
    @State private var statusNote: String?

    private let columns = [
        GridItem(.flexible(), spacing: Space.s),
        GridItem(.flexible(), spacing: Space.s)
    ]

    var body: some View {
        Group {
            if let payload = record.report {
                content(payload)
            } else {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("报告还没生成")
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Text(record.progressText)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
        }
        .sheet(isPresented: $isSharing) {
            ActivityShareView(items: shareItems) {
                isSharing = false
            }
        }
        .fullScreenCover(isPresented: $showReader) {
            if let payload = record.report {
                DeepTaskReportReaderView(record: record, payload: payload)
            }
        }
    }

    // MARK: - 卡片主体

    private func content(_ payload: DeepTaskReportPayload) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            header(payload)
            summary(payload)
            verificationLine
            actionList(payload)
            if let statusNote {
                Text(statusNote)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actionGrid
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Color.clear.softControl(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func header(_ payload: DeepTaskReportPayload) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.gmIcon(13, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text("深度任务报告")
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.accentText)
                Spacer(minLength: 0)
                Text(Format.zhDateTime(payload.generatedAt))
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.tertiaryText)
            }

            Text(payload.title)
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Space.xs) {
                Text("\(record.terminalCount)/\(record.totalSteps) 步")
                if record.degradedCount > 0 {
                    Text("· \(record.degradedCount) 步降级")
                }
                if payload.validSources.count > 0 {
                    Text("· \(payload.validSources.count) 个来源")
                }
                if !payload.drawableSeries.isEmpty {
                    Text("· \(payload.drawableSeries.count) 组图表")
                }
                Spacer(minLength: 0)
            }
            .font(.gmMicroBadge)
            .foregroundStyle(Theme.tertiaryText)
        }
    }

    private func summary(_ payload: DeepTaskReportPayload) -> some View {
        Text(payload.executiveSummary)
            .font(.gmBody)
            .foregroundStyle(Theme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var verificationLine: some View {
        if let verification = record.verification {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: verification.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.gmIcon(12, weight: .semibold))
                    .foregroundStyle(verification.passed ? Theme.success : Theme.warning)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verification.summaryLine)
                        .font(.gmMeta.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(verification.issues.prefix(3).enumerated()), id: \.offset) { _, issue in
                        Text("· " + issue)
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func actionList(_ payload: DeepTaskReportPayload) -> some View {
        if !payload.actionItems.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Space.s) {
                    Text("行动清单")
                        .font(.gmSection)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                    Button {
                        toggleAll(payload)
                    } label: {
                        Text(selectedActions.count == payload.actionItems.count ? "全不选" : "全选")
                            .font(.gmCompactControl.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                ForEach(Array(payload.actionItems.enumerated()), id: \.offset) { index, item in
                    Button {
                        Haptics.selection()
                        if selectedActions.contains(index) {
                            selectedActions.remove(index)
                        } else {
                            selectedActions.insert(index)
                        }
                    } label: {
                        HStack(alignment: .top, spacing: Space.s) {
                            Image(systemName: selectedActions.contains(index) ? "checkmark.square.fill" : "square")
                                .font(.gmIcon(15, weight: .semibold))
                                .foregroundStyle(selectedActions.contains(index) ? Theme.accent : Theme.tertiaryText)
                                .frame(width: 22, height: 22)
                            Text(item)
                                .font(.gmMeta)
                                .foregroundStyle(Theme.textPrimary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item)
                    .accessibilityAddTraits(selectedActions.contains(index) ? [.isSelected, .isButton] : .isButton)
                }

                Button {
                    writeSelectedTodos(payload)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checklist")
                            .font(.gmIcon(11, weight: .semibold))
                        Text(selectedActions.isEmpty
                            ? "勾选后批量写入待办"
                            : "写入 \(selectedActions.count) 条待办")
                            .font(.gmCompactControl.weight(.semibold))
                    }
                    .foregroundStyle(selectedActions.isEmpty ? Theme.tertiaryText : Theme.accentText)
                    .padding(.horizontal, Space.m)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Capsule().fill(Theme.accentSoft))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(selectedActions.isEmpty)
            }
        }
    }

    // MARK: - 四个操作

    private var actionGrid: some View {
        LazyVGrid(columns: columns, spacing: Space.s) {
            actionTile(
                title: "全屏阅读报告",
                icon: "book.pages",
                busy: false
            ) {
                Haptics.selection()
                showReader = true
            }

            actionTile(
                title: isExporting ? "正在生成…" : "导出 PDF",
                icon: isExporting ? "hourglass" : "doc.richtext",
                busy: isExporting
            ) {
                exportPDF()
            }

            actionTile(
                title: "分享 HTML",
                icon: "square.and.arrow.up",
                busy: false
            ) {
                shareHTML()
            }

            actionTile(
                title: "收进资料库",
                icon: "books.vertical",
                busy: false
            ) {
                keepInLibrary()
            }
        }
    }

    private func actionTile(
        title: String,
        icon: String,
        busy: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: icon)
                        .font(.gmIcon(13, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                }
                Text(title)
                    .font(.gmCompactControl.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background {
                Color.clear.softControl(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isExporting)
        .accessibilityLabel(title)
    }

    // MARK: - 动作实现

    private var htmlContext: DeepTaskHTMLContext {
        let payload = record.report ?? DeepTaskReportPayload()
        return DeepTaskHTMLContext(
            goal: record.goal,
            stepCount: record.totalSteps,
            doneCount: record.doneCount,
            degradedCount: record.degradedCount,
            sourceCount: payload.validSources.count,
            userGuidance: record.userGuidance,
            generatedAt: payload.generatedAt
        )
    }

    private func toggleAll(_ payload: DeepTaskReportPayload) {
        Haptics.selection()
        if selectedActions.count == payload.actionItems.count {
            selectedActions.removeAll()
        } else {
            selectedActions = Set(payload.actionItems.indices)
        }
    }

    private func writeSelectedTodos(_ payload: DeepTaskReportPayload) {
        let items = selectedActions.sorted().compactMap { index -> TodoItem? in
            guard payload.actionItems.indices.contains(index) else { return nil }
            var item = TodoItem()
            item.title = payload.actionItems[index]
            item.notes = "来自深度任务：\(payload.title)"
            item.priority = .normal
            return item
        }
        guard !items.isEmpty else { return }

        for item in items {
            todos.add(item)
        }
        ActionReceiptStore.shared.record(
            action: "todo.add",
            target: payload.title,
            summary: "把 \(items.count) 条深度任务行动项写进待办",
            after: "新增 \(items.count) 条待办",
            payload: .removeTodos(items.map(\.id))
        )
        Haptics.success()
        selectedActions.removeAll()
        statusNote = "已写入 \(items.count) 条待办，4 秒内可在底部撤销"
    }

    private func keepInLibrary() {
        guard let payload = record.report else { return }
        let text = DeepTaskReportComposer.markdown(payload, context: htmlContext)
        Task { @MainActor in
            let outcome = await KnowledgeLibrary.shared.insert(
                text: text,
                title: "深度任务 · " + payload.title,
                kind: .note,
                sourceURL: payload.validSources.first?.url,
                tags: ["深度任务"]
            )
            if let outcome {
                Haptics.success()
                statusNote = outcome.receiptSummary
            } else {
                statusNote = KnowledgeLibrary.shared.lastError ?? "没收进资料库，再试一次"
            }
        }
    }

    private func shareHTML() {
        guard let payload = record.report else { return }
        guard let html = center.reportHTML(for: record) else {
            statusNote = "报告 HTML 还没落盘，稍后再试"
            return
        }
        guard let url = DeepTaskReportExporter.htmlFileURL(
            html: html,
            title: payload.title,
            date: payload.generatedAt
        ) else {
            statusNote = "HTML 写盘失败，再试一次"
            return
        }
        Haptics.success()
        shareItems = [url]
        isSharing = true
    }

    private func exportPDF() {
        guard !isExporting else { return }
        guard let payload = record.report else { return }
        isExporting = true
        statusNote = nil

        Task { @MainActor in
            defer { isExporting = false }
            guard let html = center.reportHTML(for: record) else {
                statusNote = "报告 HTML 还没落盘，稍后再试"
                return
            }
            guard let data = await DeepTaskReportExporter.pdfData(
                html: html,
                payload: payload,
                context: htmlContext
            ) else {
                statusNote = "PDF 没生成出来，可以先用「分享 HTML」"
                return
            }
            guard let url = DeepTaskReportExporter.pdfFileURL(
                data: data,
                title: payload.title,
                date: payload.generatedAt
            ) else {
                statusNote = "PDF 写盘失败，再试一次"
                return
            }
            Haptics.success()
            shareItems = [url]
            isSharing = true
        }
    }
}