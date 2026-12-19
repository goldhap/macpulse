# Manual fan control — helper implemented, install pending admin approval

**Status (2026-12-19): helper built and bundled; not yet installed.**
MacPulse v0.3.0 ships `MacPulseFanHelper`, a privileged launchd daemon.
It is installed only when the user clicks **Sensors & Fans → Install Fan
Helper… → Install Helper** and enters their admin password in macOS's own
dialog. Until then fans stay automatic and the UI says the helper is not
installed. No simulated control, ever.

## Architecture

- App: ad-hoc signed (`identifier com.prem.macpulse`, no Team ID).
- Helper: `Contents/Library/PrivilegedHelperTools/com.prem.macpulse.fanhelper`
  + `Contents/Library/LaunchDaemons/com.prem.macpulse.fanhelper.plist`
  in the app bundle. Install script (run as root via the system admin
  dialog, `osascript ... with administrator privileges`) copies them to
  `/Library/PrivilegedHelperTools/` and `/Library/LaunchDaemons/`
  (root:wheel, 755/644) and `launchctl bootstrap system`s the daemon.
  Uninstall reverses this the same way.
- Why not SMJobBless / SMAppService.daemon: both require a Developer ID /
  team-signed app and helper with matching team requirements. MacPulse is
  ad-hoc signed for personal use, so those registration paths are not
  available. The classic launchd daemon + admin-dialog install is the
  supported equivalent for this signing situation.
- Transport: XPC Mach service `com.prem.macpulse.fanhelper`
  (`NSXPCConnection` with `.privileged`). Protocol in
  `Sources/MacPulseCore/FanHelperProtocol.swift`: `getStatus`, `setFan`,
  `returnToAutomatic`, `heartbeat` — nothing else.
- Peer check: helper accepts only a validly signed peer whose code-signing
  identifier is `com.prem.macpulse`. Honest limit: ad-hoc signing has no
  Team ID to pin, so a local attacker who can already run code as this
  user could re-sign a binary with the same identifier and pass. The
  safety rules below are enforced in the helper regardless of who asks,
  which bounds the damage to clamped fan speeds with thermal refusal and
  watchdog restore. This is a personal-use tradeoff, documented, not
  hidden.

## Safety rules (enforced in the helper, unit-tested logic in MacPulseCore)

1. Requested RPM is clamped to the fan's own reported `[min, max]`
   (`F<n>Mn`/`F<n>Mx`); invalid ranges refuse control entirely.
2. Manual mode is refused when CPU temperature is unknown or ≥ 100 °C.
3. Explicit confirmation in the UI before enabling manual mode, plain
   language, obvious **Return to Automatic** while manual is active.
4. Restore automatic (`F<n>Md = 0`, verified by read-back) on: user
   request, app quit (best-effort immediate + watchdog), app crash/hang
   (heartbeat loss > 15 s or XPC disconnect), helper SIGTERM/SIGINT, and
   system sleep (stays automatic after wake; user re-enables explicitly).
   Honest limit: power loss / kernel panic cannot be handled by software;
   the SMC reverts to automatic on reboot, which is the backstop.
5. Every write is verified by reading mode/target back; success is never
   reported without verification. Failed verification restores automatic.
6. Helper logs changes (`/var/log/macpulse-fanhelper.log`) and does
   nothing besides fan status/set/automatic.

## Verification status

- Unit tests: 16 passed (incl. watchdog restore + peer identifier logic).
- Built universal, ad-hoc signed, launched on MacBookPro16,1 / macOS
  26.5.2; `--fan-helper-status` correctly reports not-installed before
  install.
- **Not yet verified live:** actual RPM change, return-to-automatic,
  quit/crash/sleep restore on hardware. That requires the one admin
  approval step below; the install dialog was triggered 2026-12-19 and
  timed out unanswered, so nothing was installed.

## The one step Prem must do

In MacPulse: **Sensors & Fans → Install Fan Helper… → Install Helper**,
then type the Mac admin password in the macOS dialog and click **OK**.
(Equivalent CLI: `dist/MacPulse.app/Contents/MacOS/MacPulse --install-fan-helper`.)

Then verification (Muse, via CLI, same XPC path as UI):
`--fan-helper-status`, `--fan-set 3200 0` (observe RPM converge via
`--dump-metrics`), kill the holding process (watchdog must restore
mode=0), `--fan-auto`. Only after RPM numbers confirm both directions
is manual control claimed working.
