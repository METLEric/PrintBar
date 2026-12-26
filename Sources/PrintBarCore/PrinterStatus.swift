import Foundation

public enum PrintState: Equatable, Sendable {
    case unknown, idle, preparing, printing, paused, finished, failed, cancelled

    public var isActive: Bool { self == .preparing || self == .printing || self == .paused }
}

public struct Temperature: Equatable, Sendable {
    public var current: Int
    public var target: Int

    public init(current: Int, target: Int) {
        self.current = current
        self.target = target
    }

    /// Newer printers pack the target into the high word and the reading into the low word.
    init(packed: Int) {
        self.init(current: packed & 0xFFFF, target: (packed >> 16) & 0xFFFF)
    }
}

/// Everything a printer has told us, accumulated from full reports and partial updates.
public struct PrinterReport {
    private static let cancelledByUser = 0x0300_400C

    private var fields: [String: Any] = [:]
    private var wasCancelled = false

    public init() {}

    /// Applies one MQTT payload. Returns false if it was not a status report.
    @discardableResult
    public mutating func merge(message: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: message) as? [String: Any],
              let update = root["print"] as? [String: Any],
              update["command"] as? String == "push_status"
        else { return false }
        Self.merge(update, into: &fields)
        if text("gcode_state") != "FAILED" {
            wasCancelled = false
        } else if int("print_error") == Self.cancelledByUser {
            wasCancelled = true
        }
        return true
    }

    private static func merge(_ update: [String: Any], into base: inout [String: Any]) {
        for (key, value) in update {
            if let new = value as? [String: Any], var old = base[key] as? [String: Any] {
                merge(new, into: &old)
                base[key] = old
            } else {
                base[key] = value
            }
        }
    }

    // MARK: Derived status

    public var state: PrintState {
        switch text("gcode_state") {
        case "IDLE", "INIT": .idle
        case "PREPARE", "SLICING": .preparing
        case "RUNNING": .printing
        case "PAUSE": .paused
        case "FINISH": .finished
        case "FAILED": wasCancelled ? .cancelled : .failed
        default: .unknown
        }
    }

    public var operation: String {
        let stage = int("stg_cur").flatMap(Stage.init)
        switch state {
        case .unknown: return fields.isEmpty ? "Waiting for status" : "Status not recognized"
        case .idle: return stage?.text ?? "Ready"
        case .printing: return stage?.text ?? "Printing"
        case .paused: return stage?.text ?? "Waiting for you to resume"
        case .finished: return "Print finished"
        case .failed: return "Print failed"
        case .cancelled: return "Print cancelled"
        case .preparing:
            if let stage { return stage.text }
            if text("gcode_state") == "SLICING" { return "Slicing" }
            if let p = int("gcode_file_prepare_percent"), (1..<100).contains(p) {
                return "Downloading print file, \(p)%"
            }
            return "Getting ready"
        }
    }

    public var percent: Int? { int("mc_percent").map { min(max($0, 0), 100) } }
    public var remainingMinutes: Int? { int("mc_remaining_time").flatMap { $0 >= 0 ? $0 : nil } }
    public var layer: Int? { int("layer_num") }
    public var totalLayers: Int? { int("total_layer_num").flatMap { $0 > 0 ? $0 : nil } }

    public var jobName: String? {
        for key in ["subtask_name", "gcode_file"] {
            guard let raw = text(key), !raw.isEmpty else { continue }
            var name = (raw as NSString).lastPathComponent
            for suffix in [".gcode", ".3mf"] where name.lowercased().hasSuffix(suffix) {
                name.removeLast(suffix.count)
            }
            if !name.isEmpty { return name }
        }
        return nil
    }

    /// Right (or only) nozzle first.
    public var nozzles: [Temperature] {
        if let info = object("device", "extruder")?["info"] as? [[String: Any]] {
            let packed = info.compactMap { entry -> (Int, Temperature)? in
                guard let id = Self.int(entry["id"]), let t = Self.int(entry["temp"]) else { return nil }
                return (id, Temperature(packed: t))
            }
            if !packed.isEmpty { return packed.sorted { $0.0 < $1.0 }.map(\.1) }
        }
        return simpleTemperature("nozzle").map { [$0] } ?? []
    }

    public var bed: Temperature? {
        if let packed = Self.int(object("device", "bed", "info")?["temp"]) { return Temperature(packed: packed) }
        return simpleTemperature("bed")
    }

    /// An error or serious warning the printer is currently reporting.
    public var alert: String? {
        if let error = int("print_error"), error != 0, error != Self.cancelledByUser {
            return "Printer error " + Self.code([error])
        }
        for entry in fields["hms"] as? [[String: Any]] ?? [] {
            guard let attr = Self.int(entry["attr"]), let code = Self.int(entry["code"]) else { continue }
            // Severity 1 is fatal and 2 is serious; the rest is informational.
            if (1...2).contains(code >> 16) { return "Printer warning " + Self.code([attr, code]) }
        }
        return nil
    }

    // MARK: Field access. Printers disagree on whether numbers are strings.

    private func text(_ key: String) -> String? { fields[key] as? String }
    private func int(_ key: String) -> Int? { Self.int(fields[key]) }

    private static func int(_ value: Any?) -> Int? {
        if let n = value as? NSNumber {
            return Int(exactly: n.doubleValue.rounded())
        }
        return (value as? String).flatMap(Double.init).flatMap { Int(exactly: $0.rounded()) }
    }

    private func object(_ path: String...) -> [String: Any]? {
        path.reduce(fields as [String: Any]?) { $0?[$1] as? [String: Any] }
    }

    private func simpleTemperature(_ part: String) -> Temperature? {
        int(part + "_temper").map { Temperature(current: $0, target: int(part + "_target_temper") ?? 0) }
    }

    private static func code(_ words: [Int]) -> String {
        words.map { String(format: "%04X-%04X", ($0 >> 16) & 0xFFFF, $0 & 0xFFFF) }.joined(separator: "-")
    }
}

public func shortDuration(minutes: Int) -> String {
    switch minutes {
    case ..<1: "<1m"
    case ..<60: "\(minutes)m"
    case ..<1440: "\(minutes / 60)h \(minutes % 60)m"
    default: "\(minutes / 1440)d \(minutes % 1440 / 60)h"
    }
}
