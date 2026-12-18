import XCTest
@testable import GameMate

/// 雾光实时语音入口契约：鲸页顶栏电话入口 + 单一的 RootView fullScreenCover 路由。
@MainActor
final class VoiceEntryContractTests: XCTestCase {

    private func source(_ relativePath: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func code(_ relativePath: String) throws -> String {
        try source(relativePath)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") && !$0.hasPrefix("*") }
            .joined(separator: "\n")
    }

    func testWhaleHeaderHasLiveVoiceEntry() throws {
        let buttons = try code("GameMate/Core/IconButtons.swift")
        XCTAssertTrue(buttons.contains("struct MistCallHeaderButton"))
        XCTAssertTrue(buttons.contains("Image(systemName: \"phone.fill\")"))
        XCTAssertTrue(buttons.contains(".frame(width: 44, height: 44)"))
        XCTAssertTrue(buttons.contains(".accessibilityLabel(\"实时语音\")"))

        let assistant = try code("GameMate/Views/AssistantView.swift")
        XCTAssertTrue(assistant.contains("MistCallHeaderButton {"))
        XCTAssertTrue(assistant.contains("startCall()"))
    }

    func testStartCallKeepsConfigGuardAndRoutesThroughRouter() throws {
        let assistant = try code("GameMate/Views/AssistantView.swift")
        XCTAssertTrue(assistant.contains("guard hasKey || VolcanoConfig.isConfigured else"))
        XCTAssertTrue(assistant.contains("sheet = .settings"))
        XCTAssertTrue(assistant.contains("router.requestCall()"))
        XCTAssertFalse(assistant.contains("showCall"), "AssistantView 不应再持有第二处 fullScreenCover")
        XCTAssertFalse(assistant.contains("VoiceCallView()"), "实时通话只由 RootView 弹出")
        XCTAssertFalse(assistant.contains("onChange(of: router.callRequest)"), "请求监听只保留 RootView 一处")
    }

    func testRootViewOpensCallFromAnyPageIncludingWhale() throws {
        let root = try code("GameMate/App/RootView.swift")
        XCTAssertTrue(root.contains(".onChange(of: router.callRequest)"))
        XCTAssertTrue(root.contains("showCall = true"))
        XCTAssertFalse(root.contains("guard !showCall, !router.askPresented"), "鲸页不应再拦截 callRequest")
        XCTAssertEqual(root.components(separatedBy: "VoiceCallView()").count - 1, 1)

        let tools = try code("GameMate/Services/AssistantActionTools.swift")
        XCTAssertTrue(tools.contains("case \"call\": router.requestCall()"))
    }

    func testRequestCallIncrementsCounter() {
        let router = AppRouter.shared
        let before = router.callRequest
        router.requestCall()
        XCTAssertEqual(router.callRequest, before + 1)
    }
}
