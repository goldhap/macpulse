# Manual fan control — status and design

**Status: disabled.** MacPulse reads fan RPM/min/max/mode but cannot change
fan speeds, and the UI says so plainly. This is deliberate.

## Why

- There is no documented public API for fan control on macOS. It requires
  writing SMC keys (`F<n>Md` mode, `F<n>Tg` target) through the undocumented
  AppleSMC user client.
- Verified on Prem's Mac (MacBookPro16,1, macOS 26.5.2, 2026-12-19): an
  unprivileged SMC write — even a harmless `F0Md = 0` (already automatic) —
  is rejected. Reads work unprivileged; writes need root.
- Therefore manual control needs a **privileged helper daemon** running as
  root, installed with the user's admin approval (e.g. `SMAppService.daemon`
  + launchd plist, or a classic `SMJobBless` helper). MacPulse will never
  ask for an admin password in chat, and no helper is bundled or installed
  yet. Installing one is Prem's explicit step, in person, on the Mac.

## Safety rules any future helper must enforce

Implemented and unit-tested now in `MacPulseCore.FanControlLogic`:

1. Requested RPM is clamped to the fan's own reported `[min, max]`
   (`F<n>Mn`/`F<n>Mx`); invalid ranges refuse control entirely.
2. Manual mode is refused when CPU temperature is unknown or ≥ 100 °C —
   automatic thermal protection is never undermined.
3. Explicit confirmation before enabling manual mode, with plain-language
   explanation, and an obvious "Return to automatic" action.
4. Restore automatic (`F<n>Md = 0`) on: manual mode disabled, app quit,
   helper exit/crash (watchdog), and sleep; re-check after wake.
   Honest limit: if the whole machine loses power or the kernel panics,
   no software can guarantee restoration — the SMC itself reverts to
   automatic on reboot, which is the backstop.
5. Every write is verified by reading the fan back; success is never
   reported without verification. No simulated control.
6. Helper accepts commands only from the MacPulse app (code-signing
   requirement / XPC peer check), logs changes, and does nothing else.

## To enable in future (Prem's steps, then verification)

1. Prem approves installing the helper and enters his admin password in the
   system prompt on the Mac.
2. Muse verifies on this exact Mac: set a target within range, read back
   RPM converging, return to automatic, quit app while manual (must restore),
   sleep/wake while manual (must restore or safely re-apply), helper kill
   (watchdog must restore).
3. Only after all of that passes does the UI enable the control.
