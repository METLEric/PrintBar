import Foundation
import Network

public struct MQTTEndpoint: Sendable {
    let host: String
    let port: UInt16
    let tls: Bool

    public init(host: String, port: UInt16, tls: Bool) {
        self.host = host
        self.port = port
        self.tls = tls
    }

    public static let bambu = MQTTEndpoint(host: "us.mqtt.bambulab.com", port: 8883, tls: true)
}

/// One connection attempt. `events` always ends, with `.closed` last unless `close()` was called.
final class MQTTConnection: @unchecked Sendable {
    enum Event: Equatable {
        case connected
        case refused(code: UInt8)
        case report(serial: String, payload: Data)
        case closed(reason: String)
    }

    private static let keepAlive: UInt16 = 30

    let events: AsyncStream<Event>
    private let output: AsyncStream<Event>.Continuation
    private let queue = DispatchQueue(label: "PrintBar.mqtt")
    private let connection: NWConnection
    private let hello: Data

    // Everything below is touched only on `queue`.
    private var decoder = MQTTCodec.Decoder()
    private var timer: DispatchSourceTimer?
    private var lastReceived = DispatchTime.now()
    private var accepted = false
    private var finished = false
    private var nextID: UInt16 = 1

    init(endpoint: MQTTEndpoint, username: String, password: String) {
        (events, output) = AsyncStream.makeStream()
        connection = NWConnection(
            host: .init(endpoint.host), port: .init(rawValue: endpoint.port)!,
            using: endpoint.tls ? .tls : .tcp)
        hello = MQTTCodec.connect(
            clientID: "PrintBar-\(UUID().uuidString)", username: username, password: password,
            keepAlive: Self.keepAlive)
    }

    func open() {
        queue.async { [self] in
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    send(hello)
                    receive()
                case .waiting(let error), .failed(let error):
                    finish(error.localizedDescription)
                default: break
                }
            }
            connection.start(queue: queue)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 15, repeating: 15)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    func subscribe(to serials: [String]) {
        guard !serials.isEmpty else { return }
        queue.async { [self] in
            send(MQTTCodec.subscribe(id: nextID, serials: serials))
            nextID = nextID == .max ? 1 : nextID + 1
        }
    }

    func requestStatus(serial: String) {
        queue.async { [self] in send(MQTTCodec.statusRequest(serial: serial)) }
    }

    func close() {
        queue.async { [self] in finish(nil) }
    }

    private func tick() {
        if !accepted { return finish("The connection timed out.") }
        let silence = DispatchTime.now().uptimeNanoseconds - lastReceived.uptimeNanoseconds
        if silence > 45_000_000_000 { return finish("The connection stopped responding.") }
        send(MQTTCodec.pingreq)
    }

    private func send(_ data: Data) {
        guard !finished else { return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error { self?.finish(error.localizedDescription) }
        })
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, !finished else { return }
            if let data {
                lastReceived = .now()
                decoder.append(data)
                do {
                    while !finished, let packet = try decoder.next() { handle(packet) }
                } catch {
                    return finish("Bambu sent a message this app could not read.")
                }
            }
            if let error { return finish(error.localizedDescription) }
            if isComplete { return finish("The server closed the connection.") }
            receive()
        }
    }

    private func handle(_ packet: MQTTCodec.Packet) {
        switch packet {
        case .connack(code: 0):
            accepted = true
            output.yield(.connected)
        case .connack(let code):
            output.yield(.refused(code: code))
            finish("Bambu refused the live connection.")
        case .publish(let topic, let payload):
            let parts = topic.split(separator: "/")
            if parts.count == 3, parts[0] == "device", parts[2] == "report" {
                output.yield(.report(serial: String(parts[1]), payload: payload))
            }
        default: break
        }
    }

    private func finish(_ reason: String?) {
        guard !finished else { return }
        if accepted, reason == nil { send(MQTTCodec.disconnect) }
        finished = true
        timer?.cancel()
        connection.stateUpdateHandler = nil
        // Lets a queued DISCONNECT go out, then tears the connection down.
        if reason == nil {
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { [connection] _ in connection.cancel() })
        } else {
            connection.cancel()
        }
        if let reason { output.yield(.closed(reason: reason)) }
        output.finish()
    }
}
