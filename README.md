# Lyrebird / Lyre

Repository for **Lyre**, a local-first macOS menu bar utility for recording repetitive clicks, shortcuts, and typed actions and replaying them reliably without scripting.

## Contents

- `Lyre/` — SwiftPM package containing the core automation engine (`LyreCore`), macOS menu bar app (`LyreApp`), unit tests, and app-bundling script. See [Lyre/README.md](./Lyre/README.md).
- `Spikes/` — Standalone macOS feasibility probes (`Spike1`, `Spike2`, `Spike4`) verifying Accessibility trees, overlay attribution, typing, kill switches, and TCC behavior.
- `ARCHITECTURE.md` — Technical architecture specification and empirical spike results.
- `PROGRESS.md` — Engineering progress report, architectural deltas, and verification checklist.
- `lyrebird.md` — Initial design specification and feature baseline.

## Status

Active v1 development (macOS 14.0+, Swift 6).
