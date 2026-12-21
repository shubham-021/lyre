# Lyrebird

> *Watch once. Replay flawlessly.*

**Named after the lyrebird** — nature's most obsessive mimic, capable of reproducing complex sequences (even camera shutters and mechanical clicks) down to the exact rhythm and timing.

> **Alternative name ideas** (if you ever want to swap):
> - *Original / trademark-safe:* **Starling** (mimicry + choreography), **Mimic** (mimic octopus — impersonates movements), **Mockingbird** (classic sound mimic).
> - *Pop-culture inspirations (trademarked — great as internal codenames only):* **Taskmaster** (Marvel — photographic reflexes, copies any move after seeing it once), **Ditto** (Pokémon), **Mystique** (X-Men).

---

## Project Description

Lyrebird is a local-first, zero-scripting macOS productivity utility that lets users record repetitive mouse clicks and full multi-step workflows, bind them to keyboard shortcuts, and replay them reliably without fragile screen-coordinate failures or accidental clicks in the wrong app.

It is designed around four core principles:

- **App-Aware Reliability:** Unlike naive coordinate recorders that blindly click whatever happens to be on screen, Lyrebird understands *which* app and UI element a click belongs to — so it never fires into the wrong window, and keeps working even when windows move or resize.
- **Zero-Scripting Simplicity:** Press record, perform the action naturally, press stop, and bind a key. No Lua scripts, visual programming graphs, or macro DSLs required.
- **Local-First Privacy:** All macro definitions, element fingerprints, and optional cropped target thumbnails stay strictly on the user's Mac. No cloud sync or telemetry is required.
- **Safe by Default:** Built-in panic kill switch, hit-test safety gates, modifier-bleed protection, stuck-key cleanup, and automatic pausing around password fields ensure an automation can never hijack the system or leak secrets.

---

## Two-Mode Interaction Model (One Unified Engine)

Lyrebird exposes two distinct, complementary modes backed by the same step schema, playback engine, safety gate, and hotkey manager:

| Aspect | Mode A: App Actions | Mode B: System Flows |
| :--- | :--- | :--- |
| **Scope** | Locked to a single app (+ optional window rule) | Whole screen, across any number of apps |
| **Recording UX** | Pick app → record actions → bind key | Hit record → do anything → stop → bind key |
| **Execution Mode** | **Background** (when supported & enabled) or **Foreground** | **Foreground only** |
| **When App Isn't Open** | Configurable: Notify / Auto-launch & wait / Abort | Plays straight through (can launch apps via shortcuts/launchers) |
| **Hotkey Scope** | App-scoped (active only inside that app) or Global (checks app first) | Global hotkey |
| **Replay Intelligence** | 3-tier smart targeting (AX → Vision/OCR → edge-anchored coords) | Toggle between **Smart Replay** and **Exact Replay** |

### Magic Bridge: "Promote to App Action"
When a user records a **System Flow** and stops, Lyrebird inspects which apps were touched. If every step happened inside a single app (for example, all 4 clicks were in Discord), it offers a one-click prompt:

> *"All 4 steps were in Discord. Lock this to Discord so it works even if you move the window (and check background support)?"*

Users never have to overthink which mode to pick before hitting record.

---

## 3-Tier Smart Targeting Engine

Rather than storing raw `(screenX, screenY)` coordinates alone, every recorded click saves a **rich target fingerprint** and replays through a cascading fallback chain:

```mermaid
flowchart TD
    A["Hotkey Fired"] --> B{"Is Target App Running?"}
    B -- "No (Mode A)" --> C["Notify / Auto-Launch and Wait / Abort"]
    B -- "Yes (or Mode B)" --> D["Locate Matching Window"]
    D --> E["Tier 1: Accessibility Match (AXUIElement)"]
    E -- "Found" --> H["Safety Gate: Verify PID and Window"]
    E -- "Not Found" --> F["Tier 2: Vision / OCR Match (ScreenCaptureKit + Vision)"]
    F -- "Found" --> H
    F -- "Not Found" --> G["Tier 3: Edge-Anchored Relative Coordinates"]
    G --> H
    H -- "Match" --> I["Execute Click or Action"]
    H -- "Mismatch / Occluded" --> J["Abort Safely and Show HUD Alert"]
```

### Tier 1 — Semantic Accessibility (`AXUIElement`)
- At record time, query `AXUIElementCopyElementAtPosition` at the click point.
- Store `role`, `subrole`, `title`, `description`, `identifier` (`AXIdentifier`), `value`, ancestor breadcrumb path (e.g., `Window > Toolbar > Group > Button "Export"`), sibling index, and local offset.
- At replay time, resolve that matching element inside the target app's window — immune to window movement, resizing, monitor changes, and light/dark theme switches.
- **Hidden macOS unlock:** Electron/Chromium apps often build their Accessibility tree lazily. Setting `AXManualAccessibility` / `AXEnhancedUserInterface` on the target app's `AXUIElement` exposes deep web/Electron controls.

### Tier 2 — Visual Template Matching & Local OCR
- At record time, capture a small cropped image patch around the click (e.g., `64×64` or `128×128` @2x) plus any recognized label text.
- At replay time, capture a window-specific frame with **ScreenCaptureKit** (`SCScreenshotManager`, macOS 14+ — works even when a window is partially occluded) and locate the target using fast image matching (`Accelerate` / `vImage`) or local OCR (**Vision** `VNRecognizeTextRequest`).
- Handles custom canvases, icon-only toolbars, Figma/Photoshop interfaces, video editors, and games where Accessibility trees are sparse or missing.

### Tier 3 — Edge-Anchored Relative Coordinates
- Used when neither AX nor visual match applies (e.g., clicking a fixed spot inside an empty canvas).
- Stores both normalized `(rx, ry)` coordinates and pixel offset anchored to the **nearest corner or edge** (top-left, top-right, bottom-left, bottom-right, or center) — so a top-right button stays pinned to `(width - 42, 24)` when a window is resized, rather than drifting off screen.

---

## Background vs. Foreground Execution

macOS offers no `app.supportsBackgroundClicks()` API, and `CGEvent.postToPid` is notoriously inconsistent across Electron, Chromium, and custom-rendered apps. Meanwhile, some elements *advertise* `kAXPressAction` in metadata yet ignore it unless focused.

Lyrebird handles this transparently with a **Capability Probe + Live Verification Flow**:

### Execution Modes
- **Background Mode (No Focus Steal):** Calls `AXUIElementPerformAction(element, kAXPressAction)` (or `kAXConfirmAction` / `kAXPickAction` / `AXValue` assignment) directly on the matched element — does not move the cursor or switch active windows.
- **Foreground Mode (Focus-and-Click):** Unhides/unminimizes/raises the matching window (`activate()`, `kAXMinimizedAttribute = false`, `kAXRaiseAction`), verifies the target point belongs to the expected PID/window, dispatches a synthetic `CGEvent`, and optionally restores both the original cursor position and previously active app.

### Auto-Detection & UI States
At record time, each step is inspected for background eligibility:
- Does it use an AX-executable action (press/toggle/value set — *not* drag, hover, scroll, raw shortcut, or canvas click)?
- Does `AXUIElementCopyActionNames` expose a supported action?
- Is the target element uniquely resolvable inside the app's AX tree (not an empty `AXGroup` or `<canvas>`)?
- Does the window remain open when unfocused (not a transient popover like Raycast/Spotlight)?

Macro-level status rollup:
1. **Supported:** Every step passes — Background toggle enabled.
2. **Needs Test:** Element exposes AX actions (common in Electron/browser apps) — offer a 1-click **"Test in Background"** probe that executes once while keeping your current app focused, asks *"Did that work?"*, and remembers the verdict.
3. **Foreground Only:** Background toggle is **auto-disabled** with a plain inline explanation (e.g., *"Disabled: step 2 is a scroll / targets a non-accessible element"*).

---

## Universal App Support (Stress-Tested Archetypes)

Lyrebird is built to work with *any* macOS app, using three distinct everyday apps as primary architectural stress tests:

| Archetype | Example | Key Considerations |
| :--- | :--- | :--- |
| **Native AppKit / SwiftUI** | Finder, Xcode, Notes, Mail | Best-in-class AX support; background `kAXPressAction` is highly reliable. |
| **Gecko / Firefox Browser** | Zen Browser | Exposes web AX trees on demand when queried; multi-tab/multi-window matching and OCR/visual fallback cover dynamic sites and canvases. |
| **Electron / Chromium** | Discord, Slack, VS Code, Notion | Wake the AX tree via `AXManualAccessibility` / `AXEnhancedUserInterface`; background works on some controls, needs live verification for others. |
| **Transient Floating Overlay** | Raycast, Spotlight, Alfred | `NSPanel`-style overlays dismiss on focus loss and float over fullscreen Spaces — always Foreground Only, typically woken via global shortcut or `Open App` step rather than `window.raise()`. |
| **Canvas / Media / Games** | Figma, Photoshop, DAWs, games | Relies on Tier 2 (template/OCR) and Tier 3 (edge-anchored coords) + Foreground Exact Replay. |

---

## Recording Experience, Coalescing & Editor

### Unified Step Types
`Click` (left, right, middle, double/triple, modifier-held) · `Drag` · `Scroll` · `KeyShortcut` · `TextBlock` · `WaitForApp` · `WaitForElement` · `Delay` · `HumanCheckpoint` · `OpenAppOrURL`

### Smart Recording Polish
- **Floating HUD:** Minimal non-stealing bar showing active target(s), step count, live app-transition pills (e.g., `Recording: Raycast → Zen → Discord · 7 steps`), pause/resume, undo last step, and stop (`Esc` / `⌘.`).
- **Visual Click Ripples:** Numbered pulsing overlays (`①`, `②`, `③`) appear briefly as each click is captured.
- **Automatic Noise Coalescing:**
  - Groups rapid character typing into a single editable `Type: "hello"` block (keeping shortcuts like `⌘L`, `⌘V`, `⏎` as clean chips).
  - Collapses hundreds of mouse-move events into clean click/drag steps (preserving raw pointer paths when **Exact Replay** is selected).
  - Collapses rapid wheel events into clean scroll deltas.
  - Flags long accidental pauses (e.g., `4.2s idle — trim?`).
- **Smart Replay vs. Exact Replay (Mode B):**
  - *Smart Replay (default):* Silently fingerprints every click's PID/window/AX/image patch during recording, compacts dead air, inserts implicit `Wait for app/focus switch` barriers on PID transitions, and snaps clicks even if a window shifted.
  - *Exact Replay:* Replays exact cursor trajectories, drag curves, scroll momentum, and recorded delays (with optional `0.5×` / `1×` / `2×` / `Instant` speed control).

### Visual Editor & Power Features
- **Step Timeline:** Cropped thumbnail preview per click, targeting badge (`AX Button: "Export"`, `OCR: "Submit"`, `Top-Right Anchor`), click type, and inline delay/timeout editing.
- **Dry-Run Preview:** Flashes pulsing rings over where each step *would* click without sending real clicks.
- **App-Action Palette:** Bind one hotkey (e.g., `⌥D`) to open a compact searchable picker of all macros for the active app, instead of memorizing dozens of individual shortcuts.
- **Human Checkpoint Step:** Insert *"Pause until I press Enter"* inside a longer workflow for manual review before committing a final action.
- **Variables:** Replace static recorded text with `{clipboard}` or `{ask at runtime}`.
- **Repeat Modes:** Run `N` times, hold-to-repeat, or chain macros together.
- **Multi-Window Rules:** Target *frontmost window*, *any window*, *window title contains/regex*, or prompt via a quick picker if multiple matching windows are open.

---

## Safety, Edge Cases & macOS Engineering Notes

| Challenge | Design Solution |
| :--- | :--- |
| **Runaway macro / emergency abort** | Hardwired panic kill switch (e.g., double-`Esc` or `⌃⌥⌘.`) + sharp physical mouse movement abort. |
| **Stuck modifiers or mouse buttons on abort** | Track every held key/button during replay and immediately emit matching synthetic `keyUp` / `mouseUp` events on abort or error. |
| **User touches mouse/keyboard mid-replay** | Tag all synthetic `CGEvent`s via `eventSourceUserData`. If an untagged physical event arrives past threshold, pause or abort with a HUD banner (*"Paused — you moved the mouse · Resume / Stop"*). |
| **Modifier-bleed bug** | If a macro is bound to `⌥⇧1`, wait for modifiers to release or sanitize `CGEventFlags` so the app receives a clean `Click` instead of `⌥⇧Click`. |
| **Recursion / self-interception** | Ignore events carrying Lyrebird's `eventSourceUserData` tag in the recorder, and suspend macro hotkey dispatch during playback. |
| **Passwords / sensitive input** | Monitor `IsSecureEventInputEnabled()` during Mode B recording; pause keystroke capture and warn immediately inside password fields or password managers. Allow opting out of thumbnail capture per app. |
| **Keyboard layout differences** | Replay shortcuts via `CGKeyCode` + flags (`⌘C`, `⌘Space`, `⌘Tab`), and replay typed `TextBlock` steps via Unicode events (`keyboardSetUnicodeString`) so non-QWERTY layouts stay accurate. |
| **System hotkey quirks (e.g., Raycast)** | Prefer `CGEventPost(.cghidEventTap, ...)` for global shortcut playback, with an optional `Open App / URL / Deep Link` fallback step when a system shortcut ignores synthetic keys. |
| **Multi-monitor & display changes** | Normalize Quartz coordinates (top-left origin, `CGEvent`) vs. AppKit coordinates (bottom-left origin, `NSWindow`/`NSEvent`) and respect backing scale factors. Store a display layout hash with Mode B flows and warn before raw-coordinate replay if monitors or scaling changed. |
| **Spaces, minimized & hidden windows** | Unhide, unminimize, raise, and allow brief settle time (~250–500ms) for macOS Space transitions before verifying target readiness. |
| **Known OS boundaries** | Anti-cheat games, DRM overlays, Touch ID prompts, and macOS system permission sheets may block or ignore synthetic input; surface clear, honest error messages instead of failing silently. |

---

## Tech Stack, Distribution & Permissions

- **Stack:** Native **Swift + SwiftUI + AppKit** menu bar application — minimal idle footprint and direct interop with `CGEvent`, `AXUIElement`, `ScreenCaptureKit`, `Vision`, `Accelerate`, and Carbon `RegisterEventHotKey`.
- **Storage:** Local JSON macro definitions + optional cropped PNG patches (SQLite if macro libraries grow large or add run history/analytics).
- **Distribution:** Direct download (**not** Mac App Store) — Developer ID signed and notarized DMG, Homebrew cask, and Sparkle auto-updates. The Mac App Store App Sandbox prohibits `CGEvent` posting, global event taps, and Accessibility control over other apps.

### Progressive macOS Permissions (TCC)
Prompt only when a feature genuinely needs it:

| Permission | Required? | Purpose |
| :--- | :--- | :--- |
| **Accessibility** | Yes | Element inspection (`AXUIElement`), window focus/raise, click/key synthesis. |
| **Input Monitoring** | Mode B only | Global mouse, scroll, and keyboard recording during System Flows (basic Mode A global hotkeys use Carbon `RegisterEventHotKey`, avoiding this prompt until needed). |
| **Screen Recording** | Optional | Visual template matching, local OCR (`Vision`), step thumbnail previews, and window-title matching (`kCGWindowName` requires Screen Recording on macOS 10.15+). |
| **Automation** | Optional | Future AppleScript/JXA hooks for apps with native scripting dictionaries. |

---

## Competitive Landscape & Positioning

| Tool | Strength | Gap Lyrebird Fills |
| :--- | :--- | :--- |
| **Keyboard Maestro** | Extremely deep macro power | Steep learning curve, dense legacy UI |
| **BetterTouchTool** | Vast trigger & utility Swiss-army knife | Overwhelming for "record clicks for this app, bind a key" |
| **Hammerspoon** | Flexible, scriptable, lightweight | Code-only (Lua), zero visual recorder |
| **Automator (Watch Me Do)** | Built into macOS | Outdated, slow, brittle, hard to edit |
| **Classic Macro Recorders** | Simple record/play | Fragile global coords, poor app-scoping, weak AX/OCR resilience |

**Lyrebird's wedge:** *Apple-native, zero-scripting, visual-first reliability* — works out of the box when windows move, never clicks the wrong app, and supports both smart single-app actions (including background mode when possible) and effortless full-system flows.

---

## Phased Roadmap

### Phase 1 — Solid MVP
- Menu bar app with **Mode A (App Actions)** and basic **Mode B (System Flows)**.
- App picker, floating recording HUD, numbered click ripples, and noise coalescing.
- Tier 3 edge-anchored relative coordinates + PID/window hit-test safety gate.
- Foreground replay with app-launch check (notify / auto-launch / abort), cursor & previous-app restore.
- Carbon global hotkeys + app-scoped hotkeys + modifier-bleed guard + kill switch + stuck-key cleanup + `IsSecureEventInputEnabled()` pause.
- Local JSON storage.

### Phase 2 — Smart Targeting (The Moat)
- Tier 1 `AXUIElement` capture & semantic replay (plus `AXManualAccessibility` / `AXEnhancedUserInterface` wake-up for Electron/Chromium).
- Background `kAXPressAction` execution + capability probe + 1-click **"Test in Background"** verification + auto-disabled UI with inline reason.
- Implicit `WaitForApp` / `WaitForElement` smart waits in place of blind sleeps.
- Cropped thumbnail step timeline + Dry-Run pulsing highlight overlay.
- **"Promote to App Action"** prompt when a System Flow touches only one app.
- User-interrupt detection (pause/abort on physical mouse/keyboard input).

### Phase 3 — Maximum Level
- Tier 2 `ScreenCaptureKit` + `Accelerate`/`Vision` visual template matching and local OCR fallback.
- Full Mode B **Smart Replay vs. Exact Replay** toggle with display-layout change warnings.
- App-Action Palette (single hotkey → searchable list of macros for the active app).
- Variables (`{clipboard}`, `{ask at runtime}`), `HumanCheckpoint` steps, conditional branches (*"if popup appears, click Dismiss"*), macro chaining, and import/export packs.

---

## Open Decisions to Revisit Next

1. **Final Name & Branding:** Lock in **Lyrebird** (or pick an alternative like **Starling** / **Mimic**) and sketch a minimal menu bar silhouette (e.g., tail plume).
2. **Hotkey Conflict Strategy:** How to warn/resolve collisions with existing macOS, Raycast, Zen, and Discord shortcuts.
3. **UI Wireframes:** Menu bar popover, recording HUD, step editor window, and App-Action Palette layout.
4. **JSON Schema:** Exact data model for macro metadata, step unions, target fingerprints, and capability-test verdicts.
5. **Scope & Distribution:** Personal daily-driver build first vs. polished public indie release.
