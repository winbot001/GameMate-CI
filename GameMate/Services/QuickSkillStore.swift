import Foundation
import Observation

/// 一条快捷技能：点一下就把「任务模板」交出去，或者在输入框里补一个对象再发。
///
/// 全部是任务指令与工具引导，不写人设、不写语气——怎么答由模型自己决定。
struct QuickSkill: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    var summary: String
    /// 发给模型的任务模板；`needsSubject` 为真时结尾留一个待补充对象的位置
    var template: String
    /// 需不需要用户先补一个对象（仓库名 / 游戏名 / 标的）
    var needsSubject: Bool
    /// 补对象时输入框里的提示
    var placeholder: String
    /// 内置技能（可编辑、可隐藏，也可一键恢复默认）
    var isBuiltin: Bool
    /// 面板上的 SF Symbol
    var symbol: String

    init(
        id: String,
        name: String,
        summary: String,
        template: String,
        needsSubject: Bool = false,
        placeholder: String = "",
        isBuiltin: Bool = false,
        symbol: String = "bolt.fill"
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.template = template
        self.needsSubject = needsSubject
        self.placeholder = placeholder
        self.isBuiltin = isBuiltin
        self.symbol = symbol
    }

    /// 点了「需要补对象」的技能后填进输入框的文字
    var seedText: String {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.hasSuffix("\n") ? trimmed : trimmed + "\n"
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, summary, template, needsSubject, placeholder, isBuiltin, symbol
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try? container.decode(String.self, forKey: .name)) ?? ""
        summary = (try? container.decode(String.self, forKey: .summary)) ?? ""
        template = (try? container.decode(String.self, forKey: .template)) ?? ""
        needsSubject = (try? container.decode(Bool.self, forKey: .needsSubject)) ?? false
        placeholder = (try? container.decode(String.self, forKey: .placeholder)) ?? ""
        isBuiltin = (try? container.decode(Bool.self, forKey: .isBuiltin)) ?? false
        symbol = (try? container.decode(String.self, forKey: .symbol)) ?? "bolt.fill"
    }
}

/// 快捷技能的本地存储：内置 6 条 + 用户自定义。
/// 落盘 `Application Support/quick_skills.json`，旧版本/缺字段的文件按默认值补齐。
@MainActor
@Observable
final class QuickSkillStore {
    static let shared = QuickSkillStore()

    /// 落盘结构：升级时新增字段全部 decodeIfPresent
    struct Snapshot: Codable {
        var version: Int = 1
        var customs: [QuickSkill] = []
        var overrides: [QuickSkill] = []
        var deletedBuiltinIDs: [String] = []

        init(
            version: Int = 1,
            customs: [QuickSkill] = [],
            overrides: [QuickSkill] = [],
            deletedBuiltinIDs: [String] = []
        ) {
            self.version = version
            self.customs = customs
            self.overrides = overrides
            self.deletedBuiltinIDs = deletedBuiltinIDs
        }

        private enum CodingKeys: String, CodingKey {
            case version, customs, overrides, deletedBuiltinIDs
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = (try? container.decode(Int.self, forKey: .version)) ?? 1
            customs = (try? container.decode([QuickSkill].self, forKey: .customs)) ?? []
            overrides = (try? container.decode([QuickSkill].self, forKey: .overrides)) ?? []
            deletedBuiltinIDs = (try? container.decode([String].self, forKey: .deletedBuiltinIDs)) ?? []
        }
    }

    /// 六个旧内置快捷技能已按雾光简化方案下线；旧文件里的 overrides/deletedBuiltinIDs 仍能无损解码。
    static let builtins: [QuickSkill] = []

    private(set) var customs: [QuickSkill] = []
    private(set) var overrides: [QuickSkill] = []
    private(set) var deletedBuiltinIDs: Set<String> = []

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? base.appendingPathComponent("quick_skills.json")
        load()
    }

    /// 面板上真正显示的顺序：内置（含编辑覆盖）在前，自定义在后
    var all: [QuickSkill] {
        var result: [QuickSkill] = []
        for builtin in Self.builtins where !deletedBuiltinIDs.contains(builtin.id) {
            if let edited = overrides.first(where: { $0.id == builtin.id }) {
                result.append(edited)
            } else {
                result.append(builtin)
            }
        }
        result.append(contentsOf: customs)
        return result
    }

    /// 是否有被隐藏/改过的内置技能可以恢复
    var canRestoreBuiltins: Bool {
        !deletedBuiltinIDs.isEmpty || !overrides.isEmpty
    }

    func skill(id: String) -> QuickSkill? {
        all.first { $0.id == id }
    }

    /// 新建一条自定义技能；名称或模板为空时不建
    @discardableResult
    func add(
        name: String,
        summary: String,
        template: String,
        needsSubject: Bool = true,
        placeholder: String = "",
        symbol: String = "bolt.fill"
    ) -> QuickSkill? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedTemplate.isEmpty else { return nil }

        let skill = QuickSkill(
            id: "custom." + UUID().uuidString,
            name: trimmedName,
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
            template: trimmedTemplate,
            needsSubject: needsSubject,
            placeholder: placeholder.trimmingCharacters(in: .whitespacesAndNewlines),
            isBuiltin: false,
            symbol: symbol
        )
        customs.append(skill)
        save()
        return skill
    }

    /// 改一条技能：内置的改动存进 overrides，自定义的直接替换
    func update(_ skill: QuickSkill) {
        let trimmedName = skill.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTemplate = skill.template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedTemplate.isEmpty else { return }

        var next = skill
        next.name = trimmedName
        next.template = trimmedTemplate
        next.summary = skill.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        next.placeholder = skill.placeholder.trimmingCharacters(in: .whitespacesAndNewlines)

        if let index = customs.firstIndex(where: { $0.id == skill.id }) {
            customs[index] = next
        } else if Self.builtins.contains(where: { $0.id == skill.id }) {
            next.isBuiltin = true
            if let index = overrides.firstIndex(where: { $0.id == skill.id }) {
                overrides[index] = next
            } else {
                overrides.append(next)
            }
        } else {
            next.isBuiltin = false
            customs.append(next)
        }
        save()
    }

    /// 删除：自定义的直接删，内置的记成「已隐藏」，可一键恢复
    func remove(id: String) {
        if let index = customs.firstIndex(where: { $0.id == id }) {
            customs.remove(at: index)
        } else if Self.builtins.contains(where: { $0.id == id }) {
            deletedBuiltinIDs.insert(id)
            overrides.removeAll { $0.id == id }
        }
        save()
    }

    /// 恢复单条内置技能的默认内容
    func restoreBuiltin(id: String) {
        deletedBuiltinIDs.remove(id)
        overrides.removeAll { $0.id == id }
        save()
    }

    /// 恢复全部内置技能（删掉的与改过的都还原），自定义技能保留
    func restoreAllBuiltins() {
        deletedBuiltinIDs.removeAll()
        overrides.removeAll()
        save()
    }

    func clearCustoms() {
        customs.removeAll()
        save()
    }

    // MARK: - 落盘

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode(Snapshot.self, from: data) {
            customs = decoded.customs
            overrides = decoded.overrides
            deletedBuiltinIDs = Set(decoded.deletedBuiltinIDs)
        } else {
            AppLog.error("快捷技能读取失败，已忽略旧文件")
        }
    }

    private func save() {
        let snapshot = Snapshot(
            customs: customs,
            overrides: overrides,
            deletedBuiltinIDs: Array(deletedBuiltinIDs).sorted()
        )
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("快捷技能保存失败：\(error.localizedDescription)")
        }
    }
}