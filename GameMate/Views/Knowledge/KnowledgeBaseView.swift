import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// 资料库管理页：搜索、按来源筛选、导入本地文件、查看切片、单条删除。
///
/// 入口在「足迹 → 我们」和设置页，**不新增第四个底部 Tab**。
/// 全页只有「苔原绿 + 圆润卡片」一套视觉，所有可点元素热区 ≥ 44×44pt。
struct KnowledgeBaseView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var library = KnowledgeLibrary.shared
    @State private var query = ""
    @State private var filter: KnowledgeFilter = .all
    @State private var hits: [KnowledgeHit] = []
    @State private var searching = false
    @State private var showImporter = false
    @State private var importing = false
    @State private var note: String?
    @State private var pendingDelete: KnowledgeDocument?
    @State private var detailTarget: KnowledgeDocument?
    /// 深链带进来的文档 id：进来就自动打开它
    var initialDocumentID: String? = nil

    /// 来源筛选：全部 + 六种来源
    enum KnowledgeFilter: Hashable {
        case all
        case kind(KnowledgeSourceKind)

        var id: String {
            switch self {
            case .all: return "all"
            case .kind(let kind): return kind.rawValue
            }
        }

        var title: String {
            switch self {
            case .all: return "全部"
            case .kind(let kind): return kind.title
            }
        }

        var kinds: Set<KnowledgeSourceKind> {
            switch self {
            case .all: return []
            case .kind(let kind): return [kind]
            }
        }

        static var allCases: [KnowledgeFilter] {
            [KnowledgeFilter.all] + KnowledgeSourceKind.allCases.map { KnowledgeFilter.kind($0) }
        }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearchingMode: Bool { !trimmedQuery.isEmpty }

    private var visibleDocuments: [KnowledgeDocument] {
        let kinds = filter.kinds
        guard !kinds.isEmpty else { return library.documents }
        return library.documents.filter { kinds.contains($0.sourceKind) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    PageHeader(
                        title: "资料库",
                        subtitle: library.statistics.headline
                    ) {
                        Button {
                            showImporter = true
                        } label: {
                            Label(importing ? "导入中" : "导入", systemImage: "square.and.arrow.down")
                                .font(.gmCompactControl)
                                .foregroundStyle(Theme.accentText)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(importing)
                        .accessibilityLabel("导入本地 PDF 或文本文件")
                    }

                    searchField
                    filterBar

                    if let recoveryNotice = library.recoveryNotice {
                        recoveryCard(recoveryNotice)
                    }

                    if let note {
                        Text(note)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if isSearchingMode {
                        searchResultsSection
                    } else {
                        documentListSection
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.xs)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(AppBackground())
            .navigationTitle("资料库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .frame(minHeight: 44)
                }
            }
            .onAppear { openInitialDocumentIfNeeded() }
            .task(id: query + "|" + filter.id) { await runSearch() }
            .task { await library.reload() }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.pdf, .plainText, .text, UTType(importedAs: "net.daringfireball.markdown"), .json, .commaSeparatedText],
                allowsMultipleSelection: true
            ) { result in
                handleImport(result)
            }
            .confirmationDialog(
                "删掉《\(pendingDelete?.title ?? "")》？",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let target = pendingDelete {
                        Task { @MainActor in
                            let removed = await library.remove(documentID: target.id)
                            note = removed ? "已删除《\(target.title)》" : (library.lastError ?? "删除失败，稍后再试")
                        }
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("切片和检索索引会一起清掉，删掉之后搜不到了。")
            }
            .navigationDestination(item: $detailTarget) { document in
                KnowledgeDocumentDetailView(documentID: document.id, fallback: document)
            }
        }
    }

    // MARK: - 搜索框

    private var searchField: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass")
                .font(.gmIcon(14, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)

            TextField("搜资料里的词，中文短词也行", text: $query)
                .font(.gmBody)
                .foregroundStyle(Theme.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.gmIcon(15))
                        .foregroundStyle(Theme.tertiaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.leading, Space.m)
        .frame(minHeight: 48)
        .opaqueCard(corner: 18, padding: 0)
    }

    // MARK: - 来源筛选

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(KnowledgeFilter.allCases, id: \.self) { item in
                    let selected = filter == item
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { filter = item }
                    } label: {
                        Text(item.title)
                            .font(.gmCompactControl.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Theme.onAccent : Theme.secondaryText)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background {
                                Capsule(style: .continuous)
                                    .fill(selected ? Theme.accent : Theme.surface2)
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(Theme.line, lineWidth: 0.5)
                                    }
                            }
                            .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - 检索结果

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("检索结果")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                if searching {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Theme.accent)
                } else {
                    Text("\(hits.count) 条")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }

            if !searching, hits.isEmpty {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: "没搜到相关片段",
                    message: library.isEmpty
                        ? "资料库还是空的。可以先把一份 PDF、一条回答或一张简报收进来。"
                        : "换个词试试：中文短词（着色器 / 早睡 / 史低）和英文仓库名都能搜。"
                )
            }

            ForEach(hits) { hit in
                Button {
                    open(hit: hit)
                } label: {
                    hitRow(hit)
                }
                .buttonStyle(PressableCardStyle())
            }
        }
    }

    private func hitRow(_ hit: KnowledgeHit) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Space.s) {
                Image(systemName: hit.sourceKind.symbol)
                    .font(.gmIcon(12, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text(hit.docTitle)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let page = hit.pageNumber {
                    Text("第 \(page) 页")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.accentText)
                }
            }

            Text(hit.snippet)
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Text(hit.sourceKind.title + " · " + Format.zhDay(hit.createdAt))
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
    }

    // MARK: - 文档列表

    private var documentListSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("收进来的资料")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("\(visibleDocuments.count) 份")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            if visibleDocuments.isEmpty {
                EmptyStateView(
                    icon: "books.vertical",
                    title: "还没有资料",
                    message: "在对话里点「收进资料库」、在附件预览里收一份 PDF，或者点右上角导入本地文件。"
                )
            }

            ForEach(visibleDocuments) { document in
                documentRow(document)
            }
        }
    }

    private func documentRow(_ document: KnowledgeDocument) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            Button {
                detailTarget = document
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: Space.s) {
                        Image(systemName: document.sourceKind.symbol)
                            .font(.gmIcon(12, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                        Text(document.title)
                            .font(.gmCardTitle)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    if !document.summary.isEmpty {
                        Text(document.summary)
                            .font(.gmBody)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text(document.metaLine + " · " + document.dateText)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableCardStyle())

            // 删除是独立按钮（不嵌在行的点击区域里），热区 44×44
            Button {
                pendingDelete = document
            } label: {
                Image(systemName: "trash")
                    .font(.gmIcon(14, weight: .semibold))
                    .foregroundStyle(Theme.destructiveText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除《\(document.title)》")
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
    }

    // MARK: - 坏库恢复

    /// 坏库不再永久锁死：即使打不开，也能从这里清空并重建。
    private func recoveryCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Label("资料库需要处理", systemImage: "exclamationmark.triangle.fill")
                .font(.gmCardTitle)
                .foregroundStyle(Theme.destructiveText)
            Text(message)
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { @MainActor in
                    let rebuilt = await library.rebuild()
                    note = rebuilt ? "资料库已重建，现在可以重新导入资料了" : (library.lastError ?? "重建失败，稍后再试")
                }
            } label: {
                Label("重建资料库", systemImage: "arrow.clockwise")
                    .font(.gmControl)
                    .foregroundStyle(Theme.destructiveText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除全部资料并重建资料库")
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
    }

    // MARK: - 动作

    private func open(hit: KnowledgeHit) {
        Task { @MainActor in
            guard let document = await library.document(id: hit.docID) else {
                note = "这份资料已经被删掉了"
                return
            }
            detailTarget = document
        }
    }

    private func openInitialDocumentIfNeeded() {
        guard let initialDocumentID else { return }
        // 深链只消费一次：清掉待打开标记，不然下次从设置进还会跳到同一份文档
        AppRouter.shared.pendingKnowledgeDocumentID = nil
        guard detailTarget == nil else { return }
        Task { @MainActor in
            guard let document = await library.document(id: initialDocumentID) else {
                note = "这份资料已移除，可以搜索其他资料。"
                return
            }
            detailTarget = document
        }
    }

    /// 搜索：250ms 防抖 + 任务取消，输入过程中不会一字符一次查库
    private func runSearch() async {
        guard !trimmedQuery.isEmpty else {
            hits = []
            searching = false
            return
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }
        searching = true
        let result = await MemoryHub.shared.searchKnowledge(
            query: trimmedQuery,
            limit: 30,
            kinds: filter.kinds
        )
        guard !Task.isCancelled else { return }
        hits = result
        searching = false
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure:
            note = "选择文件失败，再试一次"
        case .success(let urls):
            guard !urls.isEmpty else { return }
            Task { @MainActor in
                importing = true
                defer { importing = false }
                var added = 0
                var duplicated = 0
                var failed = 0
                for url in urls {
                    if let outcome = await library.importFile(at: url) {
                        if outcome.isNew { added += 1 } else { duplicated += 1 }
                    } else {
                        failed += 1
                    }
                }
                var pieces: [String] = []
                if added > 0 { pieces.append("收进 \(added) 份") }
                if duplicated > 0 { pieces.append("\(duplicated) 份本来就有") }
                if failed > 0 { pieces.append("\(failed) 份没读到文字") }
                note = pieces.isEmpty ? "没有可导入的内容" : pieces.joined(separator: " · ")
                await library.reload()
            }
        }
    }
}

/// 文档详情：标题、来源、统计，以及全部切片预览（带页码）。
struct KnowledgeDocumentDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let documentID: String
    var fallback: KnowledgeDocument?

    @State private var library = KnowledgeLibrary.shared
    @State private var chunks: [KnowledgeChunkRecord] = []
    @State private var pendingDelete = false
    @State private var workDraft: WorkDraft?
    @State private var note: String?

    private var document: KnowledgeDocument? {
        library.cachedDocument(id: documentID) ?? fallback
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let document {
                    headerSection(document)
                    Button("围绕这份资料安排下一步", systemImage: "checklist") {
                        let source = WorkSource(title: document.title, url: document.sourceURL.flatMap { URL(string: $0) },
                                                documentID: document.id)
                        workDraft = WorkDraft(source: source, tasks: ["阅读" + document.title])
                    }
                    chunkSection
                    deleteSection(document)
                } else {
                    EmptyStateView(
                        icon: "questionmark.folder",
                        title: "这份资料已经不在库里",
                        message: "可能刚才被删掉了。"
                    )
                }

                if let note {
                    Text(note)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.s)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .sheet(item: $workDraft) { WorkComposer($0) }
        .navigationTitle(document?.title ?? "资料详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await library.reload()
            chunks = await library.chunks(of: documentID)
        }
        .confirmationDialog("删掉这份资料？", isPresented: $pendingDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                Task { @MainActor in
                    if await library.remove(documentID: documentID) {
                        chunks = []
                        dismiss()
                    } else {
                        note = library.lastError ?? "删除失败，稍后再试"
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("切片和检索索引会一起清掉。")
        }
    }

    private func headerSection(_ document: KnowledgeDocument) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(document.title)
                .font(.gmSection)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(document.metaLine + " · " + document.dateText)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)

            if !document.summary.isEmpty {
                Text(document.summary)
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let url = document.sourceURL, let link = URL(string: url), link.scheme?.hasPrefix("http") == true {
                Link(destination: link) {
                    Label("打开原始链接", systemImage: "arrow.up.right.square")
                        .font(.gmControl)
                        .foregroundStyle(Theme.accentText)
                        .frame(minHeight: 44)
                }
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
    }

    private var chunkSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("切片预览")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("\(chunks.count) 个")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            if chunks.isEmpty {
                Text("这份资料还没切出片段。")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            ForEach(chunks) { chunk in
                VStack(alignment: .leading, spacing: 6) {
                    Text(chunk.positionText)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.accentText)
                    Text(chunk.content)
                        .font(.gmBody)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opaqueCard(corner: 18, padding: 0)
            }
        }
    }

    private func deleteSection(_ document: KnowledgeDocument) -> some View {
        Button {
            pendingDelete = true
        } label: {
            Label("从资料库删除", systemImage: "trash")
                .font(.gmControl)
                .foregroundStyle(Theme.destructiveText)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opaqueCard(corner: 18, padding: 0)
        .accessibilityLabel("从资料库删除《\(document.title)》")
    }
}
