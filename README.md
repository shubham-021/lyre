# Lyrebird / Lyre

Working repository for **Lyre**, a local-first macOS menu bar utility for recording repetitive clicks, shortcuts, and typed actions and replaying them reliably without scripting.

> Placeholder README. A full README will be written once v1 is ready.

## What This Repository Contains

- `Lyre/` — SwiftPM package containing the core engine (`LyreCore`), macOS menu bar app (`LyreApp`), unit tests, and app-bundling script. See `Lyre/README.md`.
- `Spikes/` — Standalone macOS feasibility probes (`Spike1`, `Spike2`, `Spike4`) used to verify Accessibility trees, overlay attribution, typing, kill switches, and TCC behavior.
- `ARCHITECTURE.md` — Living v1 technical blueprint and empirical spike findings.
- `PROGRESS.md` — Decision log, deltas from the initial concept, and current milestone status.
- `lyrebird.md` — Original concept draft kept untouched as baseline reference.

## Current Status

Active v1 development (macOS 14.0+, Swift 6).
