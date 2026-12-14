import Foundation
import Observation

/// 用户自己立下的一条长期规矩。
///
/// 和「记忆」不同：记忆是被记下来的事实，规则是用户明确要求「以后都这样输出」的偏好。
/// 只有**已启用**的规则才会进 systemPrompt；一条都没有时，提示词里不会多出任何格式限制。
struct UserRule: Identifiable, Hashable, Codable {
    let id: UUID
    var content: String
    var createdAt: Date
    var enabled: Bool

    init(id: UUID = UUID(), content: String, createdAt: Date = Date(), enabled: Bool = true) {
        self.id = id
        self.content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        self.createdAt = createdAt
        self.enabled = enabled
    }

    /// 去掉首尾空白的正文；空字符串表示这条没有意义
    var displayText: String {
        content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case id, content, createdAt, enabled
    }

    /// 逐字段 decodeIfPresent：旧文件缺字段也能读出来
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        content = (try? container.decode(String.self, forKey: .content)) ?? ""
        createdAt = (try? container.decode(Date.self, forKey: .createdAt)) ?? Date()
        enabled = (try? container.decode(Bool.self, forKey: .enabled)) ?? true
    }
}

/// 用户规则的本地存储：落盘 `Application Support/user_rules.json`。
@MainActor
@Observable
final class UserRuleStore {
    static let shared = UserRuleStore()

    /// 注入 systemPrompt 时的区块标题。只有存在启用规则才会出现
    static let promptHeader = "以下是用户自己设定的偏好，请遵守："

    /// 最多存多少条，防止长期使用后提示词被撑爆
    static let maxRules = 40

    private(set) var rules: [UserRule] = []

    private let fileURL: URL

    /// 测试可以注入临时文件，不碰真实数据
    init(fileURL: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? base.appendingPathComponent("user_rules.json")
        load()
    }

    /// 已启用、且正文非空的规则，按创建时间先后
    var enabledRules: [UserRule] {
        rules
            .filter { $0.enabled && !$0.displayText.isEmpty }
            .sorted { $0.createdAt < $1.createdAt }
    }

    var enabledCount: Int { enabledRules.count }

    /// 追加到 systemPrompt 的极简区块；没有启用规则时返回空串（调用方据此完全不加内容）
    var promptFragment: String {
        let items = enabledRules
        guard !items.isEmpty else { return "" }

        let lines = items.map { "- " + $0.displayText }.joined(separator: "\n")
        return Self.promptHeader + "\n" + lines
    }

    /// 保存一条新规则。内容为空、或与已有规则重复时返回 nil
    @discardableResult
    func add(_ content: String, now: Date = Date()) -> UserRule? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !rules.contains(where: { $0.displayText == trimmed }) else { return nil }
        guard rules.count < Self.maxRules else { return nil }

        let rule = UserRule(content: trimmed, createdAt: now)
        rules.append(rule)
        save()
        return rule
    }

    /// 改正文；空内容不改
    func update(id: UUID, content: String) {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[index].content = trimmed
        save()
    }

    /// 启用 / 停用：停用后不再注入提示词，但条目仍留在「我的规则」里
    func setEnabled(_ enabled: Bool, id: UUID) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[index].enabled = enabled
        save()
    }

    func toggle(id: UUID) {
        guard let rule = rules.first(where: { $0.id == id }) else { return }
        setEnabled(!rule.enabled, id: id)
    }

    func remove(id: UUID) {
        rules.removeAll { $0.id == id }
        save()
    }

    func remove(atOffsets offsets: IndexSet) {
        let targets = offsets.map { rules[$0].id }
        rules.removeAll { targets.contains($0.id) }
        save()
    }

    func clear() {
        rules = []
        save()
    }

    // MARK: - 落盘

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([UserRule].self, from: data) {
            rules = decoded
        } else {
            AppLog.error("用户规则读取失败，已忽略旧文件")
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(rules)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("用户规则保存失败：\(error.localizedDescription)")
        }
    }
}