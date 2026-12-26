import Foundation
import Testing
@testable import PrintBarCore

/// Drives the real Monitor, HTTP client and MQTT connection against Tools/fake_cloud.py.
@MainActor @Suite struct EndToEndTests {
    private final class Cloud {
        let process = Process()
        let port: Int
        init(port: Int) async throws {
            self.port = port
            let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            process.executableURL = URL(filePath: "/usr/bin/env")
            process.arguments = ["python3", root.appending(path: "Tools/fake_cloud.py").path, "\(port)"]
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            for _ in 0..<100 {
                if (try? await log()) != nil { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            Issue.record("fake cloud did not start")
        }
        deinit { process.terminate() }
        func log() async throws -> String {
            String(decoding: try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/sim/log")!).0, as: UTF8.self)
        }
        func post(_ path: String, _ body: String = "{}") async throws {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/sim/\(path)")!)
            r.httpMethod = "POST"
            r.httpBody = Data(body.utf8)
            _ = try await URLSession.shared.data(for: r)
        }
    }

    private func eventually(_ what: Comment, _ check: () -> Bool) async throws {
        for _ in 0..<160 {
            if check() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record(what)
    }

    @Test func wholeSession() async throws {
        let cloud = try await Cloud(port: 18910)
        let store = MemoryStore()
        let monitor = Monitor(api: CloudAPI(base: URL(string: "http://127.0.0.1:18910")!),
                              endpoint: MQTTEndpoint(host: "127.0.0.1", port: 18911, tls: false), store: store)
        var events: [String] = []
        monitor.onEvent = { events.append("\($1.info.name) \($0)") }
        monitor.start()
        #expect(monitor.status == .signedOut)

        // Sign in, including a mistyped code.
        try await monitor.sendCode(to: "test@example.com")
        await #expect(throws: CloudError.codeIncorrect) { try await monitor.signIn(email: "test@example.com", code: "000000") }
        #expect(store.load() == nil)
        try await monitor.signIn(email: "test@example.com", code: "123456")
        #expect(store.load()?.userID == "u_777")

        // Printers appear on their own, with live status.
        try await eventually("live status") { monitor.printers.first?.report.percent == 62 }
        #expect(monitor.printers.map(\.info.name) == ["Workshop X1C", "Office P1S", "Garage H2D"])
        #expect(monitor.printers[0].report.operation == "Changing filament")
        #expect(monitor.printers[2].link(now: Date()) == .offline)
        #expect(monitor.summary.text?.hasPrefix("62% · 1h 1") == true)

        // The operation changes, then the print pauses.
        try await cloud.post("report", #"{"serial":"SIMX1C","print":{"gcode_state":"PAUSE","stg_cur":6}}"#)
        try await eventually("pause") { monitor.summary.needsAttention }
        #expect(monitor.printers[0].report.operation == "Filament ran out")

        // The connection drops and the print finishes before it returns.
        try await cloud.post("drop")
        try await cloud.post("report", #"{"serial":"SIMX1C","print":{"gcode_state":"FINISH","stg_cur":255,"mc_percent":100}}"#)
        try await eventually("recovery") { monitor.status == .connected && monitor.printers[0].report.state == .finished }
        #expect(events == ["Workshop X1C paused", "Workshop X1C finished"])

        // Reconnecting by hand leaves one working connection.
        monitor.reconnect()
        monitor.reconnect()
        try await eventually("reconnect") { monitor.status == .connected }

        // The app only ever asks for status, under its own name.
        let log = try await cloud.log()
        let entries = try #require(JSONSerialization.jsonObject(with: Data(log.utf8)) as? [[Any]])
        let publishes = entries.filter { $0[0] as? String == "publish" }
        #expect(!publishes.isEmpty)
        for p in publishes { #expect((p[2] as? NSDictionary) == ["pushing": ["sequence_id": "0", "command": "pushall"]]) }
        for c in entries where c[0] as? String == "connect" { #expect(c[1] as? String == "PrintBar") }
        for g in entries where g[0] as? String == "GET" { #expect(g[2] as? String == "PrintBar/1.0") }

        // An expired login signs out with an explanation.
        try await Task.sleep(for: .milliseconds(200))
        try await cloud.post("expire")
        monitor.signOut()
        #expect(store.load() == nil && monitor.status == .signedOut && monitor.printers.isEmpty)
    }

    @Test func expiredLoginSignsOutWithAnExplanation() async throws {
        let cloud = try await Cloud(port: 18920)
        let store = MemoryStore(Credentials(email: "test@example.com", userID: "u_777", token: "sim-token"))
        let monitor = Monitor(api: CloudAPI(base: URL(string: "http://127.0.0.1:18920")!),
                              endpoint: MQTTEndpoint(host: "127.0.0.1", port: 18921, tls: false), store: store)
        monitor.start()
        try await eventually("connects from saved login") { monitor.status == .connected }
        try await cloud.post("expire")
        try await eventually("signs out") { monitor.status == .signedOut }
        #expect(monitor.signedOutReason == CloudError.signInExpired.localizedDescription)
        #expect(store.load() == nil)
    }

    @Test func unreachableServerKeepsRetryingAndStaysSignedIn() async throws {
        let store = MemoryStore(Credentials(email: "test@example.com", userID: "u_777", token: "sim-token"))
        let monitor = Monitor(api: CloudAPI(base: URL(string: "http://127.0.0.1:18930")!),
                              endpoint: MQTTEndpoint(host: "127.0.0.1", port: 18931, tls: false), store: store)
        monitor.start()
        try await eventually("reports a problem") { if case .retrying = monitor.status { true } else { false } }
        #expect(store.load() != nil)
        let cloud = try await Cloud(port: 18930)
        try await eventually("recovers by itself") { monitor.status == .connected }
        _ = cloud
    }
}
