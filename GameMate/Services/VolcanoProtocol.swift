import Foundation

struct VolcanoFrame: Sendable {
    let messageType: UInt8
    let event: Int?
    let sessionID: String?
    let payload: Data
}

/// 豆包端到端实时语音的二进制帧。
/// 4 字节 header + event + session id + payload 长度 + payload。
enum VolcanoProtocol {
    static func encode(
        event: Int,
        payload: Data = Data("{}".utf8),
        sessionID: String? = nil,
        messageType: UInt8 = 0b0001,
        json: Bool = true
    ) -> Data {
        var data = Data()
        data.append(0x11)
        data.append((messageType << 4) | 0x04)
        data.append((json ? 0b0001 : 0b0000) << 4)
        data.append(0x00)

        append(UInt32(event), to: &data)

        if let sessionID, !sessionID.isEmpty {
            let bytes = Data(sessionID.utf8)
            append(UInt32(bytes.count), to: &data)
            data.append(bytes)
        }

        append(UInt32(payload.count), to: &data)
        data.append(payload)
        return data
    }

    static func audio(_ pcm: Data, sessionID: String) -> Data {
        encode(event: 200, payload: pcm, sessionID: sessionID, messageType: 0b0010, json: false)
    }

    static func parse(_ data: Data) -> VolcanoFrame? {
        guard data.count >= 8 else { return nil }
        let headerSize = Int(data[0] & 0x0F) * 4
        guard headerSize >= 4, data.count >= headerSize + 4 else { return nil }

        let messageType = data[1] >> 4
        let flags = data[1] & 0x0F
        var index = headerSize

        var event: Int?
        if flags & 0x04 != 0 {
            guard data.count >= index + 4 else { return nil }
            event = Int(readUInt32(data, at: index))
            index += 4
        }

        var sessionID: String?
        if let event, (100...599).contains(event) {
            guard data.count >= index + 4 else { return nil }
            let length = Int(readUInt32(data, at: index))
            index += 4
            guard length >= 0, data.count >= index + length + 4 else { return nil }
            if length > 0, let text = String(data: data[index..<index + length], encoding: .utf8) {
                sessionID = text
            }
            index += length
        }

        guard data.count >= index + 4 else { return nil }
        let length = Int(readUInt32(data, at: index))
        index += 4
        guard length >= 0, data.count >= index + length else { return nil }

        return VolcanoFrame(
            messageType: messageType,
            event: event,
            sessionID: sessionID,
            payload: data.subdata(in: index..<index + length)
        )
    }

    static func json(_ payload: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any]
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    private static func readUInt32(_ data: Data, at index: Int) -> UInt32 {
        (UInt32(data[index]) << 24)
            | (UInt32(data[index + 1]) << 16)
            | (UInt32(data[index + 2]) << 8)
            | UInt32(data[index + 3])
    }
}
