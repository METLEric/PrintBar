# PrintBar

A macOS menu bar app that shows what your Bambu Lab printers are doing, through
Bambu's cloud. It only reads status; it cannot control a printer. Not affiliated
with Bambu Lab.

- Build: `./build.sh` (needs Xcode, macOS 15 or later) creates `PrintBar.app`.
- Test: `swift test`
- Try it without a printer: run `python3 Tools/fake_cloud.py`, build with
  `CONFIG=debug APP=/tmp/PrintBar.app ./build.sh`, then
  `open --env PRINTBAR_SIM_PORT=18900 /tmp/PrintBar.app`. The sign-in code is 123456.

Limits: printers in LAN Only mode, accounts in mainland China, and accounts that
insist on an authenticator app code are not supported. Bambu has no official public
interface for this, so a change on their side can break the app.
