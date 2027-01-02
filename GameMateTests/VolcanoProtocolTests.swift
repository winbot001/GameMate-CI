import XCTest
@testable import GameMate

final class VolcanoProtocolTests: XCTestCase {
    func testStartConnectionFrame() {
        let data = VolcanoProtocol.encode(event: 1)
        XCTAssertEqual(
            [UInt8](data),
            [0x11, 0x14, 0x10, 0x00, 0, 0, 0, 1, 0, 0, 0, 2, 0x7b, 0x7d]
        )
    }

    func testStartSessionCarriesSessionID() throws {
        let payload = Data(#"{"dialog":{"bot_name":"鲸"}}"#.utf8)
        let data = VolcanoProtocol.encode(event: 100, payload: payload, sessionID: "session-1")
        let frame = try XCTUnwrap(VolcanoProtocol.parse(data))

        XCTAssertEqual(frame.messageType, 0b0001)
        XCTAssertEqual(frame.event, 100)
        XCTAssertEqual(frame.sessionID, "session-1")
        XCTAssertEqual(frame.payload, payload)
    }

    func testAudioFrame() throws {
        let data = VolcanoProtocol.encode(
            event: 200,
            payload: Data([0x01, 0x02, 0x03]),
            sessionID: "session-1",
            messageType: 0b0010,
            json: false
        )
        let frame = try XCTUnwrap(VolcanoProtocol.parse(data))

        XCTAssertEqual(frame.messageType, 0b0010)
        XCTAssertEqual(frame.event, 200)
        XCTAssertEqual(frame.sessionID, "session-1")
        XCTAssertEqual([UInt8](frame.payload), [0x01, 0x02, 0x03])
    }

    func testParseServerConnectionStarted() throws {
        let connectID = "98481aaa-bd2d-4671-bb5d-3f5ec7cbdf24"
        let payload = Data(connectID.utf8)
        var data = Data([0x11, 0x94, 0x10, 0x00, 0, 0, 0, 50])
        data.append(contentsOf: [0, 0, 0, UInt8(payload.count)])
        data.append(payload)

        let frame = try XCTUnwrap(VolcanoProtocol.parse(data))
        XCTAssertEqual(frame.event, 50)
        XCTAssertNil(frame.sessionID)
        XCTAssertEqual(String(data: frame.payload, encoding: .utf8), connectID)
    }

    func testParseServerAudioFrameWithSession() throws {
        let session = "session-1"
        let sessionBytes = Data(session.utf8)
        let pcm = Data([0x10, 0x20, 0x30, 0x40])
        var data = Data([0x11, 0xB4, 0x00, 0x00, 0, 0, 1, 96])
        data.append(contentsOf: [0, 0, 0, UInt8(sessionBytes.count)])
        data.append(sessionBytes)
        data.append(contentsOf: [0, 0, 0, UInt8(pcm.count)])
        data.append(pcm)

        let frame = try XCTUnwrap(VolcanoProtocol.parse(data))
        XCTAssertEqual(frame.messageType, 0b1011)
        XCTAssertEqual(frame.event, 352)
        XCTAssertEqual(frame.sessionID, session)
        XCTAssertEqual(frame.payload, pcm)
    }

    func testMalformedFrameReturnsNil() {
        XCTAssertNil(VolcanoProtocol.parse(Data()))
        XCTAssertNil(VolcanoProtocol.parse(Data([0x11, 0x14, 0x10, 0x00])))
    }
}
