import Foundation
import Observation

@MainActor
@Observable
final class ChatDraft {
    var text = ""
    var quote: String?
    let attachments = AttachmentComposer()

    var preview: String? {
        if !text.isEmpty { return "草稿 · \(text.prefix(40))" }
        if !attachments.isEmpty { return "草稿 · \(attachments.items.count) 个附件" }
        return nil
    }

    func append(_ prompt: String) {
        guard !prompt.isEmpty, text != prompt else { return }
        text = text.isEmpty ? prompt : text + "\n" + prompt
    }
}
