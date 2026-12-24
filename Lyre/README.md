# Lyre

Native macOS SwiftPM package for the **Lyre** menu bar utility and core automation engine.

## Structure

- `Sources/LyreCore/` — Core library handling macro schema (`Models`), local JSON storage (`Storage`), event recording and coalescing (`Recording`), Accessibility and window-relative targeting (`Targeting`), playback (`Playback`), kill-switch safety (`Safety`), and dynamic Carbon hotkeys (`Hotkeys`).
- `Sources/LyreApp/` — macOS app layer built with AppKit and SwiftUI (`Design`, `Audio`, `State`, `UI`).
- `Tests/LyreCoreTests/` — Unit tests covering geometry, coalescing, targeting rules, storage, timing, and hotkey conflict checks.
- `Resources/` — App icon assets (`Lyre.icns`).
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
