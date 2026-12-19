# Screenshots

These PNGs are referenced by the main [README](../../README.md):

| File | Screen |
|---|---|
| `overview.png` | Overview dashboard (compact, light) |
| `overview-dark.png` | Overview dashboard (compact, dark) |
| `cpu.png` | CPU detail |
| `fans.png` | Fans tab + fan control |
| `sensors.png` | Temperature sensors (dark) |
| `processes.png` | Processes table |
| `logo.png` | App icon (1024×1024) |

## Regenerate them

The app renders its own UI to PNGs — no manual screenshotting:

```bash
./scripts/build.sh
dist/MacPulse.app/Contents/MacOS/MacPulse --snapshot /tmp/macpulse-shots
# → every tab, light + dark, in /tmp/macpulse-shots
```

Copy the shots you want into this folder using the filenames above.
Keep them reasonably sized (the current set is ~450 KB each).
