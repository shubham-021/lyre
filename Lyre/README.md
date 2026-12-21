# Lyre

Native macOS SwiftPM package for the **Lyre** app and core automation engine.

> Placeholder README. Usage, install, and release documentation will be added once v1 is ready.

## Structure

- `Sources/LyreCore/` — Core library handling macro schema (`Models`), local JSON storage (`Storage`), event recording and coalescing (`Recording`), Accessibility and window-relative targeting (`Targeting`), playback (`Playback`), kill-switch safety (`Safety`), and dynamic Carbon hotkeys (`Hotkeys`).
- `Sources/LyreApp/` — macOS menu bar app built with SwiftUI and AppKit (`Design`, `Audio`, `State`, `UI`).
- `Tests/LyreCoreTests/` — Unit tests covering geometry, coalescing, targeting rules, storage, timing, and hotkey conflict checks.
- `scripts/build-app.sh` — Builds, ad-hoc signs, and launches `build/Lyre.app`.

## Requirements

- macOS 14.0+
- Xcode / Swift 6 toolchain
- Accessibility permission (required at runtime to read controls and replay input)

## Common Commands

```bash
swift test
./scripts/build-app.sh debug
```
