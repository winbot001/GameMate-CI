import SwiftUI
import UIKit

/// 设置 › AI 与偏好 › 记忆与规则（三层记忆 + 我的规则合并入口）。
struct MemoryCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var facts: [AssistantMemoryFact] = []
    @State private var rules: [UserRule] = []
    @State private var newRule = ""
    @State private var confirmClear = false
    @State private var pendingDeleteRule: UserRule?
    @State private var showMemoryEditor = false
    var embedded: Bool = false

    init(embedded: Bool = false) {
        self.embedded = embedded
    }

    private var groups: [(layer: AssistantMemoryFact.Layer, items: [AssistantMemoryFact])] {
        AssistantMemoryFact.Layer.allCases.compactMap { layer in
            let items = facts.filter { $0.layer == layer }
            return items.isEmpty ? nil : (layer, items)
        }
    }

    var body: some View {
        if embedded {
            pageContent
        } else {
            NavigationStack {
                pageContent
                    .navigationTitle("记忆与规则")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { dismiss() }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .presentationDetents([.large])
            .presentationCornerRadius(GlassSoft.rSheet)
        }
    }

    private var pageContent: some View {
        let p = Mist.palette(scheme)
        return ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    intro(p)
                    WorkMemoryLibrary()
                    memorySection(p)
                    rulesSection(p)
                }
                .padding(.horizontal, MistMetric.hPadding)
                .padding(.top, 8)
                .padding(.bottom, 28)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(MistBackdrop(style: .soft))
            .task { reload() }
            .sheet(isPresented: $showMemoryEditor, onDismiss: { reload() }) {
                MemoryView()
            }
            .confirmationDialog("清空全部记忆？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    MemoryHub.shared.forgetAll(layer: .profile)
                    MemoryHub.shared.forgetAll(layer: .recent)
                    MemoryHub.shared.forgetAll(layer: .pattern)
                    WorkInbox.shared.clearMemories()
                    reload()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只清掉本机保存的记忆，不影响对话历史与规则。")
            }
            .confirmationDialog(
                pendingDeleteRule.map { "删除规则「\($0.displayText)」？" } ?? "删除规则？",
                isPresented: Binding(get: { pendingDeleteRule != nil }, set: { if !$0 { pendingDeleteRule = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let rule = pendingDeleteRule { MemoryHub.shared.forget(id: rule.id) }
                    pendingDeleteRule = nil
                    reload()
                }
                Button("取消", role: .cancel) { pendingDeleteRule = nil }
            } message: {
                Text("删除后需要重新添加才能恢复。")
            }
        }

    private func reload() {
        facts = MemoryHub.shared.memoryFacts()
        rules = MemoryHub.shared.rules
    }

    private func intro(_ p: MistPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("三层记忆与我的规则都只存在本机。删掉之后下一次对话就不再带上。")
                .font(MistType.body)
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                chip("长期偏好 \(facts.filter { $0.layer == .longTerm }.count)", p)
                chip("近期惦记 \(facts.filter { $0.layer == .recentFocus }.count)", p)
                chip("行为规律 \(facts.filter { $0.layer == .patterns }.count)", p)
                chip("规则 \(rules.count)", p)
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mistPanel(cornerRadius: MistMetric.cardRadius)
    }

    private func chip(_ text: String, _ p: MistPalette) -> some View {
        Text(text)
            .font(MistType.sans(11, weight: .semibold, relativeTo: .caption1))
            .foregroundStyle(p.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(p.textSecondary.opacity(0.10)))
    }

    @ViewBuilder
    private func memorySection(_ p: MistPalette) -> some View {
        HStack {
            Text("三层记忆")
                .font(MistType.sectionTitle)
                .foregroundStyle(p.textPrimary)
            Spacer(minLength: 0)
            Button("＋ 添加") { showMemoryEditor = true }
                .font(MistType.compactControl.weight(.semibold))
                .foregroundStyle(p.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        if facts.isEmpty {
            Text("还没有记忆。直接说「记住我不吃辣」或点右上角添加。")
                .font(MistType.body)
                .foregroundStyle(p.textSecondary)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mistPanel(cornerRadius: MistMetric.cardRadius)
        } else {
            ForEach(groups, id: \.layer) { group in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: group.layer.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.accent)
                        Text(group.layer.title)
                            .font(MistType.cardTitleCompact)
                            .foregroundStyle(p.textPrimary)
                        Spacer(minLength: 0)
                        Text("\(group.items.count) 条" + (group.layer == .recentFocus ? " · 7 天淡出" : ""))
                            .font(MistType.meta)
                            .foregroundStyle(p.textSecondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(group.items.enumerated()), id: \.element.id) { index, fact in
                            memoryRow(fact, p)
                            if index < group.items.count - 1 {
                                Rectangle().fill(p.line).frame(height: 1).padding(.leading, 12)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .mistPanel(cornerRadius: 20)
                }
            }
            Button("清空全部记忆", role: .destructive) {
                confirmClear = true
            }
            .font(MistType.control)
            .foregroundStyle(p.up)
            .frame(minHeight: 44)
        }
    }

    private func memoryRow(_ fact: AssistantMemoryFact, _ p: MistPalette) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(fact.text)
                    .font(MistType.body)
                    .foregroundStyle(p.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(Format.relative(fact.lastTouched))
                        .font(MistType.meta)
                        .foregroundStyle(p.textSecondary)
                    if fact.pinned {
                        Text("置顶")
                            .font(MistType.sans(10, weight: .semibold, relativeTo: .caption2))
                            .foregroundStyle(p.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(p.accent.opacity(0.12)))
                    }
                }
            }
            Spacer(minLength: 0)
            Menu {
                Button {
                    MemoryHub.shared.setPinned(id: fact.id, pinned: !fact.pinned)
                    reload()
                } label: { Label(fact.pinned ? "取消置顶" : "置顶", systemImage: "pin") }
                if fact.layer == .recentFocus {
                    Button {
                        MemoryHub.shared.promoteToLongTerm(id: fact.id)
                        reload()
                    } label: { Label("升级为长期偏好", systemImage: "arrow.up.circle") }
                }
                Button(role: .destructive) {
                    MemoryHub.shared.forget(id: fact.id)
                    reload()
                } label: { Label("删除", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("记忆操作")
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func rulesSection(_ p: MistPalette) -> some View {
        HStack {
            Text("我的规则")
                .font(MistType.sectionTitle)
                .foregroundStyle(p.textPrimary)
            Spacer(minLength: 0)
            Text("启用 \(MemoryHub.shared.enabledRuleCount) / \(rules.count)")
                .font(MistType.meta)
                .foregroundStyle(p.textSecondary)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("例如：介绍开源项目先写能不能在 Windows 运行", text: $newRule, axis: .vertical)
                    .font(MistType.body)
                    .lineLimit(1...3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.input))
                Button("添加") {
                    let text = newRule.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    MemoryHub.shared.remember(text, layer: .rule, source: "manual")
                    newRule = ""
                    reload()
                }
                .font(MistType.compactControl.weight(.semibold))
                .foregroundStyle(newRule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? p.textSecondary : p.accent)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(newRule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("在对话里说「以后记住：…」也会用 save_user_rule 存到这里。规则只在启用时生效。")
                .font(MistType.meta)
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .mistPanel(cornerRadius: 20)

        if rules.isEmpty {
            Text("还没有规则。")
                .font(MistType.body)
                .foregroundStyle(p.textSecondary)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mistPanel(cornerRadius: MistMetric.cardRadius)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                    HStack(alignment: .top, spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { rule.enabled },
                            set: { MemoryHub.shared.setRuleEnabled($0, id: rule.id); reload() }
                        )) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rule.displayText)
                                    .font(MistType.body)
                                    .foregroundStyle(rule.enabled ? p.textPrimary : p.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(Format.zhDateTime(rule.createdAt) + " 立下")
                                    .font(MistType.meta)
                                    .foregroundStyle(p.textSecondary)
                            }
                        }
                        .toggleStyle(.switch)
                        Button {
                            pendingDeleteRule = rule
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(p.up)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除这条规则")
                    }
                    .padding(.vertical, 6)
                    if index < rules.count - 1 {
                        Rectangle().fill(p.line).frame(height: 1)
                    }
                }
            }
            .padding(.horizontal, 12)
            .mistPanel(cornerRadius: MistMetric.cardRadius)
        }
    }
}
