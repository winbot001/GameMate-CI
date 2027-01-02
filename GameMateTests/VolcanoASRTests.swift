import XCTest
@testable import GameMate

final class VolcanoASRTests: XCTestCase {
    func testFullClientRequestFrameHeader() {
        let frame = VolcanoASRProtocol.fullClientRequest(json: Data(#"{"a":1}"#.utf8))
        XCTAssertEqual([UInt8](frame.prefix(4)), [0x11, 0x10, 0x10, 0x00])
        XCTAssertEqual(Int(frame.count), 4 + 4 + 7)
    }

    func testAudioFrameUsesLastFlag() {
        let normal = VolcanoASRProtocol.audioFrame(Data([0x01, 0x02]), isLast: false)
        let last = VolcanoASRProtocol.audioFrame(Data(), isLast: true)

        XCTAssertEqual([UInt8](normal.prefix(4)), [0x11, 0x20, 0x00, 0x00])
        XCTAssertEqual([UInt8](last.prefix(4)), [0x11, 0x22, 0x00, 0x00])
    }

    func testHeadersReuseVolcanoCredentials() {
        let headers = VolcanoASRConfig.headers(
            appID: "app-id",
            accessToken: "access-token",
            connectID: "connect-1",
            requestID: "request-1"
        )

        XCTAssertEqual(headers["X-Api-App-Key"], "app-id")
        XCTAssertEqual(headers["X-Api-Access-Key"], "access-token")
        XCTAssertEqual(headers["X-Api-Resource-Id"], "volc.bigasr.sauc.duration")
        XCTAssertEqual(headers["X-Api-Connect-Id"], "connect-1")
        XCTAssertEqual(headers["X-Api-Request-Id"], "request-1")
    }

    func testRequestBodyUses16kMonoPCM() throws {
        let body = VolcanoASRConfig.requestBody()
        let audio = try XCTUnwrap(body["audio"] as? [String: Any])
        XCTAssertEqual(audio["format"] as? String, "pcm")
        XCTAssertEqual(audio["codec"] as? String, "raw")
        XCTAssertEqual(audio["rate"] as? Int, 16000)
        XCTAssertEqual(audio["bits"] as? Int, 16)
        XCTAssertEqual(audio["channel"] as? Int, 1)

        let request = try XCTUnwrap(body["request"] as? [String: Any])
        XCTAssertEqual(request["model_name"] as? String, "bigmodel")
        XCTAssertEqual(request["show_utterances"] as? Bool, true)
    }

    func testParsePartialResult() throws {
        let json = #"{"result":{"text":"你好","utterances":[{"text":"你好","definite":false}]}}"#
        let frame = serverFrame(type: 0b1001, flags: 0b0000, payload: Data(json.utf8))
        let parsed = try XCTUnwrap(VolcanoASRProtocol.parse(frame))
        let result = try XCTUnwrap(VolcanoASRProtocol.result(from: parsed.payload))

        XCTAssertEqual(result.text, "你好")
        XCTAssertFalse(result.isFinal)
        XCTAssertFalse(parsed.isFinal)
    }

    func testParseFinalFlag() throws {
        let json = #"{"result":{"text":"好的","utterances":[]}}"#
        let frame = serverFrame(type: 0b1001, flags: 0b0010, payload: Data(json.utf8))
        let parsed = try XCTUnwrap(VolcanoASRProtocol.parse(frame))
        let result = try XCTUnwrap(VolcanoASRProtocol.result(from: parsed.payload))

        XCTAssertEqual(result.text, "好的")
        XCTAssertTrue(parsed.isFinal)
    }

    func testDefiniteUtteranceMarksFinal() throws {
        let json = #"{"result":{"text":"晚安","utterances":[{"text":"晚安","definite":true}]}}"#
        let frame = serverFrame(type: 0b1001, flags: 0b0000, payload: Data(json.utf8))
        let parsed = try XCTUnwrap(VolcanoASRProtocol.parse(frame))
        let result = try XCTUnwrap(VolcanoASRProtocol.result(from: parsed.payload))

        XCTAssertTrue(result.isFinal)
        XCTAssertEqual(result.text, "晚安")
    }

    func testParseErrorFrame() throws {
        let frame = serverFrame(
            type: 0b1111,
            flags: 0b0000,
            payload: Data("bad".utf8),
            errorCode: 45000001
        )
        let parsed = try XCTUnwrap(VolcanoASRProtocol.parse(frame))

        XCTAssertEqual(parsed.messageType, 0b1111)
        XCTAssertEqual(parsed.errorCode ?? 0, 45000001)
        XCTAssertEqual(String(data: parsed.payload, encoding: .utf8) ?? "", "bad")
    }

    // MARK: - helpers

    private func serverFrame(
        type: UInt8,
        flags: UInt8,
        payload: Data,
        errorCode: UInt32? = nil
    ) -> Data {
        var data = Data([0x11, (type << 4) | flags, 0x10, 0x00])
        if let errorCode {
            var big = errorCode.bigEndian
            withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
        }
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }
}