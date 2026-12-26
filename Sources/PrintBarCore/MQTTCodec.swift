import Foundation

/// The small part of MQTT 3.1.1 this app needs. The only publish it can encode is a status request.
enum MQTTCodec {
    enum Packet: Equatable {
        case connack(code: UInt8)
        case suback
        case pingresp
        case publish(topic: String, payload: Data)
        case other(type: UInt8)
    }

    struct Malformed: Error {}

    static let pingreq = Data([0xC0, 0])
    static let disconnect = Data([0xE0, 0])

    static func connect(clientID: String, username: String, password: String, keepAlive: UInt16) -> Data {
        var body = string("MQTT")
        body.append(4) // protocol level 3.1.1
        body.append(0xC2) // username, password, clean session
        body.append(uint16(keepAlive))
        for part in [clientID, username, password] { body.append(string(part)) }
        return packet(0x10, body)
    }

    static func subscribe(id: UInt16, serials: [String]) -> Data {
        var body = uint16(id)
        for serial in serials {
            body.append(string("device/\(serial)/report"))
            body.append(0) // QoS 0
        }
        return packet(0x82, body)
    }

    static func statusRequest(serial: String) -> Data {
        var body = string("device/\(serial)/request")
        body.append(Data(#"{"pushing":{"sequence_id":"0","command":"pushall"}}"#.utf8))
        return packet(0x30, body)
    }

    private static func packet(_ header: UInt8, _ body: Data) -> Data {
        var out = Data([header])
        var length = body.count
        repeat {
            let byte = UInt8(length % 128)
            length /= 128
            out.append(length > 0 ? byte | 0x80 : byte)
        } while length > 0
        out.append(body)
        return out
    }

    private static func uint16(_ v: UInt16) -> Data { Data([UInt8(v >> 8), UInt8(v & 0xFF)]) }

    private static func string(_ s: String) -> Data {
        let bytes = Data(s.utf8)
        return uint16(UInt16(clamping: bytes.count)) + bytes
    }

    /// Reassembles packets from arbitrarily split network reads.
    struct Decoder {
        private static let maxLength = 8 * 1024 * 1024
        private var buffer: [UInt8] = []

        mutating func append(_ data: Data) { buffer.append(contentsOf: data) }

        mutating func next() throws -> Packet? {
            var length = 0, shift = 0, index = 1
            while true {
                guard index < buffer.count else { return nil }
                let byte = buffer[index]
                length |= Int(byte & 0x7F) << shift
                index += 1
                if byte & 0x80 == 0 { break }
                shift += 7
                if shift > 21 { throw Malformed() }
            }
            guard length <= Self.maxLength else { throw Malformed() }
            guard buffer.count >= index + length else { return nil }
            let header = buffer[0]
            let body = Array(buffer[index..<index + length])
            buffer.removeFirst(index + length)
            return try Self.parse(header, body)
        }

        private static func parse(_ header: UInt8, _ body: [UInt8]) throws -> Packet {
            switch header >> 4 {
            case 2:
                guard body.count == 2 else { throw Malformed() }
                return .connack(code: body[1])
            case 3:
                guard body.count >= 2 else { throw Malformed() }
                let topicEnd = 2 + Int(body[0]) << 8 + Int(body[1])
                let hasPacketID = header & 0x06 != 0
                let start = topicEnd + (hasPacketID ? 2 : 0)
                guard body.count >= start, let topic = String(bytes: body[2..<topicEnd], encoding: .utf8)
                else { throw Malformed() }
                return .publish(topic: topic, payload: Data(body[start...]))
            case 9: return .suback
            case 13: return .pingresp
            default: return .other(type: header >> 4)
            }
        }
    }
}
