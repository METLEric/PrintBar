import Foundation

/// A printer on the account, with its latest report and how far that report can be trusted.
public struct Printer: Identifiable {
    public enum Link: Equatable { case waiting, live, stale(since: Date), offline }
    public enum Event: Equatable, Sendable { case finished, failed, paused }

    public private(set) var info: PrinterInfo
    public private(set) var report = PrinterReport()
    public private(set) var lastUpdate: Date?
    private var lastRequest: Date?
    private var failureSeen = false

    public var id: String { info.serial }

    public init(info: PrinterInfo) { self.info = info }

    /// Active prints report every few seconds. Idle printers can be quiet for minutes.
    private var silenceLimit: TimeInterval { report.state.isActive ? 180 : 600 }

    public func link(now: Date) -> Link {
        if !info.online { return .offline }
        guard let lastUpdate else { return .waiting }
        return now.timeIntervalSince(lastUpdate) > silenceLimit ? .stale(since: lastUpdate) : .live
    }

    public func needsAttention(now: Date) -> Bool {
        guard link(now: now) == .live else { return false }
        switch report.state {
        case .paused: return true
        case .failed: return !failureSeen
        case .printing, .preparing: return report.alert != nil
        default: return false
        }
    }

    public var finishDate: Date? {
        guard report.state == .printing || report.state == .preparing,
              let minutes = report.remainingMinutes, minutes > 0 else { return nil }
        return lastUpdate?.addingTimeInterval(Double(minutes) * 60)
    }

    public mutating func markFailureSeen() { if report.state == .failed { failureSeen = true } }

    mutating func update(info new: PrinterInfo, now: Date) {
        info = new
        // A report that just arrived beats a list that says the printer is off.
        if let lastUpdate, now.timeIntervalSince(lastUpdate) < 60 { info.online = true }
    }

    /// Applies a report and returns what the user should be told about, if anything.
    mutating func receive(_ payload: Data, now: Date) -> Event? {
        let before = report.state
        let isFirst = lastUpdate == nil
        guard report.merge(message: payload) else { return nil }
        lastUpdate = now
        info.online = true
        let after = report.state
        guard before != after else { return nil }
        if after != .failed { failureSeen = false }
        // Whatever was already true when the app started is not news.
        if isFirst || !before.isActive { return nil }
        switch after {
        case .finished: return .finished
        case .failed: return .failed
        case .paused: return .paused
        default: return nil
        }
    }

    /// Whether to ask a quiet printer for a full report. At most once every five minutes.
    mutating func shouldRequestStatus(now: Date) -> Bool {
        guard info.online else { return false }
        let quiet = lastUpdate.map { now.timeIntervalSince($0) } ?? .infinity
        guard quiet > silenceLimit / 2,
              lastRequest.map({ now.timeIntervalSince($0) >= 300 }) ?? true else { return false }
        lastRequest = now
        return true
    }

    mutating func noteStatusRequested(now: Date) { lastRequest = now }
}

/// What the menu bar shows: the live print that will finish first, and whether anything needs attention.
public struct MenuBarSummary: Equatable {
    public var text: String?
    public var needsAttention: Bool

    public init(printers: [Printer], now: Date) {
        let live = printers.filter { $0.link(now: now) == .live }
        needsAttention = live.contains { $0.needsAttention(now: now) }
        let running = live.filter { $0.report.state == .printing || $0.report.state == .preparing }
        let next = running.min { ($0.finishDate ?? .distantFuture) < ($1.finishDate ?? .distantFuture) }
        text = next.map { printer in
            let percent = "\(printer.report.percent ?? 0)%"
            guard let finish = printer.finishDate else { return percent }
            let minutes = Int((finish.timeIntervalSince(now) / 60).rounded())
            return "\(percent) · \(shortDuration(minutes: max(minutes, 0)))"
        }
    }
}
