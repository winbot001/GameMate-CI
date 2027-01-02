import XCTest
@testable import GameMate

/// 字号规范护栏：任何一次迭代都不允许把层级改乱、
/// 更不允许再出现「标题比正文小」的回归。
final class TypographyScaleTests: XCTestCase {

    /// 任务书给定的核心层级：pageTitle > kpi > sectionTitle > cardTitle > body > control > meta > microBadge
    private let chain: [GMType.Role] = [
        .pageTitle, .kpi, .sectionTitle, .cardTitle,
        .body, .control, .meta, .microBadge
    ]

    func testCoreScaleIsStrictlyDescending() {
        for index in 1..<chain.count {
            let previous = GMType.baseSize(chain[index - 1])
            let current = GMType.baseSize(chain[index])
            XCTAssertGreaterThan(
                previous,
                current,
                "\(chain[index - 1].rawValue)(\(previous)pt) 必须严格大于 \(chain[index].rawValue)(\(current)pt)"
            )
        }
    }

    /// 页面主标题 30 / 区块 17 / 卡片 16 / 正文 15 / 控件 14 / 元信息 13 / 徽章 11
    func testDesignSpecValues() {
        XCTAssertEqual(GMType.baseSize(.pageTitle), 30)
        XCTAssertEqual(GMType.baseSize(.pageSubtitle), 14)
        XCTAssertEqual(GMType.baseSize(.sectionTitle), 17)
        XCTAssertEqual(GMType.baseSize(.cardTitle), 16)
        XCTAssertEqual(GMType.baseSize(.body), 15)
        XCTAssertEqual(GMType.baseSize(.control), 14)
        XCTAssertEqual(GMType.baseSize(.meta), 13)
        XCTAssertEqual(GMType.baseSize(.microBadge), 11)
    }

    /// KPI 大字必须在 26–28pt，且用等宽数字
    func testKPIIsInsideDesignRange() {
        let kpi = GMType.baseSize(.kpi)
        XCTAssertGreaterThanOrEqual(kpi, 26)
        XCTAssertLessThanOrEqual(kpi, 28)
        XCTAssertEqual(GMType.Role.kpi.weight, .bold)
    }

    /// 区块 / 卡片标题永远 ≥ 16pt，正文永远 ≥ 15pt —— 从根上杜绝「标题比正文小」
    func testTitlesAreNeverSmallerThanBody() {
        XCTAssertGreaterThanOrEqual(GMType.baseSize(.sectionTitle), 16)
        XCTAssertGreaterThanOrEqual(GMType.baseSize(.cardTitle), 16)
        XCTAssertGreaterThanOrEqual(GMType.baseSize(.body), 15)
        XCTAssertGreaterThan(GMType.baseSize(.sectionTitle), GMType.baseSize(.body))
        XCTAssertGreaterThan(GMType.baseSize(.cardTitle), GMType.baseSize(.body))
    }

    /// 卡片内紧凑按钮允许 12.5–13pt，但绝不能缩到 10–11pt
    func testCompactControlStaysReadable() {
        XCTAssertGreaterThanOrEqual(GMType.baseSize(.compactControl), 12.5)
        XCTAssertLessThanOrEqual(GMType.baseSize(.compactControl), 13)
        XCTAssertGreaterThan(GMType.baseSize(.compactControl), GMType.baseSize(.microBadge))
    }

    /// 只有微徽章用等宽字体；正文 / 标题都必须走系统默认字面
    func testOnlyMicroBadgeIsMonospaced() {
        XCTAssertEqual(GMType.Role.microBadge.design, .monospaced)
        for role in GMType.Role.allCases where role != .microBadge {
            XCTAssertEqual(role.design, .default, "\(role.rawValue) 不应该用等宽字体")
        }
    }

    func testRoleWeightsFollowHierarchy() {
        XCTAssertEqual(GMType.Role.pageTitle.weight, .bold)
        XCTAssertEqual(GMType.Role.sectionTitle.weight, .semibold)
        XCTAssertEqual(GMType.Role.cardTitle.weight, .semibold)
        XCTAssertEqual(GMType.Role.body.weight, .regular)
        XCTAssertEqual(GMType.Role.control.weight, .medium)
        XCTAssertEqual(GMType.Role.meta.weight, .regular)
        XCTAssertEqual(GMType.Role.microBadge.weight, .semibold)
    }

    /// 紧凑页头必须介于区块标题和页面主标题之间
    func testCompactPageTitleSitsBetweenSectionAndPage() {
        XCTAssertGreaterThan(GMType.baseSize(.compactPageTitle), GMType.baseSize(.sectionTitle))
        XCTAssertLessThan(GMType.baseSize(.compactPageTitle), GMType.baseSize(.pageTitle))
    }

    /// 每个角色都有正的缩放基准，且按 Dynamic Type 缩放后仍是有限正数
    func testEveryRoleScalesFromPositiveBase() {
        for role in GMType.Role.allCases {
            XCTAssertGreaterThan(role.baseSize, 0, "\(role.rawValue) 字号必须为正")
            let scaled = GMType.size(role)
            XCTAssertTrue(scaled.isFinite, "\(role.rawValue) 缩放后必须是有限值")
            XCTAssertGreaterThan(scaled, 0, "\(role.rawValue) 缩放后必须为正")
        }
    }

    /// 核心层级 8 个角色的字号必须两两不同，避免层级含混
    func testCoreRolesHaveDistinctSizes() {
        let sizes = chain.map { GMType.baseSize($0) }
        XCTAssertEqual(Set(sizes).count, sizes.count, "核心层级出现重复字号：\(sizes)")
    }
}