import Foundation

/// 聊天气泡的呈现口径：**一条回复 = 一个气泡**，整段交给 Markdown 渲染。
///
/// 历史教训：以前按句拆成 1–4 个气泡逐条弹出（`MessageSplitter.split` + 人工停顿），
/// 真机上出现「榜上看到的是『awesome-gamedev-agent-skills』，」这种逗号结尾的碎气泡，
/// 用户拿到的是支离破碎的信息。这里把「不拆碎、不截断」固化成可单测的纯函数。
enum ChatBubblePresentation {
    /// 一个气泡装下整条回复：不按句、不按段、不按长度切分。
    static func segments(for text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? [] : [trimmed]
    }

    /// 真正落到气泡里的正文：原样保留（多段、列表、代码块、引用、链接都在）。
    /// 只有语音播报才把换行压成空格——TTS 不认 Markdown，但文字界面必须保留结构。
    static func finalizedAnswer(_ text: String, voiceCall: Bool) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        return voiceCall ? trimmed.replacingOccurrences(of: "\n", with: " ") : trimmed
    }
}