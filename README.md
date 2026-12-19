<p align="center">
  <img src="assets/banner.svg" alt="MacPulse — a native macOS system monitor" width="100%">
</p>

<p align="center">
  <strong>A native macOS system monitor with a dashboard, a menu bar, and honest data.</strong><br>
  CPU · memory · GPU · temperatures · fans · storage · network · battery · processes — from one place.
</p>

<p align="center">
  <img alt="Platform: macOS 14+" src="https://img.shields.io/badge/platform-macOS%2014%2B-blue">
  <img alt="Swift / SwiftUI" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-orange">
  <img alt="Universal: Intel + Apple Silicon" src="https://img.shields.io/badge/universal-Intel%20%2B%20Apple%20Silicon-lightgrey">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-green">
  <img alt="Privacy: local-first, no tracking" src="https://img.shields.io/badge/privacy-local--first%2C%20no%20tracking-brightgreen">
</p>

MacPulse is a Swift/SwiftUI app that shows what your Mac is actually doing —
and says **"Unavailable"** instead of guessing when macOS won't tell it.
No accounts, no analytics, no cloud, no network calls. Everything is read
locally and stays on your Mac.

## 📸 Screenshots

| Overview (compact) | CPU |
|---|---|
| ![Overview dashboard](docs/screenshots/overview.png) | ![CPU detail](docs/screenshots/cpu.png) |

| Fans & fan control | Sensors (dark) |
|---|---|
| ![Fans tab with fan control](docs/screenshots/fans.png) | ![Temperature sensors](docs/screenshots/sensors.png) |

| Processes | Overview (dark) |
|---|---|
| ![Processes table](docs/screenshots/processes.png) | ![Overview in dark mode](docs/screenshots/overview-dark.png) |

> Screenshots are rendered by the app itself (`MacPulse --snapshot <dir>`
> renders every tab, light + dark) — see
> [docs/screenshots](docs/screenshots/README.md) to regenerate them.

## ✨ Features

- **Overview dashboard** — health status at a glance, live cards with
  sparklines, Comfortable or Compact density, cards you can show/hide and
  reorder. Missing/stale/paused data is labelled as such — never "Normal".
- **CPU** — total + per-core usage, load average, big hoverable history
  chart (Now / Average / Peak, drag or arrow-key inspection with
  timestamps), top processes.
- **Memory** — used / app / wired / compressed / cached breakdown,
  memory pressure, swap, history. Cached files are explained, not alarmed.
- **GPU** — per-accelerator utilization where the driver reports it
  (Intel integrated and Apple Silicon do; some AMD drivers don't — then
  MacPulse says so instead of inventing a number).
- **Sensors** — SMC temperatures (CPU, GPU, battery, memory, Wi-Fi, PCH,
  palm rest, airflow…) in a colour-scaled tile grid, with history and
  °C/°F. Implausible or absent readings are hidden, never invented.
- **Fans** — live RPM gauges, fan history, and optional **manual fan
  control** with Quiet / Balanced / Performance / Max presets, per-fan
  sliders, a temperature-aware suggestion, and a prominent
  **Return to Automatic**. See [Fan control & safety](#-fan-control--safety).
- **Storage** — all volumes, free/used, disk read/write activity, and
  SMART health where the drive exposes it (status, temperature, NVMe wear,
  power-on hours, media errors).
- **Network** — download/upload rates + history, per-interface detail.
  VPN traffic is shown per-interface but excluded from the total, so
  nothing is double-counted. No public-IP lookup, ever.
- **Battery** — charge, charging state, time remaining/to full, cycle
  count, health vs design capacity. Clear unavailable state on desktops.
- **Processes** — searchable, sortable by CPU/memory, resizable columns,
  app icons, hover for full names, row detail (PID, threads, start time),
  and a confirmed, identity-verified Quit.
- **Alerts & history** — configurable thresholds (sustained CPU,
  temperature, memory pressure, low storage/battery, SMART), local history
  up to 7 days, CSV/JSON export (metric values only — no process names,
  hostnames, IPs or serials).
- **Menu bar** — configurable readout (CPU, memory, temperature, fan RPM,
  GPU, network, battery) with a rich popover. Works with the window closed.
- **Native feel** — light/dark, VoiceOver labels, keyboard-focusable
  charts, Reduce Motion and Increase Contrast respected, launch at login,
  refresh interval 1/2/5 s, pause monitoring any time.
- **Lightweight** — sampling runs off the main actor; the UI re-renders
  only what changed. Measured on a 2019 16″ Intel MacBook Pro: Overview
  ≈2.2–2.7% of one core at 2 s refresh.

## 🚀 Install

MacPulse is distributed as source (ad-hoc signed, not notarized), so you
build it yourself — it takes about a minute.

### Requirements

- macOS 14 (Sonoma) or later — Intel or Apple Silicon
- Xcode 15+ (developed against Xcode 26 / Swift 6.3)
- Python 3 with Pillow for generating icons on the first build

### Build & run

The first build generates the app and menu bar icons. Install Pillow in a
virtual environment inside the checkout so your system Python stays unchanged.

```bash
git clone https://github.com/goldhap/macpulse.git
cd macpulse
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install Pillow
./scripts/build.sh        # universal release build → dist/MacPulse.app
open dist/MacPulse.app
```

That's it. First launch shows a brief, skippable onboarding sheet.
Monitoring needs **no administrator privileges and no permission prompts**.

> **Gatekeeper note:** the app is ad-hoc signed (no Developer ID), which is
> fine for a build you made yourself. If you copy the built `.app` to
> another Mac, first launch may need right-click → **Open**.

### Run the tests

```bash
swift test                # 36 unit tests: formatting, history, alerts,
                          # network counters, fan-control validation, …
```

### Handy CLI modes

```bash
# Print two metric samples as plain text (cross-check vs top/vm_stat/pmset)
dist/MacPulse.app/Contents/MacOS/MacPulse --dump-metrics

# Render every tab to PNGs (light + dark) — used for the screenshots above
dist/MacPulse.app/Contents/MacOS/MacPulse --snapshot /tmp/macpulse-shots
```

## 🌀 Fan control & safety

Reading fan speeds needs no privileges. **Changing** them does: macOS
rejects unprivileged SMC writes, so MacPulse ships a small privileged
helper daemon (`MacPulseFanHelper`) that is installed **only** when you
click **Fans → Install Fan Helper…** and approve macOS's own admin dialog.
MacPulse never sees your password.

Safety is enforced **inside the helper**, regardless of who asks:

- Requested RPM is clamped to each fan's own reported min/max.
- Manual mode is refused when CPU temperature is unknown or ≥ 100 °C.
- Nothing changes until you press **Apply** and confirm the exact targets.
- Every write is verified by reading mode/target back; a failed
  verification restores automatic control.
- Automatic control is designed to return on app quit, crash/hang
  (heartbeat loss), helper termination, and sleep. (Sleep recovery is
  implemented but has not been physically verified on hardware — the app
  says so in its own UI too.)
- The helper does nothing besides fan status/set/automatic, accepts
  commands only from MacPulse, and can be removed any time from
  **Fans → Uninstall helper**.

Full architecture, the ad-hoc-signing peer-check tradeoff, and honest
limits: **[docs/FAN-CONTROL.md](docs/FAN-CONTROL.md)**.

## 🔒 Privacy

- **Local-first.** No analytics, accounts, cloud sync, ads, or network
  calls of any kind.
- History is a local JSON file
  (`~/Library/Application Support/MacPulse/history.json`) you can clear
  in Settings. Exports contain timestamps + metric values only.
- Process Quit sends SIGTERM only after your confirmation, verifies the
  process identity first (PID-reuse guard), and can never quit MacPulse
  itself or system processes from the UI.
- Notification permission is requested only when your first alert fires
  or from Settings → Alerts — never at launch.

## 🔍 How the numbers are collected

Accuracy matters more than feature count. Unavailable values render as
"Unavailable", never as zero or a guess, and history gaps stay gaps.

| Metric | Source |
|---|---|
| CPU total / per-core | Mach `host_processor_info` tick deltas |
| Load average | `getloadavg` |
| Memory breakdown | `host_statistics64`; used = app + wired + compressed (Activity Monitor definition) |
| Memory pressure | `kern.memorystatus_vm_pressure_level` |
| Battery | IOKit power sources + `AppleSmartBattery` registry |
| Storage | `FileManager` volume values (available-for-important-usage) |
| Network rates | `getifaddrs` byte counters, per-interface delta/dt with reset/wrap handling |
| Processes | `libproc`; CPU % from task-time deltas |
| Temperatures / fans | AppleSMC user client (undocumented — capability-detected at runtime) |
| GPU | `IOAccelerator` performance statistics (undocumented) |
| SMART | `diskutil info -plist` (every field optional, treated as such) |

Cross-check any number against Activity Monitor, `top`, `vm_stat`,
`pmset -g batt`, `df -h`, or `netstat -ib` — or run `--dump-metrics`.

## 🛠 Troubleshooting

- **"MacPulse can't be opened" / unidentified developer** — you copied a
  build from another Mac. Right-click the app → **Open** → **Open**, or
  rebuild from source on this Mac.
- **Build fails on the app icon** — from the repo root, run
  `source .venv/bin/activate`, then `python3 -m pip install Pillow` and
  `./scripts/build.sh`. If you skipped the setup above, create the environment
  first with `python3 -m venv .venv`.
- **GPU shows "Unavailable"** — your GPU driver doesn't report
  utilization (true for the AMD discrete GPU in the 2019 16″ MacBook Pro).
  That's the driver, not a bug; MacPulse won't invent a number.
- **No battery / SMART / sensor values** — desktops have no battery, many
  external drives expose no SMART data, and SMC sensor sets vary by model.
  Absent hardware shows as unavailable, by design.
- **Fan control says helper not installed** — that's the default. Install
  it from **Fans → Install Fan Helper…** if you want manual control;
  monitoring works fully without it.
- **Fans stuck in manual?** — press **Return to Automatic** in the Fans
  tab, or quit MacPulse: the helper's watchdog restores automatic control
  on disconnect/heartbeat loss. Rebooting also resets the SMC to automatic.
- **Numbers differ from Activity Monitor** — check the definitions above
  (e.g. memory "used", storage "available" includes purgeable space).
  `--dump-metrics` prints the raw collector values for comparison.

## ⚠️ Known limitations

- AMD discrete GPU utilization is unavailable where the driver doesn't
  report it.
- Per-process network usage is not shown (needs privileged accounting).
- SMART detail depends on the drive; external drives often expose none.
- Sensor labels follow conventional SMC key naming; Apple doesn't
  document them, so exact component attribution is best-effort.
- Ad-hoc signed, not notarized; no App Store / Developer ID distribution.
- Sleep/wake fan-recovery and notification delivery are implemented but
  not yet physically verified on hardware.

## 🤝 Contributing

Issues and pull requests are welcome — see
[CONTRIBUTING.md](CONTRIBUTING.md). The short version: keep data honest
(unavailable ≠ zero), keep the app light, and run `swift test` before
opening a PR.

## 📄 License

[MIT](LICENSE) — do what you like, no warranty. Fan control touches real
hardware: the safety rules above are enforced in the helper, but you run
manual fan speeds at your own risk.

---

<p align="center">
  Built with SwiftUI · Local-first · Honest data<br>
  <sub>MacPulse v0.7.4 · macOS 14+ · Intel + Apple Silicon</sub>
</p>
