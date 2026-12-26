# PrintBar Implementation Plan

> Executed natively in one session with superpowers:executing-plans conventions.

**Goal:** A macOS menu bar app showing live status of every printer on a Bambu account.

**Architecture:** `PrintBarCore` (testable library: cloud API, MQTT, status model)
and `PrintBar` (SwiftUI app). One MQTT/TLS connection carries all printers.

**Tech Stack:** Swift, SwiftUI, Network, Security, UserNotifications, ServiceManagement.

**Spec:** `docs/superpowers/specs/2026-12-22-bambu-menu-bar-design.md`

## Global Constraints
- macOS 15+, no third-party packages.
- Publish only `{"pushing":{"sequence_id":"0","command":"pushall"}}`.
- Identify as `PrintBar/1.0`; never as a Bambu, Orca or Home Assistant client.
- No passwords. Token in Keychain only, never logged.
- Endpoint overrides exist only in debug builds and only for 127.0.0.1.

## Review Focus
1. Partial updates (P1/A1 send only changed fields) keep earlier values.
2. Silent or offline printer: old progress is never shown as live.
3. Launching while a print is already finished or failed sends no notification.
4. User-cancelled print reads "Cancelled", not "Failed".
5. MQTT packets split or joined across network reads parse correctly.

## Tasks
1. **Status model** (`PrinterStatus.swift`, `Operation.swift`): deep-merge reports,
   derive state, operation text, temperatures (including dual nozzle), alerts.
   Tests: focus 1 and 4, every state, packed temperatures.
2. **MQTT** (`MQTTCodec.swift`, `MQTTConnection.swift`): 3.1.1 encode and
   incremental decode, keepalive, close reporting. Tests: focus 5, exact bytes.
3. **Cloud API** (`CloudAPI.swift`, `Keychain.swift`): request code, sign in,
   account id, printer list, error mapping. Tests: stubbed URL protocol.
4. **Monitor** (`Monitor.swift`): reconnect backoff, wake and network changes,
   freshness, notifications on transitions. Tests: focus 2 and 3.
5. **App** (`Sources/PrintBar`): menu bar label, panel, settings window.
6. **Simulator and packaging** (`Tools/fake_cloud.py`, `build.sh`): end-to-end run
   covering sign-in, live updates, dropped connection, expired login; signed `.app`.
