import SwiftUI

/// 设置页 ›「我的规则」：透明展示用户自己立下的全部规矩，可逐条开关与删除。
///
/// 这些规则**只有启用时**才会追加到 systemPrompt；全关掉就等于完全没有额外格式限制。
struct UserRulesView: View {
    @State private var draft = ""

    var body: some View {
        List {
            Section {
                HStack(alignment: .bottom, spacing: Space.s) {
                    TextField(
                        "例如：介绍开源项目时先写能不能在 Windows 运行和安装命令",
                        text: $draft,
                        axis: .vertical
                    )
                    .font(.gmBody)
                    .lineLimit(1...4)

                    Button("添加") { add() }
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(canAdd ? Theme.accentText : Theme.tertiaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        .disabled(!canAdd)
                }
            } footer: {
                Text("在对话里说「以后记住：…」，鲸也会用 save_user_rule 把它存到这里。规则只在启用时生效，一条都没有时不会给模型任何额外限制。")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            if MemoryHub.shared.rules.isEmpty {
                Section {
                    Text("还没有规则。")
                        .font(.gmBody)
                        .foregroundStyle(Theme.secondaryText)
                }
            } else {
                Section {
                    ForEach(MemoryHub.shared.rules) { rule in
                        row(rule)
                    }
                    .onDelete { offsets in
                        MemoryHub.shared.removeRules(atOffsets: offsets)
                    }
                } header: {
                    Text("已记住 \(MemoryHub.shared.rules.count) 条 · 启用 \(MemoryHub.shared.enabledRuleCount) 条")
                        .font(.gmMeta)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("我的规则")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var canAdd: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func add() {
        guard MemoryHub.shared.remember(draft, layer: .rule, source: "manual") != nil else { return }
        draft = ""
    }

    private func row(_ rule: UserRule) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            Toggle(
                isOn: Binding(
                    get: { rule.enabled },
                    set: { MemoryHub.shared.setRuleEnabled($0, id: rule.id) }
                )
            ) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.displayText)
                        .font(.gmBody)
                        .foregroundStyle(rule.enabled ? Theme.textPrimary : Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(dateText(rule.createdAt) + " 立下")
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            .toggleStyle(.switch)

            Button {
                MemoryHub.shared.forget(id: rule.id)
            } label: {
                Image(systemName: "trash")
                    .font(.gmIcon(12, weight: .medium))
                    .foregroundStyle(Theme.coral)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除这条规则")
        }
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }
}