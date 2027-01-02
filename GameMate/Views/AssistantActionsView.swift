import SwiftUI

/// 设置 › 数据与隐私 › 助手动作：收据时间线、4 秒撤销与清除确认。
struct AssistantActionsView: View {
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var receipts = ActionReceiptStore.shared
    @State private var confirmClear = false

    var body: some View {
        let p = Mist.palette(scheme)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if receipts.receipts.isEmpty {
                        Text("助手还没动过手。让它记待办、写日记、排日程之后，这里会留下收据。")
                            .font(MistType.body)
                            .foregroundStyle(p.textSecondary)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .mistPanel(cornerRadius: MistMetric.cardRadius)
                    } else {
                        HStack {
                            Text("共 \(receipts.receipts.count) 条 · 只在本机")
                                .font(MistType.meta)
                                .foregroundStyle(p.textSecondary)
                            Spacer(minLength: 0)
                            Button("清空记录", role: .destructive) { confirmClear = true }
                                .font(MistType.compactControl.weight(.semibold))
                                .foregroundStyle(p.up)
                                .frame(minHeight: 44)
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(receipts.receipts.prefix(60).enumerated()), id: \.element.id) { index, receipt in
                                row(receipt, p)
                                if index < min(receipts.receipts.count, 60) - 1 {
                                    Rectangle().fill(p.line).frame(height: 1).padding(.leading, 14)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .mistPanel(cornerRadius: MistMetric.cardRadius)
                    }
                }
                .padding(.horizontal, MistMetric.hPadding)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(MistBackdrop(style: .soft))
            .navigationTitle("助手动作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.fontWeight(.semibold)
                }
            }
            .confirmationDialog("清空全部动作收据？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) { receipts.clear() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清空后无法回看或撤销这些动作，不会回滚已经写入的数据。")
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private func row(_ receipt: ActionReceipt, _ p: MistPalette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: receipt.undone ? "arrow.uturn.backward.circle" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(receipt.undone ? p.textSecondary : p.accent)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(receipt.summary)
                    .font(MistType.body.weight(.medium))
                    .foregroundStyle(receipt.undone ? p.textSecondary : p.textPrimary)
                    .strikethrough(receipt.undone, color: p.textSecondary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(Calendar.current.isDateInToday(receipt.createdAt) ? Format.zhTime(receipt.createdAt) : Format.zhDateTime(receipt.createdAt))
                        .font(MistType.meta)
                        .foregroundStyle(p.textSecondary)
                    if receipt.undone { Text("已撤销").font(MistType.meta).foregroundStyle(p.textSecondary) }
                    else if receipt.undoable { Text("4 秒内可撤销").font(MistType.meta).foregroundStyle(p.textSecondary) }
                }
            }
            Spacer(minLength: 0)
            if receipt.undoable, !receipt.undone {
                Button("撤销") {
                    Task { @MainActor in _ = await receipts.undo(id: receipt.id, todos: todos, diary: diary) }
                }
                .font(MistType.compactControl.weight(.semibold))
                .foregroundStyle(p.accent)
                .frame(minHeight: 44)
            }
        }
        .padding(.vertical, 9)
    }
}
