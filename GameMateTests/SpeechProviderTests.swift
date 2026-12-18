import XCTest
@testable import GameMate

final class SpeechProviderTests: XCTestCase {
    func testPlanPriorityIsIFlytekThenVolcanoThenSystem() {
        XCTAssertEqual(
            SpeechEnginePlan.resolve(volcanoConfigured: true, iflytekConfigured: true).engines,
            [.iflytek, .volcano, .system]
        )
        XCTAssertEqual(
            SpeechEnginePlan.resolve(volcanoConfigured: true, iflytekConfigured: false).engines,
            [.volcano, .system]
        )
        XCTAssertEqual(
            SpeechEnginePlan.resolve(volcanoConfigured: false, iflytekConfigured: true).engines,
            [.iflytek, .system]
        )
        XCTAssertEqual(
            SpeechEnginePlan.resolve(volcanoConfigured: false, iflytekConfigured: false).engines,
            [.system]
        )
    }

    func testPlanSummaryMatchesFirstAvailableEngine() {
        XCTAssertEqual(
            SpeechEnginePlan.resolve(volcanoConfigured: true, iflytekConfigured: true).summary,
            SpeechEngine.iflytek.displayName
        )
        XCTAssertEqual(
            SpeechEnginePlan.resolve(volcanoConfigured: true, iflytekConfigured: false).summary,
            SpeechEngine.volcano.displayName
        )
        XCTAssertEqual(
            SpeechEnginePlan.resolve(volcanoConfigured: false, iflytekConfigured: true).summary,
            SpeechEngine.iflytek.displayName
        )
        XCTAssertEqual(
            SpeechEnginePlan.resolve(volcanoConfigured: false, iflytekConfigured: false).summary,
            SpeechEngine.system.displayName
        )
    }

    func testFallbackUsesVolcanoWhenIFlytekFails() async throws {
        let audio = Data([0x01, 0x02])
        let providers: [SpeechEngine: SpeechSynthesizing] = [
            .iflytek: FakeSynthesizer(succeeds: false, data: Data()),
            .volcano: FakeSynthesizer(succeeds: true, data: audio)
        ]

        let outcome = await SpeechSynthesisFallback.firstWorking(
            text: "你好",
            engines: [.iflytek, .volcano, .system]
        ) { engine, text in
            guard let provider = providers[engine] else { return nil }
            return try await provider.synthesize(text)
        }

        let result = try XCTUnwrap(outcome)
        XCTAssertEqual(result.engine, .volcano)
        XCTAssertEqual(result.audio ?? Data(), audio)
    }

    func testFallbackUsesSystemWhenAllOnlineProvidersFail() async {
        let providers: [SpeechEngine: SpeechSynthesizing] = [
            .volcano: FakeSynthesizer(succeeds: false, data: Data()),
            .iflytek: FakeSynthesizer(succeeds: false, data: Data())
        ]

        let outcome = await SpeechSynthesisFallback.firstWorking(
            text: "你好",
            engines: [.iflytek, .volcano, .system]
        ) { engine, text in
            guard let provider = providers[engine] else { return nil }
            return try await provider.synthesize(text)
        }

        XCTAssertEqual(outcome?.engine, .system)
        XCTAssertNil(outcome?.audio)
    }

    func testFallbackReturnsNilWithoutSystem() async {
        let outcome = await SpeechSynthesisFallback.firstWorking(
            text: "你好",
            engines: [.iflytek, .volcano]
        ) { _, _ in
            throw FakeError.failed
        }

        XCTAssertNil(outcome)
    }

    func testTranscriptPrefersVolcanoFinal() {
        XCTAssertEqual(
            VoiceTranscriptResolver.resolve(volcano: "火山结果", apple: "本机结果"),
            "火山结果"
        )
    }

    func testTranscriptFallsBackToApple() {
        XCTAssertEqual(
            VoiceTranscriptResolver.resolve(volcano: nil, apple: "本机结果"),
            "本机结果"
        )
        XCTAssertEqual(
            VoiceTranscriptResolver.resolve(volcano: "  ", apple: " 本机结果 "),
            "本机结果"
        )
    }
}

private enum FakeError: Error {
    case failed
}

private struct FakeSynthesizer: SpeechSynthesizing {
    let succeeds: Bool
    let data: Data

    func synthesize(_ text: String) async throws -> Data {
        if succeeds { return data }
        throw FakeError.failed
    }
}