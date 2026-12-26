import PrintBarCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let monitor: Monitor
    @AppStorage(Notifier.enabledKey) private var notifications = true
    @State private var notificationsDenied = false
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Bambu Lab account") {
                if let email = monitor.email {
                    LabeledContent(email) { Button("Sign Out") { monitor.signOut() } }
                } else {
                    SignInView(monitor: monitor)
                }
            }
            Section {
                Toggle("Notify when a print finishes, fails or pauses", isOn: $notifications)
                if notifications, notificationsDenied {
                    note("Notifications for PrintBar are turned off in System Settings.")
                }
                Toggle("Open at login", isOn: Binding(get: { openAtLogin }, set: setOpenAtLogin))
                if let loginError { note(loginError) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: monitor.email) {
            guard monitor.email != nil else { return }
            if notifications { _ = await Notifier.requestPermission() }
            notificationsDenied = await Notifier.isDenied()
        }
        .onChange(of: notifications) { _, on in
            guard on else { return }
            Task {
                _ = await Notifier.requestPermission()
                notificationsDenied = await Notifier.isDenied()
            }
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary) }

    private func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change this: \(error.localizedDescription)"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct SignInView: View {
    let monitor: Monitor
    @State private var email = ""
    @State private var code = ""
    @State private var codeSentTo: String?
    @State private var busy = false
    @State private var error: String?

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if let reason = monitor.signedOutReason, codeSentTo == nil { Text(reason) }
        if let codeSentTo {
            Text("Bambu Lab emailed a code to \(codeSentTo).")
            TextField("Code", text: $code).textContentType(.oneTimeCode).onSubmit(signIn)
            HStack {
                Button("Use Another Email") { self.codeSentTo = nil; code = ""; error = nil }
                Button("Send New Code", action: sendCode)
                Spacer()
                Button("Sign In", action: signIn).buttonStyle(.borderedProminent).disabled(trimmedCode.isEmpty)
            }
            .disabled(busy)
        } else {
            TextField("Email", text: $email).textContentType(.username).onSubmit(sendCode)
            HStack {
                Text("Bambu Lab will email you a code. No password needed.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Send Code", action: sendCode).buttonStyle(.borderedProminent)
                    .disabled(busy || !trimmedEmail.contains("@"))
            }
        }
        if let error { Text(error).foregroundStyle(.red) }
    }

    private func sendCode() {
        let address = codeSentTo ?? trimmedEmail
        guard address.contains("@") else { return }
        perform {
            try await monitor.sendCode(to: address)
            codeSentTo = address
            code = ""
        }
    }

    private func signIn() {
        guard let address = codeSentTo, !trimmedCode.isEmpty else { return }
        perform { try await monitor.signIn(email: address, code: trimmedCode) }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            do { try await work() } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
