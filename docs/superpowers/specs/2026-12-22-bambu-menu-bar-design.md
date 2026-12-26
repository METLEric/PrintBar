# Bambu menu bar monitor: design

**Status:** approach and design approved in conversation, 2026-12-22.

## Intent
See what every Bambu Lab printer is doing, from any network, without opening
Bambu Studio or a phone.

## Goals
- Menu bar: progress and time left of the print finishing soonest; warning icon
  when any printer needs attention.
- Panel: one card per printer with state, job name, progress, current operation
  in plain words, layer, finish time, nozzle and bed temperatures.
- Notifications when a print finishes, fails or pauses.
- Reconnect after sleep or network loss. Never present old numbers as live.
- Sign in with email and emailed code; printers appear automatically.
- Open at login, optional.

## Non-goals
Printer control, camera view, a direct local connection, LAN Only printers.

## Anti-goals
- Affecting a print in any way.
- Impersonating an official Bambu client, or polling the cloud heavily.
- Storing a password. The token lives only in the Keychain.

## Approaches considered
1. **Bambu cloud (picked).** Works anywhere with no home setup. Unofficial
   interface that may change; login expires.
2. **VPN plus direct connection.** Independent of the cloud, but needs a VPN and
   per-printer setup.
3. **Both.** Survives cloud outages at the cost of a second connection. Deferred.

## Builder's calls
- Native Swift/SwiftUI, no third-party libraries, Swift package plus a script
  that assembles the .app.
- One persistent MQTT-over-TLS connection. The only message published is the
  request for a full status report, sent on connect or manual refresh.
- Tested against a simulated cloud on localhost; real sign-in is the user's check.
