import Foundation
import Network
import Observation

/// Owns the account, the live connection and the list of printers.
@MainActor @Observable
public final class Monitor {
    public enum Status: Equatable {
        case signedOut
        case connecting
        case connected
        case retrying(reason: String)
    }

    public private(set) var status: Status = .signedOut
    public private(set) var printers: [Printer] = []
    public private(set) var email: String?
    /// Why the account was signed out, when it wasn't the user's doing.
    public private(set) var signedOutReason: String?
    /// Advances every few seconds so that ages and countdowns stay honest.
    public private(set) var now = Date()

    @ObservationIgnored public var onEvent: ((Printer.Event, Printer) -> Void)?

    @ObservationIgnored private let api: CloudAPI
    @ObservationIgnored private let endpoint: MQTTEndpoint
    @ObservationIgnored private let store: CredentialStore
    @ObservationIgnored private var credentials: Credentials?
    @ObservationIgnored private var connection: MQTTConnection?
    @ObservationIgnored private var session: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var listFetched: Date?
    @ObservationIgnored private var path: NWPathMonitor?
    @ObservationIgnored private var hadNetwork = true

    public init(api: CloudAPI = CloudAPI(), endpoint: MQTTEndpoint = .bambu, store: CredentialStore = KeychainStore()) {
        self.api = api
        self.endpoint = endpoint
        self.store = store
    }

    public var summary: MenuBarSummary { MenuBarSummary(printers: printers, now: now) }

    public func start() {
        credentials = store.load()
        email = credentials?.email
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                self?.tick()
            }
        }
        let path = NWPathMonitor()
        path.pathUpdateHandler = { [weak self] update in
            let up = update.status == .satisfied
            Task { @MainActor in self?.networkChanged(up: up) }
        }
        path.start(queue: .main)
        self.path = path
        reconnect()
    }

    // MARK: Account

    public func sendCode(to email: String) async throws { try await api.sendCode(to: email) }

    public func signIn(email: String, code: String) async throws {
        let new = try await api.signIn(email: email, code: code)
        try store.save(new)
        credentials = new
        self.email = new.email
        signedOutReason = nil
        printers = []
        listFetched = nil
        reconnect()
    }

    public func signOut() { signOut(reason: nil) }

    private func signOut(reason: String?) {
        session?.cancel()
        connection?.close()
        connection = nil
        store.delete()
        credentials = nil
        email = nil
        printers = []
        listFetched = nil
        signedOutReason = reason
        status = .signedOut
    }

    // MARK: User actions

    /// The panel opened: failures have now been seen, and the printer list should be current.
    public func panelOpened() {
        now = Date()
        for i in printers.indices { printers[i].markFailureSeen() }
        if case .retrying = status { reconnect() } else { refreshListIfOlder(than: 60) }
    }

    /// Drops the current connection, if any, and starts again. Used after sleep and network changes.
    public func reconnect() {
        session?.cancel()
        connection?.close()
        connection = nil
        guard let credentials else {
            status = .signedOut
            return
        }
        status = .connecting
        session = Task { [weak self] in await self?.run(credentials) }
    }

    // MARK: Connection

    private func run(_ credentials: Credentials) async {
        var failures = 0
        while !Task.isCancelled {
            var minimumWait = 0.0
            var reason = "Can't reach Bambu's server."
            do {
                if listFetched.map({ Date().timeIntervalSince($0) > 60 }) ?? true {
                    try await fetchList(credentials)
                }
                let opened = Date()
                reason = await listen(credentials)
                if Date().timeIntervalSince(opened) > 60 { failures = 0 }
            } catch is CancellationError {
                return
            } catch CloudError.signInExpired {
                if !Task.isCancelled { signOut(reason: CloudError.signInExpired.localizedDescription) }
                return
            } catch {
                reason = error.localizedDescription
                if error as? CloudError == .busy || error as? CloudError == .blocked { minimumWait = 300 }
            }
            if Task.isCancelled { return }
            status = .retrying(reason: reason)
            let wait = max(minimumWait, min(pow(2, Double(failures)), 60)) * Double.random(in: 1...1.25)
            failures += 1
            try? await Task.sleep(for: .seconds(wait))
        }
    }

    /// Follows one connection until it ends, and returns why it did.
    private func listen(_ credentials: Credentials) async -> String {
        let connection = MQTTConnection(endpoint: endpoint, username: credentials.userID, password: credentials.token)
        self.connection = connection
        defer {
            connection.close()
            if self.connection === connection { self.connection = nil }
        }
        connection.open()
        var reason = "The connection closed."
        for await event in connection.events {
            if Task.isCancelled { break }
            switch event {
            case .connected:
                status = .connected
                watch(printers.map(\.id), on: connection)
            case .refused(let code):
                // 4 and 5 mean the token was not accepted. The next printer list request
                // decides whether the sign-in has really expired.
                if code == 4 || code == 5 { listFetched = nil }
            case .report(let serial, let payload):
                receive(serial, payload)
            case .closed(let why):
                reason = why
            }
        }
        return reason
    }

    private func watch(_ serials: [String], on connection: MQTTConnection) {
        connection.subscribe(to: serials)
        for i in printers.indices where serials.contains(printers[i].id) {
            connection.requestStatus(serial: printers[i].id)
            printers[i].noteStatusRequested(now: Date())
        }
    }

    private func receive(_ serial: String, _ payload: Data) {
        guard let i = printers.firstIndex(where: { $0.id == serial }) else { return }
        var printer = printers[i]
        let event = printer.receive(payload, now: Date())
        printers[i] = printer
        if let event { onEvent?(event, printer) }
    }

    // MARK: Printer list

    private func fetchList(_ credentials: Credentials) async throws {
        listFetched = Date()
        do {
            let list = try await api.printers(credentials)
            // The account may have changed while the request was in flight.
            guard !Task.isCancelled, self.credentials == credentials else { throw CancellationError() }
            let known = Set(printers.map(\.id))
            printers = list.map { info in
                guard var printer = printers.first(where: { $0.id == info.serial }) else { return Printer(info: info) }
                printer.update(info: info, now: Date())
                return printer
            }
            let added = list.map(\.serial).filter { !known.contains($0) }
            if status == .connected, let connection, !added.isEmpty { watch(added, on: connection) }
        } catch {
            if !(error is CancellationError) { listFetched = nil }
            throw error
        }
    }

    private func refreshListIfOlder(than age: TimeInterval) {
        guard status == .connected, let credentials,
              listFetched.map({ Date().timeIntervalSince($0) > age }) ?? true else { return }
        listFetched = Date()
        Task {
            do { try await fetchList(credentials) } catch CloudError.signInExpired {
                if self.credentials == credentials { signOut(reason: CloudError.signInExpired.localizedDescription) }
            } catch {
                guard self.credentials == credentials else { return }
                listFetched = Date() // Leave it for the next scheduled refresh.
            }
        }
    }

    private func tick() {
        now = Date()
        guard status == .connected, let connection else { return }
        for i in printers.indices where printers[i].shouldRequestStatus(now: now) {
            connection.requestStatus(serial: printers[i].id)
        }
        refreshListIfOlder(than: 600)
    }

    private func networkChanged(up: Bool) {
        defer { hadNetwork = up }
        if up, !hadNetwork { reconnect() }
    }
}
