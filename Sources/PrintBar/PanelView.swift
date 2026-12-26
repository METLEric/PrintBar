import PrintBarCore
import SwiftUI

struct PanelView: View {
    let monitor: Monitor
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if case .retrying(let reason) = monitor.status {
                Label("Reconnecting. \(reason)", systemImage: "wifi.exclamationmark")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
        .padding(.vertical, 12)
                Divider()
            }
            content
            Divider()
            HStack {
                Button("Settings…", action: openSettings)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 320)
        .onAppear { monitor.panelOpened() }
    }

    @ViewBuilder private var content: some View {
        if monitor.status == .signedOut {
            message(monitor.signedOutReason ?? "Sign in to Bambu Lab to see your printers.") {
                Button("Sign In…", action: openSettings).buttonStyle(.borderedProminent)
            }
        } else if monitor.printers.isEmpty {
            switch monitor.status {
            case .connected: message("No printers are linked to this account. Printers in LAN Only mode don't appear here.")
            case .connecting: message("Connecting to Bambu Lab…")
            default: EmptyView()
            }
        } else if monitor.printers.count > 4 {
            ScrollView { cards }.frame(height: 520)
        } else {
            cards
        }
    }

    private var cards: some View {
        VStack(spacing: 0) {
            ForEach(Array(monitor.printers.enumerated()), id: \.element.id) { index, printer in
                if index > 0 { Divider() }
                PrinterCard(printer: printer, now: monitor.now, connected: monitor.status == .connected)
            }
        }
    }

    private func message(_ text: String, @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            action()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct PrinterCard: View {
    let printer: Printer
    let now: Date
    let connected: Bool

    private var report: PrinterReport { printer.report }
    private var link: Printer.Link { printer.link(now: now) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(printer.info.name).font(.headline).lineLimit(1)
                Spacer()
                Text(badge.text).font(.callout.weight(.medium)).foregroundStyle(badge.color)
            }
            switch link {
            case .live: live
            case .waiting: detail("Waiting for status")
            case .stale(let since): detail("No update since \(since.formatted(date: .omitted, time: .shortened))")
            case .offline: detail("Turned off or not connected to the internet")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .opacity(connected ? 1 : 0.5)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var live: some View {
        if report.state != .idle, let job = report.jobName {
            Text(job).lineLimit(1).truncationMode(.middle).help(job)
        }
        if report.state.isActive, let percent = report.percent {
            HStack(spacing: 8) {
                ProgressView(value: Double(percent), total: 100)
                    .tint(report.state == .paused ? .orange : .accentColor)
                Text("\(percent)%").monospacedDigit()
            }
        }
        if showsOperation {
            Text(report.operation).fontWeight(report.state.isActive ? .medium : .regular)
        }
        if let alert = report.alert {
            Label(alert, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
        }
        if report.state.isActive, let progress { detail(progress) }
        if let temperatures { detail(temperatures) }
    }

    /// Skips lines that would only repeat the badge, such as "Print failed" next to "Failed".
    private var showsOperation: Bool {
        switch report.state {
        case .finished, .failed, .cancelled: false
        case .idle: report.operation != "Ready"
        default: report.operation != badge.text
        }
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }

    private var progress: String? {
        var parts: [String] = []
        if let layer = report.layer, let total = report.totalLayers { parts.append("Layer \(layer)/\(total)") }
        if let finish = printer.finishDate {
            let sameDay = Calendar.current.isDate(finish, inSameDayAs: now)
            let time = sameDay ? finish.formatted(date: .omitted, time: .shortened)
                : finish.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            parts.append("Done around \(time)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var temperatures: String? {
        func show(_ t: Temperature) -> String { t.target > 0 ? "\(t.current)/\(t.target)°" : "\(t.current)°" }
        var parts: [String] = []
        switch report.nozzles.count {
        case 0: break
        case 2: parts.append("Nozzles L \(show(report.nozzles[1])), R \(show(report.nozzles[0]))")
        default: parts.append("Nozzle \(show(report.nozzles[0]))")
        }
        if let bed = report.bed { parts.append("Bed \(show(bed))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var badge: (text: String, color: Color) {
        switch link {
        case .waiting: return ("", .secondary)
        case .stale: return ("No update", .secondary)
        case .offline: return ("Offline", .secondary)
        case .live: break
        }
        return switch report.state {
        case .unknown: ("", .secondary)
        case .idle: ("Idle", .secondary)
        case .preparing: ("Preparing", .blue)
        case .printing: ("Printing", .blue)
        case .paused: ("Paused", .orange)
        case .finished: ("Finished", .green)
        case .failed: ("Failed", .red)
        case .cancelled: ("Cancelled", .secondary)
        }
    }
}
