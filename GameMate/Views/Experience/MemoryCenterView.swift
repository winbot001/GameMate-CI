import SwiftUI

// MARK: - 鲸的记忆中心

/// 记忆中心的四个分区。目的地单独成枚举，导航可以单独测试。
enum MemoryCenterSection: String, CaseIterable, Identifiable, Hashable {
    case us
    case firsts
    case oddities
    case memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .us: return "我们"
        case .firsts: return "第一次收藏册"
        case .oddities: return "怪事册"
        case .memory: return "记忆"
        }
    }

    var icon: String {
        switch self {
        case .us: return "heart"
        case .firsts: return "sparkles"
        case .oddities: return "eye"
        case .memory: return "brain"
        }
    }

    var destination: MemoryCenterDestination {
        switch self {
        case .us: return .us
        case .firsts: return .firsts
        case .oddities: return .oddities
        case .memory: return .memory
        }
    }

    func subtitle(
        daysKnown: Int,
        firstCount: Int,
        oddityCount: Int,
        memoryCount: Int
    ) -> String {
        switch self {
        case .us:
            return "认识第 \(max(1, daysKnown)) 天"
        case .firsts:
            return "\(max(0, firstCount)) 条"
        case .oddities:
            return "\(max(0, oddityCount)) 条"
        case .memory:
            return "\(max(0, memoryCount)) 条"
        }
    }
}

enum MemoryCenterDestination: String, CaseIterable, Hashable {
    case us
    case firsts
    case oddities
    case memory
}

struct MemoryCenterSummary: Equatable {
    var daysKnown: Int
    var memoryCount: Int

    /// 顶部那一句关系摘要
    var line: String {
        "认识第 \(max(1, daysKnown)) 天 · 记住 \(max(0, memoryCount)) 条"
    }
}

enum MemoryCenterModel {
    static func summary(daysKnown: Int, memoryCount: Int) -> MemoryCenterSummary {
        MemoryCenterSummary(daysKnown: max(1, daysKnown), memoryCount: max(0, memoryCount))
    }
}

/// 鲸的记忆：顶部一句关系摘要，下面四个分区。
/// 分区用行入口打开原有页面，页面与数据都不搬动，只合并入口。
struct MemoryCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var experience = ExperienceStore.shared
    @State private var memoryCount = 0
    @State private var presented: MemoryCenterSection?

    private var summary: MemoryCenterSummary {
        MemoryCenterModel.summary(
            daysKnown: experience.daysKnown(),
            memoryCount: memoryCount
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    summaryCard
                    sectionsCard
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .padding(.bottom, Space.xxl)
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle("鲸的记忆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task { reload() }
            .sheet(item: $presented, onDismiss: { reload() }) { section in
                destination(for: section)
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(summary.line)
                .font(.gmPageTitle)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text("这些只在本机，没上传。")
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: GlassSoft.rLarge, padding: 0)
    }

    private var sectionsCard: some View {
        VStack(spacing: 0) {
            ForEach(MemoryCenterSection.allCases) { section in
                row(section)
                if section != MemoryCenterSection.allCases.last {
                    Divider()
                        .overlay(Theme.line)
                        .padding(.leading, 56)
                }
            }
        }
        .opaqueCard(corner: 20, padding: 0)
    }

    private func row(_ section: MemoryCenterSection) -> some View {
        Button {
            presented = section
        } label: {
            HStack(spacing: Space.m) {
                Image(systemName: section.icon)
                    .font(.gmIcon(14, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.accentSoft))

                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title)
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)

                    Text(section.subtitle(
                        daysKnown: summary.daysKnown,
                        firstCount: experience.firstUnlocks.count,
                        oddityCount: experience.oddities.count,
                        memoryCount: memoryCount
                    ))
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.gmIcon(12, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func destination(for section: MemoryCenterSection) -> some View {
        switch section.destination {
        case .us:
            UsSheet()
        case .firsts:
            FirstTimesSheet(firsts: experience.firstUnlocks)
                .onAppear { experience.markFirstsSeen() }
        case .oddities:
            OdditiesSheet(oddities: experience.oddities) { oddity in
                experience.deleteOddity(oddity)
                GMHaptic.soft()
                reload()
            }
        case .memory:
            MemoryView()
        }
    }

    private func reload() {
        memoryCount = MemoryHub.shared.memoryFacts().count
    }
}

/// 今天页 / 足迹页共用的一行入口：只留一个「鲸的记忆」。
/// `revision` 由宿主在记忆 sheet 关闭后递增，保证新增 / 删除 / 隐藏后条数立刻跟上。
struct MemoryCenterEntryRow: View {
    var revision: Int
    var footprintTint: Color?
    let onOpen: () -> Void

    @State private var daysKnown = 1
    @State private var memoryCount = 0

    init(
        revision: Int = 0,
        footprintTint: Color? = nil,
        onOpen: @escaping () -> Void
    ) {
        self.revision = revision
        self.footprintTint = footprintTint
        self.onOpen = onOpen
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: Space.m) {
                Image(systemName: "heart.text.square")
                    .font(.gmIcon(16, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.accentSoft))

                VStack(alignment: .leading, spacing: 2) {
                    Text("鲸的记忆")
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.textPrimary)

                    Text("认识第 \(daysKnown) 天 · 记住 \(memoryCount) 条")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.gmIcon(12, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opaqueCard(corner: 20, padding: 0, footprintTint: footprintTint)
        }
        .buttonStyle(PressableCardStyle())
        .onAppear { reload() }
        .onChange(of: revision) { _, _ in reload() }
    }

    private func reload() {
        daysKnown = ExperienceStore.shared.daysKnown()
        memoryCount = MemoryHub.shared.memoryFacts().count
    }
}