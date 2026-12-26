import AppKit
import SwiftUI
import Testing
@testable import PrintBar
@testable import PrintBarCore

/// Writes pictures of the interface when SNAPSHOT_DIR is set; otherwise checks that it lays out.
@MainActor @Suite struct SnapshotTests {
    private func render(_ view: some View, _ name: String, dark: Bool = false) throws {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(host.frame.height > 40)
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: dir).appending(path: name + ".png"))
    }

    private func printer(_ name: String, _ fields: String?, online: Bool = true, age: TimeInterval = 0) -> Printer {
        var p = Printer(info: PrinterInfo(serial: name, name: name, model: "", online: online))
        if let fields { _ = p.receive(Data("{\"print\":{\"command\":\"push_status\",\(fields)}}".utf8), now: Date() - age) }
        return p
    }

    @Test(arguments: [false, true]) func cards(dark: Bool) throws {
        let temps = #""nozzle_temper":220,"nozzle_target_temper":220,"bed_temper":55,"bed_target_temper":55"#
        let printers = [
            printer("Workshop X1C", #""gcode_state":"RUNNING","stg_cur":4,"mc_percent":62,"mc_remaining_time":74,"layer_num":148,"total_layer_num":240,"subtask_name":"bracket_v3","# + temps),
            printer("Garage H2D", #""gcode_state":"PAUSE","stg_cur":6,"mc_percent":18,"layer_num":20,"total_layer_num":300,"print_error":134184967,"subtask_name":"a_really_long_project_name_that_does_not_fit_on_one_line_v12","device":{"extruder":{"info":[{"id":0,"temp":14418140},{"id":1,"temp":5767327}]},"bed":{"info":{"temp":3604535}}}"#),
            printer("Office P1S", #""gcode_state":"IDLE","stg_cur":255,"nozzle_temper":24,"bed_temper":23"#),
            printer("Failed one", #""gcode_state":"FAILED","subtask_name":"vase","nozzle_temper":40"#),
            printer("Quiet one", #""gcode_state":"RUNNING","mc_percent":50"#, age: 900),
            printer("Off", nil, online: false),
        ]
        try render(VStack(spacing: 0) {
            ForEach(printers) { PrinterCard(printer: $0, now: Date(), connected: true); Divider() }
        }.frame(width: 320), dark ? "cards-dark" : "cards", dark: dark)
    }

    @Test func signedOut() throws {
        let monitor = Monitor(store: MemoryStore())
        try render(PanelView(monitor: monitor, openSettings: {}), "panel-signed-out")
        try render(SettingsView(monitor: monitor), "settings")
    }
}
