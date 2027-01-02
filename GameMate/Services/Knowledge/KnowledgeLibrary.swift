import Foundation
import Observation
import UIKit

/// 资料库的界面层门面：把「从哪儿收进来的」翻译成「存什么、标题叫什么、回什么话」。
///
/// 这一层只做**整理与收据**，真正的建表、检索、去重全在 `KnowledgeBaseStore`。
/// 所有入口（对话回答、附件、分享扩展、简报、手动导入）最后都汇到 `insert` 一条路，
/// 保证「同一份资料只存一份」这条约定只有一处实现。
@MainActor
@Observable
final class KnowledgeLibrary {
    static let shared = KnowledgeLibrary()

    private let store: KnowledgeBaseStore

    /// 资料库列表（新的在前）
    private(set) var documents: [KnowledgeDocument] = []
    private(set) var statistics = KnowledgeStatistics()
    /// 最近一次失败的一句人话；成功后自动清空
    private(set) var lastError: String?
    /// 每成功写一次就 +1：视图据此刷新详情、统计
    private(set) var revision = 0

    /// 单测可以注入 `:memory:` 库，绝不碰到真实资料库
    init(store: KnowledgeBaseStore = .shared) {
        self.store = store
        // 初始化不能 await：先把首屏交给空的 observable 状态，
        // 读盘在后台完成后再刷新，界面自然显示加载态。
        Task { [weak self] in
            await self?.reload()
        }
    }

    var isEmpty: Bool { documents.isEmpty }

    /// 底层库的健康状态（资料库页据此展示「已恢复 / 打不开」提示）。
    var recoveryState: KnowledgeBaseStore.RecoveryState { store.recoveryState }

    /// 给界面直接展示的一句人话；正常时为 nil。
    var recoveryNotice: String? {
        switch store.recoveryState {
        case .normal:
            return nil
        case .recovered(let backupURL):
            return "检测到资料库文件损坏，已把现场备份到 \(backupURL.lastPathComponent)，并重建了一份空库。"
        case .failed(let reason):
            return "资料库暂时打不开：\(reason)。可以点「重建资料库」清空后重新开始。"
        }
    }

    // MARK: - 读

    func reload() async {
        do {
            let loadedDocuments = try await store.documents()
            let loadedStatistics = try await store.statistics()
            documents = loadedDocuments
            statistics = loadedStatistics
            lastError = nil
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? FriendlyError.text(error)
        }
    }

    /// 实时全文检索走 `MemoryHub.searchKnowledge(query:limit:kinds:)`，
    /// 资料库不再单独暴露第二个检索门面。
    func chunks(of documentID: String) async -> [KnowledgeChunkRecord] {
        (try? await store.chunks(documentID: documentID)) ?? []
    }

    /// 只在已加载的列表里找（详情页的同步兜底）。
    func cachedDocument(id: String) -> KnowledgeDocument? {
        documents.first { $0.id == id }
    }

    func document(id: String) async -> KnowledgeDocument? {
        if let cached = documents.first(where: { $0.id == id }) { return cached }
        return try? await store.document(id: id)
    }

    // MARK: - 写入

    /// 统一的入库入口：纯文本
    @discardableResult
    func insert(
        text: String,
        title: String,
        kind: KnowledgeSourceKind,
        sourceURL: String? = nil,
        tags: [String] = [],
        createdAt: Date = Date(),
        recordReceipt: Bool = true
    ) async -> KnowledgeInsertOutcome? {
        do {
            let outcome = try await store.insertText(
                text,
                title: title,
                kind: kind,
                sourceURL: sourceURL,
                tags: tags,
                createdAt: createdAt
            )
            lastError = nil
            revision += 1
            await reload()
            if recordReceipt, outcome.isNew {
                ActionReceiptStore.shared.record(
                    action: "knowledge.add",
                    target: outcome.document.title,
                    summary: outcome.receiptSummary,
                    after: outcome.document.metaLine,
                    payload: .removeKnowledgeDocument(outcome.document.id)
                )
            }
            return outcome
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? FriendlyError.text(error)
            AppLog.error("资料库入库失败：\(lastError ?? "")")
            return nil
        }
    }

    /// 一条 AI 回答 → 资料库文档。标题取提问的第一句，正文一字不删，来源随文档一起留档。
    @discardableResult
    func importChatAnswer(answer: String, question: String, sources: [ChatSourceLink] = []) async -> KnowledgeInsertOutcome? {
        let body = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            lastError = "这条回答是空的，没什么可收的"
            return nil
        }
        let title = Self.answerTitle(question: question, date: Date())
        var text = body
        let lines = AnswerExporter.sourceList(sources)
        if !lines.isEmpty {
            text += "\n\n来源\n" + lines.joined(separator: "\n")
        }
        return await insert(
            text: text,
            title: title,
            kind: .chatAnswer,
            sourceURL: sources.compactMap(\.link).first?.absoluteString
        )
    }

    /// 附件（PDF / 文本）→ 资料库。
    /// PDF 走 `AttachmentProcessor` 的 `PDFKit` 逐页取字，扫描件复用 Vision OCR；
    /// 文本走同一套 UTF-8 / UTF-16 容错读取。**不做 12000 字截断**，整份进库。
    @discardableResult
    func importAttachment(_ attachment: ChatAttachment) async -> KnowledgeInsertOutcome? {
        let name = attachment.displayName
        guard let data = ChatAttachmentStore.shared.data(for: attachment.relativePath) else {
            lastError = "读不到《\(name)》的原件，可能已经被清理了"
            return nil
        }

        let text: String
        switch attachment.kind {
        case .pdf:
            text = await Self.pdfText(from: data)
        case .text, .file:
            text = AttachmentProcessor.plainText(from: data) ?? ""
        case .image:
            // 图片只有在「本来就是 OCR 文本」时才有入库价值；纯图不硬塞
            if attachment.ocrUsed, let cached = AttachmentProcessor.plainText(from: data) {
                text = cached
            } else {
                text = await AttachmentProcessor.ocrText(fromImageData: data)
            }
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "《\(name)》里没读到文字，暂时收不进资料库"
            return nil
        }

        let kind: KnowledgeSourceKind = attachment.kind == .pdf ? .pdf : .file
        return await insert(text: trimmed, title: name, kind: kind)
    }

    /// 分享扩展送来的内容 → 资料库（网页链接只存链接与正文，不联网抓取）
    @discardableResult
    func importSharePayload(_ payload: SharePayload) async -> KnowledgeInsertOutcome? {
        var pieces: [String] = []
        if let text = payload.text, !text.isEmpty {
            pieces.append(text)
        }
        if let url = payload.url, !url.isEmpty {
            pieces.append("链接：" + url)
        }
        let body = pieces.joined(separator: "\n\n")
        guard !body.isEmpty else {
            lastError = "这条分享里没有可入库的文字"
            return nil
        }
        let title = Self.shareTitle(payload)
        return await insert(
            text: body,
            title: title,
            kind: payload.url == nil ? .note : .web,
            sourceURL: payload.url
        )
    }

    /// 简报 → 资料库（带日期与来源，之后能在对话里被检索引用）
    @discardableResult
    func importBriefing(_ item: BriefingItem) async -> KnowledgeInsertOutcome? {
        let body = item.cleanedMarkdownBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            lastError = "这份简报是空的，没什么可收的"
            return nil
        }
        var text = body
        let lines = AnswerExporter.sourceList(item.sources)
        if !lines.isEmpty {
            text += "\n\n来源\n" + lines.joined(separator: "\n")
        }
        return await insert(
            text: text,
            title: item.knowledgeTitle,
            kind: .briefing,
            sourceURL: item.sources.compactMap(\.link).first?.absoluteString,
            createdAt: item.generatedAt
        )
    }

    /// 从本地文件（`.fileImporter` 选中的 PDF / TXT / MD）入资料库
    @discardableResult
    func importFile(at url: URL) async -> KnowledgeInsertOutcome? {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart { url.stopAccessingSecurityScopedResource() }
        }
        let loaded = await Task.detached(priority: .userInitiated) { () -> Data? in
            try? Data(contentsOf: url)
        }.value
        guard let data = loaded else {
            lastError = "读不到《\(url.lastPathComponent)》"
            return nil
        }

        let name = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = name.isEmpty ? "导入的资料" : name
        let kind = AttachmentFileTypes.kind(for: url)
        let text: String
        switch kind {
        case .pdf:
            text = await Self.pdfText(from: data)
        case .text, .file:
            text = AttachmentProcessor.plainText(from: data) ?? ""
        case .image:
            text = await AttachmentProcessor.ocrText(fromImageData: data)
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "《\(displayName)》里没读到文字"
            return nil
        }
        return await insert(
            text: trimmed,
            title: displayName,
            kind: kind == .pdf ? .pdf : KnowledgeSourceKind.fromFileExtension(url.pathExtension)
        )
    }

    /// 删一份资料（收据撤销 / 管理页单条删除都走它）
    @discardableResult
    func remove(documentID: String, recordReceipt: Bool = false) async -> Bool {
        do {
            // 注意：不能在 `??` 的右侧 autoclosure 里 await，先显式取值。
            let title: String
            if let cached = cachedDocument(id: documentID)?.title {
                title = cached
            } else if let stored = try? await store.document(id: documentID) {
                title = stored.title
            } else {
                title = "这份资料"
            }
            try await store.delete(documentID: documentID)
            revision += 1
            await reload()
            lastError = nil
            if recordReceipt {
                ActionReceiptStore.shared.record(
                    action: "knowledge.delete",
                    target: title,
                    summary: "已从资料库删除：\(title)",
                    undoable: false
                )
            }
            return true
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? FriendlyError.text(error)
            return false
        }
    }

    /// 坏库兜底入口：删除全部资料并重建一份空库。
    /// 即使当前 `openFailure`（资料库页的「重建资料库」按钮）也能执行。
    @discardableResult
    func rebuild() async -> Bool {
        do {
            try await store.rebuild()
            revision += 1
            await reload()
            lastError = nil
            return true
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? FriendlyError.text(error)
            return false
        }
    }

    // MARK: - 静态文案

    /// 回答收进资料库时的标题：「提问第一句」，没有提问就用日期兜底
    static func answerTitle(question: String, date: Date) -> String {
        let firstLine = question
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !firstLine.isEmpty else {
            return "鲸的回答 · " + Format.zhDateTime(date)
        }
        let clipped = firstLine.count > 32 ? String(firstLine.prefix(32)) + "…" : firstLine
        return clipped
    }

    /// 分享内容 → 标题：链接取站点名，纯文本取开头一句
    static func shareTitle(_ payload: SharePayload) -> String {
        if let url = payload.url, !url.isEmpty {
            let host = SharePayloadLink.parsedHost(url)
            if !host.isEmpty { return host }
            return url
        }
        if let text = payload.text, !text.isEmpty {
            return SharePayload.preview(text, limit: 32)
        }
        return "分享的资料"
    }

    /// 分享扩展上的「存资料库」入口文案
    static let shareActionTitle = "存进资料库"

    // MARK: - PDF 提字（复用 AttachmentProcessor 的 PDFKit + Vision OCR）

    /// 逐页取字；扫描件对前几页做 Vision OCR，和 Batch B 附件链路是同一套实现
    private static func pdfText(from data: Data) async -> String {
        let extracted = await Task.detached(priority: .userInitiated) { () -> (pages: [String], pageCount: Int, needsOCR: Bool) in
            AttachmentProcessor.extractPDF(data: data)
        }.value
        guard extracted.pageCount > 0 else { return "" }

        var pages = extracted.pages
        if extracted.needsOCR {
            let limit = AttachmentProcessor.scannedPDFPageLimit
            let images = await Task.detached(priority: .userInitiated) { () -> [Data] in
                AttachmentProcessor.rasterizePages(from: data, limit: limit)
            }.value
            var recognized: [String] = []
            for jpeg in images {
                recognized.append(await AttachmentProcessor.ocrText(fromImageData: jpeg))
            }
            pages = recognized
        }

        var transcript = AttachmentProcessor.pdfTranscript(pages: pages)
        if extracted.needsOCR, extracted.pageCount > pages.count {
            transcript += "\n\n（这是一份扫描件，只识别了前 \(pages.count) 页。）"
        }
        return transcript
    }
}