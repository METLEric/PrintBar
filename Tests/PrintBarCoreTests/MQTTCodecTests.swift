import Foundation
import Testing
@testable import PrintBarCore

@Suite struct MQTTCodecTests {
    @Test func encodesConnect() {
        let bytes = [UInt8](MQTTCodec.connect(clientID: "c", username: "u", password: "p", keepAlive: 30))
        #expect(bytes == [0x10, 19, 0, 4, 77, 81, 84, 84, 4, 0xC2, 0, 30, 0, 1, 99, 0, 1, 117, 0, 1, 112])
    }

    @Test func longPacketsUseMultiByteLength() {
        let packet = MQTTCodec.connect(clientID: "c", username: "u", password: String(repeating: "x", count: 200), keepAlive: 30)
        #expect([UInt8](packet.prefix(3)) == [0x10, 0x80 | (218 - 128), 1])
        #expect(packet.count == 218 + 3)
    }

    @Test func statusRequestIsTheOnlyPublish() throws {
        var d = MQTTCodec.Decoder()
        d.append(MQTTCodec.statusRequest(serial: "ABC"))
        let packet = try d.next()
        #expect(packet == .publish(topic: "device/ABC/request",
                                   payload: Data(#"{"pushing":{"sequence_id":"0","command":"pushall"}}"#.utf8)))
    }

    @Test(arguments: [1, 2, 7, 1000])
    func decodesAcrossAnySplit(chunk: Int) throws {
        let stream = Data([0x20, 2, 0, 0, 0x90, 3, 0, 1, 0]) + MQTTCodec.statusRequest(serial: "A") + Data([0xD0, 0])
        var d = MQTTCodec.Decoder()
        var got: [MQTTCodec.Packet] = []
        for start in stride(from: 0, to: stream.count, by: chunk) {
            d.append(stream.subdata(in: start..<min(start + chunk, stream.count)))
            while let p = try d.next() { got.append(p) }
        }
        #expect(got.count == 4)
        #expect(got.first == .connack(code: 0) && got.last == .pingresp)
    }

    @Test(arguments: [[0x30, 0xFF, 0xFF, 0xFF, 0xFF, 1], [0x30, 2, 0, 9], [0x20, 0]] as [[UInt8]])
    func malformedInputThrows(bytes: [UInt8]) {
        #expect(throws: MQTTCodec.Malformed.self) {
            var d = MQTTCodec.Decoder()
            d.append(Data(bytes))
            _ = try d.next()
        }
    }
}
