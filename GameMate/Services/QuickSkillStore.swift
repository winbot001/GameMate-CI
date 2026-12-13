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

    /// 默认技能的固定 id：恢复默认、判断「内置」都靠它
    enum BuiltinID {
        static let githubDeepRead = "builtin.github-deep-read"
        static let footprintReview = "builtin.footprint-review"
        static let marketBrief = "builtin.market-brief"
        static let textToTodos = "builtin.text-to-todos"
        static let gameReview = "builtin.game-review"
        static let techCompare = "builtin.tech-compare"
    }

    /// 6 个内置技能：纯任务指令与工具引导，零腔调包装
    static let builtins: [QuickSkill] = [
        QuickSkill(
            id: BuiltinID.githubDeepRead,
            name: "深读 GitHub 仓库",
            summary: "查仓库信息与 README，给出用途、核心架构、安装运行步骤",
            template: """
            深读这个 GitHub 仓库，用 github_repo_brief 拿到仓库信息与 README 后再回答：
            1. 它到底是做什么的、解决什么问题
            2. 核心架构与关键模块
            3. 在 Windows / macOS 上的安装与运行步骤（可直接复制的命令）
            4. 适用场景与不适合的场景
            仓库名或链接：
            """,
            needsSubject: true,
            placeholder: "owner/repo 或 GitHub 链接",
            isBuiltin: true,
            symbol: "shippingbox.fill"
        ),
        QuickSkill(
            id: BuiltinID.footprintReview,
            name: "今日足迹复盘",
            summary: "调本地今日步数、待办与微日记，整理真实复盘与明日优先级",
            template: """
            帮我做今天的足迹复盘：先用 get_footprint_summary 拿到今天真实的步数、运动时长、放下手机时长和近 7 天的记录，再结合待办与最近的微日记，说清三件事：
            1. 今天实际做成了什么
            2. 卡在哪、有哪些没闭环
            3. 明天最重要的三件事
            只讲查得到的真实数据，没有的部分直接说没记录。
            """,
            needsSubject: false,
            placeholder: "",
            isBuiltin: true,
            symbol: "figure.walk"
        ),
        QuickSkill(
            id: BuiltinID.marketBrief,
            name: "查行情与相关资讯",
            summary: "查标的行情并搜最新关联新闻，给出要点总结",
            template: """
            查一下下面这个标的或板块：先用 get_stock_quote 拿实时价格与涨跌幅，再用 web_search 搜最近 7 天的关联新闻，最后给一段要点总结（价格事实 + 影响它的事 + 值得盯的点）。
            标的：
            """,
            needsSubject: true,
            placeholder: "股票名、代码或板块",
            isBuiltin: true,
            symbol: "chart.line.uptrend.xyaxis"
        ),
        QuickSkill(
            id: BuiltinID.textToTodos,
            name: "文字拆成待办",
            summary: "把一段文字拆成可执行待办，并直接记进待办列表",
            template: """
            把下面这段文字拆成具体、可执行的待办，然后用 manage_todos 逐条记进待办列表（今天能做的不要给截止时间，必须排期的写清时间）。拆完只回一句记了几条、分别是哪几条。
            文字：
            """,
            needsSubject: true,
            placeholder: "粘贴一段文字",
            isBuiltin: true,
            symbol: "checklist"
        ),
        QuickSkill(
            id: BuiltinID.gameReview,
            name: "游戏评测与史低",
            summary: "联网查口碑、核心玩法、优缺点与 Steam 史低和入手建议",
            template: """
            帮我查这个游戏：先 web_search 查口碑与评测，再说清核心玩法、优缺点、适合谁，最后查 Steam 历史最低价与当前价格，给一个明确的入手建议（现在买 / 等折扣 / 别买）。
            游戏名：
            """,
            needsSubject: true,
            placeholder: "游戏名",
            isBuiltin: true,
            symbol: "gamecontroller.fill"
        ),
        QuickSkill(
            id: BuiltinID.techCompare,
            name: "技术方案对比",
            summary: "联网查证最新状态，输出结构化对比表与选型建议",
            template: """
            对比下面这些方案/工具：先 web_search 查它们的最新状态（版本、维护情况、社区活跃度、已知坑），再输出一张结构化对比表（维度自选但要能支撑选型），最后给明确的选型建议和理由。
            方案：
            """,
            needsSubject: true,
            placeholder: "两个或多个方案，用逗号分隔",
            isBuiltin: true,
            symbol: "square.split.2x2.fill"
        )
    ]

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