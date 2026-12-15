import XCTest
@testable import GameMate

final class VolcanoTTSTests: XCTestCase {
    func testRequestBodyUsesVolcanoTTSSchema() throws {
        let body = VolcanoTTS.requestBody(
            text: "你好",
            appID: "app-id",
            accessToken: "token",
            requestID: "req-1"
        )

        let app = try XCTUnwrap(body["app"] as? [String: Any])
        XCTAssertEqual(app["appid"] as? String, "app-id")
        XCTAssertEqual(app["token"] as? String, "token")
        XCTAssertEqual(app["cluster"] as? String, "volcano_tts")

        let audio = try XCTUnwrap(body["audio"] as? [String: Any])
        XCTAssertEqual(audio["voice_type"] as? String, VolcanoTTSConfig.voiceType)
        XCTAssertEqual(audio["encoding"] as? String, "mp3")

        let request = try XCTUnwrap(body["request"] as? [String: Any])
        XCTAssertEqual(request["text"] as? String, "你好")
        XCTAssertEqual(request["operation"] as? String, "query")
        XCTAssertEqual(request["reqid"] as? String, "req-1")
    }

    func testAuthorizationHeaderUsesBearerSemicolon() {
        let headers = VolcanoTTS.headers(accessToken: "abc")
        XCTAssertEqual(headers["Authorization"], "Bearer;abc")
        XCTAssertEqual(headers["Content-Type"], "application/json")
    }

    func testDecodeSuccessReturnsAudio() throws {
        let audio = Data([0x49, 0x44, 0x33, 0x04])
        let payload: [String: Any] = [
            "code": 3000,
            "message": "Success",
            "data": audio.base64EncodedString()
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        XCTAssertEqual(try VolcanoTTS.decode(data), audio)
    }

    func testDecodeServerErrorCarriesCodeAndMessage() throws {
        let payload: [String: Any] = ["code": 3001, "message": "invalid voice"]
        let data = try JSONSerialization.data(withJSONObject: payload)

        XCTAssertThrowsError(try VolcanoTTS.decode(data)) { error in
            XCTAssertEqual(error as? VolcanoTTSError, VolcanoTTSError.server(3001, "invalid voice"))
        }
    }

    func testDecodeEmptyAudioThrows() throws {
        let payload: [String: Any] = ["code": 3000, "message": "Success", "data": ""]
        let data = try JSONSerialization.data(withJSONObject: payload)

        XCTAssertThrowsError(try VolcanoTTS.decode(data)) { error in
            XCTAssertEqual(error as? VolcanoTTSError, VolcanoTTSError.emptyAudio)
        }
    }

    func testDecodeMalformedResponseThrows() {
        XCTAssertThrowsError(try VolcanoTTS.decode(Data("not json".utf8))) { error in
            XCTAssertEqual(error as? VolcanoTTSError, VolcanoTTSError.invalidResponse)
        }
    }
}