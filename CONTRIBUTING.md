# Contributing to MacPulse

Thanks for your interest! MacPulse is a small, focused app. Contributions
that keep it accurate, light, and native are very welcome.

## Ground rules

1. **Honest data first.** Unavailable, stale, paused, or missing values
   must never render as zero, "Normal", or a guess. History gaps stay gaps.
2. **Safety is not negotiable.** Fan-control rules live in the privileged
   helper (`Sources/MacPulseFanHelper` + `MacPulseCore` validation):
   clamp to reported min/max, refuse manual mode at unknown/≥100 °C,
   verified writes, automatic restore. Don't weaken them.
3. **Local-first.** No analytics, accounts, cloud sync, or network calls.
4. **Keep it light.** Sampling stays off the main actor; views should
   re-render only what changed. If a change affects CPU/memory cost,
   measure before/after and say how.
5. **Native feel.** SwiftUI + AppKit where needed, semantic colors,
   VoiceOver labels, keyboard access, Reduce Motion / Increase Contrast.

## Getting started

```bash
git clone https://github.com/goldhap/macpulse-.git
cd macpulse-
./scripts/build.sh     # → dist/MacPulse.app
open dist/MacPulse.app
swift test             # please keep all tests green
```

Requirements: macOS 14+, Xcode 15+. If the app-icon PNGs are missing,
`build.sh` regenerates them via `scripts/make-icon.py` (needs Pillow:
`pip3 install pillow`).

## Making changes

- Keep changes surgical and focused; one topic per pull request.
- Add or update unit tests in `Tests/MacPulseCoreTests` for logic changes
  (formatting, history, alerts, counters, fan validation, …).
- For UI changes, render snapshots and eyeball light + dark:
  `dist/MacPulse.app/Contents/MacOS/MacPulse --snapshot /tmp/shots`
- Cross-check new metrics against system tools (`top`, `vm_stat`,
  `pmset`, `df`, `netstat`) and note the source in the README table.
- Don't commit build output, `.DS_Store`, or personal data. Screenshots
  for the README live in `docs/screenshots/` (see its README).

## Reporting issues

Please include: Mac model, macOS version, MacPulse version, what you
expected vs what you saw, and — for wrong numbers — the matching output
from Activity Monitor / `top` / `--dump-metrics` if you can.

## License

By contributing, you agree your contributions are licensed under the
[MIT License](LICENSE).
