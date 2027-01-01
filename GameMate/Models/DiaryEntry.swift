import Foundation

struct DiaryEntry: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var text: String = ""
    var date: Date = Date()
    /// 图片文件名，实际文件在 DiaryImageStore 的目录里
    var images: [String] = []
    var workLink: WorkLink? = nil

    /// 第一行当标题，和备忘录一样
    var title: String {
        text
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// 标题之后的正文，列表里做摘要用
    var bodyPreview: String {
        let lines = text.components(separatedBy: .newlines)
        guard let titleIndex = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return ""
        }
        return lines
            .dropFirst(titleIndex + 1)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
