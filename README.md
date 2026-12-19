# MacPulse

A native macOS system monitor: dashboard + menu bar, local-first, honest data.
Phases 1–3 + fan-control helper (install pending admin approval, see below). Built for personal use on Prem's Mac (2019 16" Intel MacBook Pro,
macOS 26), deployment target macOS 14+, universal Intel + Apple Silicon.

## Phase 1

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

## Individual tabs (v0.5.0)

Every section redesigned to one premium pattern: gradient hero header with
giant live value + health pill + chips, stat-tile grid, big hoverable chart
(now/average/peak, axis labels, drag crosshair; long ranges downsampled),
then polished detail lists. CPU: per-core tile grid. Memory: stacked
breakdown bar. GPU/storage/battery/fans: ring gauges. Sensors: colour-scaled
temperature tile grid (green cool → red ≥90 °C). Network: addressed
interfaces only, inactive collapsed. Processes: summary hero + load bars in
the table. Alerts & History: pill range picker, three history charts,
export card. System: spec tiles + hardware-access notes. Settings: custom
icon tab bar + card sections with pill pickers and custom switches.
`--snapshot <dir>` now renders **every tab, light + dark** (26 PNGs) for
visual verification over SSH.

## UI & icon (v0.4.0)

Premium native design system: per-metric accent colours, icon chips, health
pills, smooth gradient charts, grouped sidebar with live values, hero status
header, redesigned menu-bar popover. App icon: pulse waveform in a monitor
on a blue→teal squircle (`Resources/AppIcon.iconset`, regenerate with
`python3 scripts/make-icon.py`; build.sh runs `iconutil` to make the .icns).
Menu bar shows a template pulse icon. `--snapshot <dir>` renders key screens
to PNG via ImageRenderer (visual verification over SSH).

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

## Phase 2 (sensors, fans, GPU, SMART)

- **Sensors** — SMC temperatures (CPU proximity/PECI/diode, per-core,
  GPU, battery, memory, Wi-Fi, PCH, heatpipe, palm rest, airflow) with
  history. °C/°F setting. Implausible or absent readings are hidden, never
  invented; unknown keys are not labelled.
- **Fans** — fan RPM/min/max/target/mode gauges, fan history, and the
  fan-control card (Automatic/Manual, presets, per-fan sliders).
- **GPU** — per-accelerator utilization where the driver reports it (Intel
  integrated + Apple Silicon do; the AMD Navi14 driver on MacBookPro16,1 does
  not, and the UI says "unavailable" instead of guessing), video/system
  memory in use, history.
- **Storage** — disk read/write activity (all block devices), SMART status,
  drive temperature, NVMe wear (percentage used), available spare,
  power-on hours, media errors (via `diskutil`, checked every ~5 min).

These have **no documented public API** on macOS. Sources: AppleSMC user
client (undocumented 80-byte struct, read-only), `IOAccelerator`
`PerformanceStatistics` (undocumented), `IOBlockStorageDriver` statistics,
and `/usr/sbin/diskutil info -plist` (`SMARTDeviceSpecificKeysMayVaryNotGuaranteed`
— the name is the warning; every field is optional). All capability-detected
at runtime.

## Phase 3 (alerts, history, export) + fan helper

- **Alerts** — configurable thresholds (sustained CPU, temperature, memory
  pressure critical, low storage, low battery, SMART warning), each fires
  once when its condition starts, 30-minute cooldown, alert history kept
  in-app. Notification permission is requested only when the first alert
  fires or from Settings → Alerts, never at launch.
- **History** — timestamped samples stored locally
  (`~/Library/Application Support/MacPulse/history.json`), retention
  1h/6h/24h/7d, chart ranges 15m–24h, clear with confirmation. Gaps are
  gaps — never interpolated, never zero.
- **Export** — CSV/JSON of the selected range via save panel. Contains only
  timestamps + metric values; no process names, hostnames, IPs, or serials.
  Missing values export as empty/null, not 0.
- **Dashboard/menu bar** — cards and menu items can be shown/hidden and
  reordered (Settings, up/down controls, persisted). Menu bar adds CPU
  temperature, fan RPM, GPU %; unavailable metrics are omitted.
- **Manual fan control: helper built (v0.3.0), install pending admin
  approval.** Unprivileged SMC writes are rejected on this Mac (verified
  2026-12-19), so `MacPulseFanHelper` runs as a launchd root daemon over
  XPC, installed only via Fans → Install Fan Helper + the macOS
  admin dialog. Helper enforces clamp to fan min/max, refusal at
  unknown/≥100 °C, verified writes, and designed automatic restore on
  disconnect/heartbeat loss/sleep (sleep recovery not physically verified). SMJobBless/SMAppService need team
  signing (app is ad-hoc) — rationale and honest limits in
  `docs/FAN-CONTROL.md`. Live RPM verification pending the install step;
  no simulated control.

## Known limitations

- AMD discrete GPU utilization unavailable (driver doesn't report it).
- Per-process network usage not shown (needs reliable privileged accounting).
- SMART detail depends on the drive; external drives often expose none.
- Sensor labels follow conventional SMC key naming; Apple does not document
  them, so treat exact component attribution as best-effort.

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

## Verification (Phase 2/3, 2026-12-19, same Mac)

`--dump-metrics` now also prints sensors/fans/GPU/SMART. Checked that day:
26 sensors (CPU proximity 61.6 °C, hottest TC0F 76.3 °C under build load,
battery sensors ~32.8 °C vs AppleSmartBattery 30.7 °C), 2 fans
(1827/1703 RPM, min 1836/1700, max 5616/5200, mode 0 = automatic),
Intel GPU utilization 19% (matches `ioreg` Device Utilization %),
AMD GPU utilization honestly nil, SMART Verified / 33.9 °C / 1% used /
100% spare / 1394 power-on hours / 0 media errors (matches `diskutil`).
Bogus TC0T (~0.9 °C) is filtered out. Unit tests: 14 passed (alert
dedupe/cooldown/sustain, history retention, export missing-values,
fan-control validation, ordering, sensor sanity, config round-trip).
Settings persistence verified across relaunch (menu temp/Fahrenheit/card
order written, app relaunched, values read back, then restored).
Process-quit SIGTERM flow verified on MacPulse's own spawned `sleep`
process only. History file written and reloaded. Idle: ~0.4% CPU by `ps`
shortly after launch, ~52 MB footprint / ~72 MB RSS with window open.
Screenshot still blocked over SSH (`screencapture`: "could not create
image from display") — visual UI inspection, menu-bar popover interaction,
dark-mode eyeball check, onboarding click-through, and sleep/wake remain
untested; dark mode uses only semantic system colors by construction.


## v0.5.1 fixes (2026-12-19)

- **CPU cost**: sampling moved off the main actor into a background
  `SamplingEngine` actor; SMC key-info cached (halves SMC calls per
  tick); fan min/max read once; history recorded every ~10 s with
  amortized pruning and background JSON save; top-process lists and
  Processes/Alerts rows cached instead of re-sorting per render;
  overlapping ticks skipped. Before (v0.5.0, 30 s averages, % of one
  core, refresh 2 s): Processes 7.83%, Overview 5.70%, menu-bar-only
  3.83%, paused 0.67%. After (same method/conditions, ~770 system
  processes, load ~3.4): Processes 6.47%, Overview 5.43% (earlier
  runs 3.50-5.10% - window-open cost is now dominated by SwiftUI/
  CoreAnimation re-rendering every tick, not sampling), menu-bar-only
  1.50%, paused 0.03%. RSS dropped from ~186-190 MB to ~106-125 MB.
- **Network counters**: tracked per interface; add/remove/reset/wrap
  re-baseline safely and report unavailable instead of a wrapping
  spike; first sample is unavailable, not zero. The aggregate counts
  addressed physical interfaces (en* with IPv4) only — VPN (utun),
  bridge and AWDL bytes are shown per-interface but excluded from the
  total so traffic is not double-counted.
- **Unavailable ≠ normal**: memory pressure that cannot be read shows
  "Unavailable"; the overview header distinguishes normal /
  needs-attention / not-enough-data / paused / stale.
- **Process quit**: identity-verified via process start time (PID-reuse
  guard), `kill()` result and errno checked, failures shown in an alert.
- **UI**: wider sidebar (labels no longer truncate) with tooltips and
  accessibility labels; compact Processes header so the table gets the
  space; one shared fan-helper status line in Fans, System
  and Settings.
- **Concurrency**: strict-concurrency build is warning-free (SMART and
  notification flows restructured, `Sendable` conformances added, fan
  helper globals annotated). 26 unit tests.

## v0.6.0 fan control UX (2026-12-19)

Fans-tab fan control redesigned: clear Automatic/Manual mode
selector (choosing Manual only reveals controls — nothing changes until
Apply + confirmation), Quiet/Balanced/Performance/Max presets (fractions
of each fan's own reported range), temperature-aware suggestion with
one-tap use, per-fan sliders showing live RPM, target, % of range and
delta vs now, Apply-to-all-fans with a confirmation listing every
target, and a prominent Return to Automatic whenever manual mode is
active. Helper status banner shows the real mode at a glance. Safety
unchanged: helper clamps to min/max, refuses manual at unknown/≥100 °C,
watchdog is designed to restore automatic on disconnect/heartbeat loss/sleep; sleep recovery remains physically unverified.

## v0.6.1 separate Sensors / Fans tabs (2026-12-19)

Sensors and Fans are now separate sidebar tabs (previously one combined
page with fan control at the bottom): Sensors = temperature hero, CPU
temperature history and the sensor tile grid; Fans = fan gauges, fan
history and the full fan-control card. Dashboard gained separate
Sensors/Fans cards (each show/hide + reorder in Settings; existing card
order is preserved, Fans is appended for upgraders). Sidebar shows live
CPU temperature on Sensors and live Fan 1 RPM on Fans.


## v0.7.0 UI/UX refinement (2026-12-19)

- Overview gains a persisted Comfortable/Compact density switch (also in
  Settings → Dashboard). Compact keeps the same cards/readings with tighter
  spacing so the main metrics fit on one screen where space allows.
- Detail headers are shorter, chips wrap instead of truncating, and the main
  chart appears earlier on CPU/Memory/GPU/Network. Now/Average/Peak remains.
- Charts carry timestamps: mini charts label their time period, detail charts
  show units/scale/time, hover/drag and arrow-key inspection show timestamp +
  actual value, and missing/paused samples are explicit gaps (never joined,
  interpolated or shown as zero).
- Processes: wider resizable Name column, app icons, hover full name,
  selectable row detail (PID/CPU/memory/threads/start), clear Sort by
  CPU/Memory, search clear, and selection/search preserved across refresh.
  Quit still asks first and verifies process identity.
- Fans: current vs target speed labelled, Manual explains that nothing
  changes until Apply + confirmation, Return to Automatic stays prominent,
  raw helper output lives under Advanced details, and recovery wording states
  the designed behaviour plus the unverified sleep-recovery limitation.
- Status: Normal is explained in Overview/status help; missing/stale/paused
  never reads Normal, insufficient data is labelled as such, unavailable
  values say Unavailable (menu bar: n/a), and warning cards can open the
  related section. Menu-bar popover health now follows overall status.
- Visual/accessibility: less glow/shadow, stronger contrast handling,
  Reduce Motion respected for key animations, keyboard-focusable charts with
  VoiceOver summaries, small/large and light/dark snapshot checks.

## v0.7.1 Processes layout fix (2026-12-19)

- Fixed the Processes page overflowing the window: the process Table
  reported a content-sized ideal height, so the page outgrew the window
  and the header/sidebar were pushed off-screen. The table now takes
  exactly the leftover height, and the CPU bar in table cells no longer
  uses a GeometryReader.

## v0.7.2 Smoothness (2026-12-19)

- Migrated `Monitor`/`FanControlClient` from `ObservableObject` to the
  Observation framework (`@Observable`): SwiftUI now re-renders only views
  reading the properties that changed, instead of the whole window
  (sidebar + detail + menu bar) on every 2 s tick — the main
  scrolling-jank cause.
- Scrolling pages use `LazyVStack`; cards/tiles/hero use solid fills
  instead of `.regularMaterial` + shadows (backdrop blur and shadow
  offscreen passes while scrolling).
- Removed per-tick bar/ring/numeric-text animations; chart drawn points
  capped at 160.
- Measured on Prem's Mac (30 s CPU-time, 2 s refresh, load ~3–5):
  Overview 4.2% → ~2.2–2.7% of one core. Processes/menu-bar measurements
  were noisy under high system load; see report. Fans left automatic.
