# MacPulse

A native macOS system monitor: dashboard + menu bar, local-first, honest data.
Phase 1 of 3. Built for personal use on Prem's Mac (2019 16" Intel MacBook Pro,
macOS 26), deployment target macOS 14+, universal Intel + Apple Silicon.

## Phase 1 (this build)

- **Overview dashboard** — status header, alerts area, live cards with history
  sparklines (CPU, memory, battery, storage, network, top processes).
  Cards can be shown/hidden in Settings.
- **CPU** — total + per-core usage, load average, history, top processes.
- **Memory** — used/app/wired/compressed/cached, memory pressure level, swap,
  history, top processes. Cached files explained (not a problem).
- **Battery** — charge %, charging/AC state, time remaining/to full, cycle
  count, health (max vs design capacity). Clear unavailable state on desktops.
- **Storage** — all browsable volumes, free/used, internal vs external.
- **Network** — download/upload rates + history, active interfaces, local IPs.
  Never contacts an external service (no public-IP lookup).
- **Processes** — searchable, sortable by CPU/memory, confirmed quit (SIGTERM).
- **System** — model, CPU, cores, RAM, macOS version, uptime, copy summary.
- **Menu bar** — configurable readout (CPU / memory / network / battery),
  rich popover with charts, open dashboard, pause, quit. Works with the main
  window closed.
- **Settings** — refresh interval (1/2/5 s), pause, appearance
  (system/light/dark), launch at login, card/menu toggles, reset.
- **Onboarding** — brief first-run sheet, skippable.
- Light + dark mode, VoiceOver labels via native controls, Reduce Motion safe
  (no decorative animation).

Design budget: idle CPU < 1%, RAM < 100 MB (2 s sampling, slower data sampled
less often, history capped at 120 points/metric).

## Build & run (on the Mac)

Requirements: Xcode 15+ (developed against Xcode 26.5 / Swift 6.3).

```bash
cd ~/Developer/MacPulse   # or wherever you cloned it
./scripts/build.sh        # universal release build → dist/MacPulse.app (ad-hoc signed)
open dist/MacPulse.app
swift test                # unit tests (formatting, history, alert logic)
```

Or open `Package.swift` in Xcode and Run the `MacPulse` scheme.

Ad-hoc signing only — no Developer ID, no notarization. First launch of a
copied build may need right-click → Open. Launch-at-login uses
`SMAppService` and works with the bundled `.app`.

## How metrics are collected (accuracy notes)

| Metric | Source |
|---|---|
| CPU total/per-core | Mach `host_processor_info` tick deltas |
| Load average | `getloadavg` |
| Memory breakdown | `host_statistics64` (`HOST_VM_INFO64`); used = app + wired + compressed (Activity Monitor definition) |
| Memory pressure | `kern.memorystatus_vm_pressure_level` (1/2/4) |
| Swap | `vm.swapusage` |
| Battery | IOKit power sources + `AppleSmartBattery` registry (cycle count, capacities) |
| Storage | `FileManager` volume resource values (available-for-important-usage) |
| Network rates | `getifaddrs` interface byte counters, delta/dt |
| Processes | `libproc` (`proc_listallpids`, `proc_pidinfo`, `proc_name`); CPU % from task time deltas × mach timebase |
| System | `sysctl` (`hw.model`, `machdep.cpu.brand_string`), `ProcessInfo` |

Cross-check against Activity Monitor / `top` / `vm_stat` / `pmset -g batt` /
`df -h` / `netstat -ib`. Unavailable values render as "—" / "Unavailable",
never as zero or a guess. History gaps are not interpolated.

## Privacy & permissions

- Local-first. No analytics, accounts, cloud sync, or network calls at all.
- No administrator privileges for monitoring. No TCC prompts in Phase 1.
- Process quit sends SIGTERM only after confirmation; MacPulse never kills
  processes automatically, and cannot quit itself or PID ≤ 1 from the UI.

## Roadmap

- **Phase 2** — temperature sensors, fan RPM, GPU usage, SMART drive health.
  These have **no documented public API** on macOS; they require SMC/IOKit
  undocumented interfaces. They will be documented as such, capability-detected
  at runtime, and unknown sensors will not be labelled as specific components.
- **Phase 3** — manual fan control (privileged helper, explicit confirmation,
  return-to-automatic, restore on exit/sleep where possible; disabled if safe
  control can't be verified on the model), threshold alerts with notifications
  + deduplication, persistent history with retention, CSV/JSON export.

## Known limitations (Phase 1)

- No sensors/fans/GPU/SMART yet (Phase 2) — the UI says so instead of faking it.
- Disk read/write activity not shown (no reliable unprivileged API chosen yet).
- Per-process network usage not shown (needs reliable privileged accounting).
- Dashboard card reorder is show/hide only; drag-reorder is planned.
- History is in-memory (last ~4 minutes at 2 s); persistence is Phase 3.

## Verification (2026-12-19, MacBookPro16,1 Intel, macOS 26.5.2)

`MacPulse --dump-metrics` prints two collector samples 2 s apart as plain
text (no GUI) for cross-checking against system tools:

```bash
dist/MacPulse.app/Contents/MacOS/MacPulse --dump-metrics
top -l 2 -n 0; vm_stat; pmset -g batt; df -k /
```

Checked that day: CPU total and load average matched `top`; memory
used+ cached + free summed exactly to total RAM (Activity Monitor
definition: app + wired + compressed; `top` PhysMem counts cache
differently); battery %/charging/time-remaining matched `pmset`, cycle
count and health (max/design capacity) matched `ioreg AppleSmartBattery`;
volume total matched `df` exactly, free uses
`volumeAvailableCapacityForImportantUsage` (includes purgeable space, so
it reads slightly higher than `df` Available). Unit tests: 6 passed.
Idle cost: menu-bar-only ~0.2–0.5% CPU, ~55 MB footprint; window open
~2.2% CPU, ~63 MB footprint (RSS ~102 MB) on that Intel Mac.
