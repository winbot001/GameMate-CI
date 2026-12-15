import SwiftUI

/// 气泡底部那张可折叠的「检测到 N 条待办 · 勾选入库」卡片。
///
/// 行为：默认收起，只占一行；点开后才列条目。用户勾选、点「加入待办」，
/// 由调用方批量写进 `TodoStore` 并落一条 4 秒可撤销收据。
/// 原文一个字都不改——不勾选就什么都不会发生。
struct ActionableTodoCard: View {
    let todos: [ActionableTodo]
    let onCommit: ([ActionableTodo]) -> Void

    @State private var expanded = false
    @State private var selected: Set<String>
    @State private var committedCount: Int?

    init(todos: [ActionableTodo], onCommit: @escaping ([ActionableTodo]) -> Void) {
        self.todos = todos
        self.onCommit = onCommit
        // 默认勾上「AI 还没勾掉」的那些
        _selected = State(initialValue: Set(todos.filter { !$0.isAlreadyChecked }.map(\.id)))
    }

    private var selectedTodos: [ActionableTodo] {
        todos.filter { selected.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if expanded {
                Divider()
                    .overlay(Theme.stroke)
                    .padding(.horizontal, Space.s)

                VStack(spacing: 0) {
                    ForEach(todos) { item in
                        row(item)
                    }
                }
                .padding(.vertical, 2)

                if let committedCount {
                    Text("已加入 \(committedCount) 条待办，4 秒内可在底部撤销。")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.success)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Space.m)
                        .padding(.bottom, Space.s)
                } else {
                    commitButton
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surface2.opacity(0.7))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 0.5)
        )
    }

    // MARK: - 头

    private var header: some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
            Haptics.selection()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checklist")
                    .font(.gmIcon(12, weight: .semibold))
                    .foregroundStyle(Theme.accentText)

                Text("检测到 \(todos.count) 条待办 · 勾选入库")
                    .font(.gmCompactControl)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                Image(systemName: "chevron.down")
                    .font(.gmIcon(9, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
            .padding(.horizontal, Space.m)
            // 热区 ≥ 44pt
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("检测到 \(todos.count) 条待办，点开可以勾选入库")
    }

    // MARK: - 条目

    private func row(_ item: ActionableTodo) -> some View {
        Button {
            if selected.contains(item.id) {
                selected.remove(item.id)
            } else {
                selected.insert(item.id)
            }
            Haptics.selection()
        } label: {
            HStack(alignment: .top, spacing: Space.s) {
                Image(systemName: selected.contains(item.id) ? "checkmark.square.fill" : "square")
                    .font(.gmIcon(14))
                    .foregroundStyle(selected.contains(item.id) ? Theme.accentText : Theme.tertiaryText)
                    .padding(.top, 1)

                Text(item.title)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(committedCount != nil)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected.contains(item.id) ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    // MARK: - 提交

    private var commitButton: some View {
        Button {
            let picked = selectedTodos
            guard !picked.isEmpty else { return }
            onCommit(picked)
            Haptics.success()
            withAnimation(.easeOut(duration: 0.18)) {
                committedCount = picked.count
                expanded = false
            }
        } label: {
            Text(selected.isEmpty ? "先勾选要入库的条目" : "加入待办（\(selected.count) 条）")
                .font(.gmControl)
                .foregroundStyle(selected.isEmpty ? Theme.tertiaryText : Theme.onAccent)
                .padding(.horizontal, Space.m)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    Capsule().fill(selected.isEmpty ? Theme.surface3 : Theme.accent)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(selected.isEmpty)
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.m)
        .accessibilityLabel("加入待办")
    }
}

/// 聊天顶部那条「已整理早期 N 条对话摘要 ▾」。
///
/// 存在压缩摘要时才出现：点开看一眼模型现在记住的到底是什么，
/// 也可以一键重置，让它下次重新整理。
struct CompactionBanner: View {
    let messageCount: Int
    let summary: String
    let onReset: () -> Void

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
                Haptics.selection()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "text.append")
                        .font(.gmIcon(10, weight: .semibold))
                        .foregroundStyle(Theme.accentText)

                    Text("已整理早期 \(max(messageCount, 0)) 条对话摘要")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.gmIcon(8, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                        .rotationEffect(.degrees(expanded ? 180 : 0))

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("已整理早期 \(messageCount) 条对话摘要，点开查看")

            if expanded {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(summary)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        onReset()
                        Haptics.selection()
                        withAnimation(.easeOut(duration: 0.18)) { expanded = false }
                    } label: {
                        Text("重置整理")
                            .font(.gmCompactControl)
                            .foregroundStyle(Theme.accentText)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("重置对话整理")
                }
                .padding(.horizontal, 10)
                .padding(.bottom, Space.s)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surface2.opacity(0.6))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 0.5)
        )
    }
}