# Lyre — v1 Architecture Exploration

> **Living technical reference.** Documents the architecture, engineering tradeoffs, and empirical macOS spike findings for **Lyre v1**. Initial design baseline is archived in [lyrebird.md](./lyrebird.md); milestone tracking lives in [PROGRESS.md](./PROGRESS.md).

---

## 1. v1 Goals & Hard Boundaries

### Core Promise
An everyday Mac user clicks **Record**, does something repetitive (either a quick sequence of clicks or a full flow like `⌘Space` → click Raycast → type → click result), clicks **Stop**, and can replay it reliably from a single Palette or shortcut — with a distinct, alive identity (*Living Mimic*) and zero scripting jargon.

### In Scope (v1) vs. Deferred (v1.1+)

| Capability | v1 | v1.1+ | Why |
| :--- | :---: | :---: | :--- |
| **Unified Recorder** (clicks-only *or* full clicks + keys + typing) | Yes | — | One recorder covers both user workflows; zero mode-guessing before recording. |
| **Tier 1 AX Targeting ("Smart Lock")** | Yes | — | Essential moat; Tier 3 alone breaks on resize/reflow/sidebars. |
| **Tier 3 Edge-Anchored Fallback ("Pinned Spot")** | Yes | — | Window-relative fallback (including overlays opening on another display). |
| **Menu Bar Path Capture (`AXMenuItem`)** | Yes | — | Deterministic, resize-proof, works in Silent Mode across native & many Electron apps. |
| **Anchor Disambiguation (duplicate buttons)** | Yes | — | Critical for Discord/Slack/browser lists (`"Delete"` inside row `"X"`). |
| **Smart Replay + Smart Waits** | Yes | — | `WaitForAppOrOverlay` / `WaitForElement` replace brittle blind sleeps. |
| **1-Click "Re-target this step" (Self-Heal)** | Yes | — | Fixes broken steps after app updates in 2 seconds. |
| **Silent Mode (`kAXPressAction` Backend)** | Core only | — | Eligibility check and AX press probe supported in `LyreCore`; Foreground-only in v1 UI surfaces. |
| **Promote to App Action ("Lock to [App]")** | Yes | — | Auto-prompt when all recorded steps hit one app. |
| **App-Action Palette (1 universal shortcut)** | Yes | — | Regular users remember 1 shortcut, not 15. |
| **Dynamic Carbon Hotkeys + Safety Guards** | Yes | — | App-scoped without Input Monitoring; kill switch, stuck-key cleanup, modifier-bleed guard. |
| **Tier 2 Vision / OCR Template Matching** | — | Yes | Avoids Screen Recording prompts, macOS 15+ periodic re-prompts, hover-state capture bug, DPI/theme fragility. Schema slot reserved in v1. |
| **Exact Mouse Trajectories & Hover-Only Chrome** | — | Yes | Exact step delay pacing (`Exact` timing mode) is in v1; raw pointer paths and hover-only chrome (e.g. Zen compact sidebar) remain deferred. |
| **Variables (`{ask}`, `{clipboard}`), Branches, Packs** | — | Yes | Schema reserves hooks; keep v1 UI clean and focused. |

---

## 2. Primary v1 Workflow Walkthroughs

### Flow A: Click-Only Sequence (*"click here → click here"*)
1. User clicks Record → clicks Button A → clicks Button B → stops.
2. Lyre coalesces nothing extra, tags each click with **Smart Lock (AX)** (or **Pinned Spot** if non-AX), flashes live semantic ripples (`① Smart Lock: "Export"`), and offers **Lock to [App]** if both clicks hit the same app.
3. On replay, Lyre locates the matching window, resolves A then B via AX (falling back to window-relative Pinned Spot only if AX misses), verifies hit-test PID/window, and executes.

### Flow B: Overlay + Keyboard + Clicks (`⌘Space` → click Raycast → type → click result)
This flow exposes **5 macOS runtime constraints** that shape the architecture:

1. **`NSWorkspace.frontmostApplication` lies on floating overlays.**
   - Raycast (`com.raycast.macos`), Spotlight (`com.apple.Spotlight`), and Alfred (`com.runningwithcrayons.Alfred`) use **non-activating floating `NSPanel`s**. The underlying app (e.g., Zen or Finder) often remains "frontmost" while Raycast owns keyboard focus and sits visually on top.
   - **Rule (Verified in Spike 1):** Never attribute recorded steps solely from `frontmostApplication`.
     - For **pointer events:** hit-test `AXUIElementCopyElementAtPosition` + `AXUIElementGetPid`, cross-checked against on-screen window list (`CGWindowListCopyWindowInfo`) at the click point.
     - For **keyboard events:** read `systemWide → kAXFocusedUIElementAttribute → AXUIElementGetPid`. **Spike 1 catch:** system-wide `kAXFocusedUIElementAttribute` can intermittently return `cannotComplete(-25204)` even in focused apps — on failure, fall back to querying visible floating overlay windows (`layer > 0`, e.g., Raycast `AXSystemDialog`) and `frontmostApplication`'s own `AXUIElement` directly.
   - **Window filter catch:** Always match exact `bundleIdentifier` (ignoring helper processes like `zen-gpu-helper`, `app.zen-browser.plugincontainer`, `SafariPlatformSupport.Helper`) and ignore non-`AXWindow` entries (Finder's Desktop appears in `AXWindows` as `AXScrollArea` with `title=nil`).

2. **`⌘Space` is a toggle & a system-contested shortcut.**
   - Firing `⌘Space` when Raycast is *already open* **closes** it, causing the click and typed text to spill into whatever app sits behind it.
   - Synthetic `⌘Space` can also behave differently across `CGEventSource` states or get intercepted by macOS Spotlight / Input Source switching.
   - **Rule (Locked v1):** Recognize overlay-opening shortcuts and run a **pre-flight visibility check** before firing *any* step. If the target overlay (e.g., Raycast) is **already open**, **abort cleanly before firing** and prompt the user (*"Raycast is already open — close it and try again"* with an explicit **[Run Anyway]** override). Never silently skip into an unknown Raycast sub-page where typing/clicks could overwrite work or trigger the wrong command. Provide an optional `OpenAppOrURL` / `raycast://` fallback step when synthetic hotkeys fail.

3. **Raycast opens on whichever display holds the cursor.**
   - Absolute screen coordinates break instantly across monitors or after moving the mouse.
   - **Rule:** Even Tier 3 ("Pinned Spot") is **always relative to the target window/overlay frame**, never global screen `(x, y)`. **Spike 1 catch:** Raycast starts at `750×64` and expands *downward* as results load — anchor overlay search-bar and top-row targets to **`topCenter` / `topLeft` / `topRight`** (never `center`/`bottom`/normalized `ry`) so vertical expansion never drifts the click!

4. **Async results + typing speed.**
   - Pressing `⌘Space` triggers an animation; typing triggers debounced async results (extensions, file search, calculator). Clicking at `t + 50ms` hits empty space or stale rows.
   - Some Electron/web/custom inputs **drop characters** if Unicode events arrive with `0ms` delay.
   - **Rule (Locked v1):** Insert bounded `WaitForElement` polling before clicking dynamic results, and replay text **exclusively via paced `keyboardSetUnicodeString` events** (~5–12ms/char, tuned in Spike #1) — **never touch the user's clipboard**. Translate `Return`/`Tab` inside typed blocks into real `keyCode` events (many web/Electron fields ignore raw `\n`/`\t` Unicode characters). Note: very long strings (500+ chars) will visibly type over a few seconds — measure acceptable pacing in Spike #1.

5. **Single `Esc` collides with dismissing Raycast.**
   - Users press `Esc` inside Raycast/Spotlight/dialogs while recording.
   - **Rule:** Never bind single `Esc` to Stop Recording or Abort Playback. Use **double-`Esc`**, **`⌃⌥⌘.`**, or the HUD Stop button.

---

## 3. Module Architecture & Threading Model

A strict boundary between real-time event taps, blocking AX IPC calls, playback orchestration, and UI is mandatory. **Never call `AXUIElement` synchronously on `@MainActor`** — a frozen or busy app can block AX IPC for seconds.

```mermaid
flowchart TB
    subgraph UI["UI Layer (@MainActor — SwiftUI + AppKit)"]
        MenuBar["Menu Bar Mascot & Menu"]
        HUD["Floating Recording HUD & Ripples"]
        Palette["App-Action Palette"]
        Studio["Lyre Studio (Sidebar & Timeline)"]
        Onboarding["Guided Permission Setup"]
    end

    subgraph Core["LyreCore (Decoupled Swift Modules)"]
        Store["MacroStore (JSON + Schema v1)"]
        Hotkeys["HotkeyManager (Dynamic Carbon)"]
        Safety["SafetyMonitor (Dedicated RT Thread)"]
        Recorder["RecorderEngine (EventTap + Coalescer)"]
        Resolver["TargetResolver (AX Worker Queue)"]
        Playback["PlaybackEngine (Swift Actor)"]
        Sound["SoundManager (Optional Audio Cues)"]
    end

    subgraph OS["macOS APIs"]
        CG["CGEvent / CGEventTap / CGWindowList"]
        AX["AXUIElement (with Messaging Timeout)"]
        WS["NSWorkspace / Carbon HotKeys"]
    end

    UI <--> Store
    UI --> Recorder
    UI --> Playback
    Hotkeys --> Playback
    Hotkeys --> Palette
    Safety -. "Kill Switch / User Interrupt" .-> Playback
    Safety -. "KeyUp / MouseUp Cleanup" .-> CG
    Recorder --> Resolver
    Recorder --> CG
    Recorder --> AX
    Playback --> Resolver
    Playback --> CG
    Playback --> AX
    Hotkeys --> WS
    Resolver --> AX
```

### Key Concurrency & Safety Rules
- **`AXWorker` (serial/bounded background queue):** Every `AXUIElement` call sets `AXUIElementSetMessagingTimeout(element, 0.75)` (tunable per step) so a beachballing target app fails fast instead of hanging Lyre.
- **`SafetyMonitor` (dedicated high-priority thread + own `CFRunLoop`):** Listens for the kill switch (`double-`Esc`` / `⌃⌥⌘.`) and sharp physical mouse abort even if `PlaybackEngine` or `@MainActor` stalls. Immediately re-enables its tap on `.tapDisabledByTimeout` / `.tapDisabledByUserInput`.
- **Self-event tagging:** Stamp every synthetic `CGEvent` with a unique `eventSourceUserData` magic constant so `RecorderEngine` and `SafetyMonitor` ignore Lyre's own synthesized input.
- **Foreground-only interrupt detection:** Physical mouse/keyboard movement pauses **Foreground** replays only — never **Silent Mode** replays (users expect to keep working during Silent Mode).
- **Stuck-input ledger:** `PlaybackEngine` tracks every held key code and mouse button in a thread-safe ledger; on abort, throw, or kill switch, `SafetyMonitor` immediately flushes matching `keyUp` / `mouseUp` events.
- **Modifier-bleed guard:** Before emitting a Foreground click/shortcut, poll `CGEventSource.flagsState(.hidSystemState)` (up to **`600ms`** — Spike 4 measured real `Opt+Shift` release settling in `373ms`) for physical modifier release and sanitize synthetic `event.flags`.
- **HUD exclusion:** Lyre's own Recording HUD and Ripple overlay windows set `ignoresMouseEvents = true` (except explicit buttons on the HUD) and exclude themselves from hit-testing so recording never captures Lyre's own chrome.

---

## 4. Recording & Coalescing Pipeline

One unified event pipeline converts noisy OS events into clean, editable human steps:

1. **Raw Capture (`RecorderEngine`):**
   - Pointer: `leftMouseDown/Up`, `rightMouseDown/Up`, `otherMouseDown/Up`, `scrollWheel`, `leftMouseDragged` (collapsed into drag start → end).
   - Keyboard: `keyDown`, `keyUp`, `flagsChanged` (check `IsSecureEventInputEnabled()` — immediately pause text capture and alert mascot/HUD inside password fields!).
   - On every `mouseDown`: synchronously snapshot fast metadata (timestamp, screen point, button, click count, modifiers), then immediately dispatch AX fingerprinting on `AXWorker` *before* the UI finishes reacting to the click!
     - *Subtle race condition:* If the click itself opens a menu or closes Raycast, inspecting `AXUIElementCopyElementAtPosition` 50ms later misses the clicked element. Capture on `mouseDown` immediately, and if a popup opens *after*, attribute the next step normally.
2. **Coalescer:**
   - Rapid printable characters without modifier chords (`⌘`/`⌃`/`⌥`) merge into one `textBlock` (preserving `keyShortcut` chips for `⌘Space`, `⌘V`, `⌘L`, `⏎`, **`Tab`**, etc. — confirmed in Spike 1 that `Tab` in Raycast triggers user-bound actions like Raycast AI, so never fold `Tab` into text).
   - Check `event.getIntegerValueField(.keyboardEventAutorepeat)` — Spike 1 saw held Backspace emit 17 `kc=51` events in `740ms`. Fold Backspaces into edits of the preceding `textBlock` when possible instead of logging raw delete spam.
   - Rapid scroll ticks collapse into a single `scroll` delta step.
   - Drag events collapse into a single `drag` step (source fingerprint → destination point/fingerprint).
   - Idle pauses > 1.5s are annotated (compact in Smart Replay, optional editable delay chip).
   - Detecting a frontmost/focused PID transition inserts an implicit `waitForAppOrOverlay` barrier (e.g., after `⌘Space` switches focus to Raycast).
3. **Magic Bridge ("Lock to [App]"):**
   - On Stop, inspect unique `bundleID`s across captured steps. If count == 1 (and not a transient overlay like Spotlight/Raycast), offer a 1-click pill: *"All 3 moves were in Discord — Lock to Discord?"*

---

## 5. Targeting & Replay Engine (v1)

### Resolution Cascade
1. **Locate App & Window:**
   - Check running app by `bundleID` (Mode A action when missing: Notify / Auto-Launch & Wait / Abort).
   - Match window via `kAXTitleAttribute` (no Screen Recording needed!) or overlay role/subrole for non-activating `NSPanel`s (Raycast/Spotlight).
   - Check optional **safety guard** (e.g., *"only run if window title contains `#general`"*).
   - If app uses Electron/Chromium/Gecko and AX tree looks shallow, set `AXManualAccessibility` / `AXEnhancedUserInterface` lazily with a short warm-up retry loop (100ms → 250ms → 500ms → 1s → 2s). **Spike 2 discovery:** Zen (`app.zen-browser.zen`) returns `notImplemented(-25208)` on `AXEnhancedUserInterface` *yet still enables AND resets* the full AX tree (`6 → 361 → 6` nodes cleanly!). Never gate on `AXError == .success` — measure whether the tree actually expanded, and always reset to `false` when idle. Discord nests `AXWebArea` deep under `AXGroup` wrappers (clipped at `maxDepth=14`), so resolver walks must never hard-cap depth at 14!
2. **Tier 1 — Smart Lock (`AXUIElement`):**
   - **Menu shortcut path first:** If `menuPath` is recorded (e.g., `["File", "Export", "PDF..."]`), walk the app's `kAXMenuBarAttribute` deterministically.
   - **Semantic scoring match:** Score candidate elements against `role`, `subrole`, **unified label (`title ?? description` — Spike 4 showed Discord leaves `title=nil` and puts labels in `desc`)**, `identifier` (bonus when present), `ancestorPath`, and `siblingIndex`. Walk depth **>= 60** (Discord's real buttons sit at depth `17–32`, `~212ms` for `2,139` nodes).
   - **Anchor disambiguation:** When multiple candidates tie (e.g., 20 `"Reply"` / `"Delete"` buttons), pick the one whose row/ancestor contains the stored `anchorText` / `anchorRole`.
   - **Off-screen virtualization:** If matched element frame lies outside visible container bounds, invoke `AXScrollToVisibleAction` before clicking.
   - **Idempotent toggle support:** Offer `ensureOn` / `ensureOff` **only** when `kAXValueAttribute` parses to a real boolean/int (`0`/`1`/`true`/`false`). Spike 4 proved Electron/Discord `AXCheckBox "Mute"` / `"Deafen"` return empty string `""` — treat those honestly as plain click/toggle.
3. **Tier 3 — Pinned Spot (Edge-Anchored Relative Fallback):**
   - Used when AX resolution misses or times out.
   - Computes point relative to the **nearest edge/corner** of the target window/overlay frame (e.g., `topRight + (-42, +24)` or `bottomCenter`). Works across window moves, resizes, and multi-monitor jumps (crucial for Raycast!).
4. **Safety Gate:**
   - Before any Foreground `CGEvent` click, run `AXUIElementCopyElementAtPosition` first so real OS event routing skips invisible/click-through system overlays (e.g., `com.apple.screencaptureui`) and bundleless window-border/status-bar helpers. Fallback `blockingWindowOwner` filters ignored system chrome while catching real blocking app windows (`layer == 0`).
   - Raise and settle parked off-screen windows (e.g., tiling window managers) onto a visible display *before* resolving click coordinates and running the safety gate.
   - On mismatch or failure: abort safely, flush stuck keys, and surface a visible snag notice (`SnagNoticePanel`) with direct **Edit** access for **1-click "Re-target this step"** (Self-Heal).

### Execution Modes
- **Foreground (Default):** Raise/unminimize/unhide target window (with brief settle delay for Space switches), wait for modifier release, run safety gate, dispatch `CGEvent`, optionally restore cursor position and previously active app.
- **Silent Mode (`LyreCore` Engine Support):** Backend `PlaybackEngine` and `TargetResolver` retain eligibility checks and probe execution for AX-actionable flows (`kAXPressAction` / `AXValue`), while v1 UI surfaces (Studio and Palette) focus on Foreground execution only.

---

## 6. Draft Data Model (JSON Schema v1)

Stored locally under `~/Library/Application Support/Lyre/macros/<uuid>.json` (atomic writes + versioned `schemaVersion`). Zero cloud, zero telemetry.

```jsonc
{
  "schemaVersion": 1,
  "id": "uuid",
  "name": "Open Timer in Raycast",
  "scope": {
    "kind": "systemFlow",          // "appAction" | "systemFlow"
    "lockedBundleID": null,        // set when locked to one app
    "missingAppPolicy": "launch",  // "notify" | "launch" | "abort"
    "windowRule": {
      "mode": "frontmost",         // "frontmost" | "any" | "titleContains" | "titleRegex"
      "value": null,
      "strictGuard": false         // if true, abort when title rule fails
    }
  },
  "trigger": {
    "hotkey": { "keyCode": 2, "modifiers": ["option", "command"] },
    "showInPalette": true
  },
  "execution": {
    "mode": "foreground",          // "foreground" | "silent"
    "silentVerdict": {
      "state": "ineligible",       // "untested" | "working" | "failed" | "ineligible"
      "reason": "Uses a keyboard shortcut and a floating overlay."
    },
    "restoreCursor": true,
    "restorePreviousApp": true,
    "privacyExcludeThumbnails": false
  },
  "health": {
    "lastRunAt": null,
    "lastSucceededAt": null,
    "failureCount": 0,
    "createdDisplayLayoutHash": "sha256..."
  },
  "steps": [
    {
      "id": "step-1",
      "kind": "keyShortcut",
      "keyCode": 49,
      "modifiers": ["command"],
      "label": "⌘Space",
      "overlayHint": {
        "expectedBundleID": "com.raycast.macos",
        "abortIfAlreadyVisible": true,
        "fallbackOpenURL": "raycast://"
      },
      "timeoutMs": 1500
    },
    {
      "id": "step-2",
      "kind": "waitForOverlay",
      "bundleID": "com.raycast.macos",
      "timeoutMs": 2000
    },
    {
      "id": "step-3",
      "kind": "click",
      "button": "left",
      "clickCount": 1,
      "modifiers": [],
      "actionSemantics": "click",    // "click" | "press" | "ensureOn" | "ensureOff"
      "target": {
        "bundleID": "com.raycast.macos",
        "isOverlay": true,
        "menuPath": null,
        "ax": {
          "role": "AXTextField",
          "subrole": null,
          "title": null,
          "description": "Search",
          "identifier": null,
          "expectedValue": null,
          "ancestorPath": ["AXWindow", "AXGroup"],
          "siblingIndex": 0,
          "anchor": null,            // { "role": "...", "text": "...", "relation": "sameRow" }
          "requiresManualAX": false
        },
        "visual": null,              // Reserved for v1.1: { patchRef, ocrText, isPreHoverCapture }
        "pinned": {
          "anchorEdge": "topCenter", // 9-point anchor grid
          "offsetX": 0,
          "offsetY": 32,
          "normalizedX": 0.5,
          "normalizedY": 0.08,
          "recordedWindowWidth": 750,
          "recordedWindowHeight": 475
        }
      },
      "timeoutMs": 1500
    },
    {
      "id": "step-4",
      "kind": "textBlock",
      "value": "timer 5m",
      "isSecret": false,
      "inputMethod": "unicodeEvents", // v1 locked: never modifies clipboard
      "charDelayMs": 8
    }
  ]
}
```

*Supported `step.kind` values in v1:* `click`, `menuSelect`, `keyShortcut`, `textBlock`, `scroll`, `drag`, `openAppOrURL`, `waitForApp`, `waitForOverlay`, `waitForElement`, `delay`, `humanCheckpoint`.

---

## 7. Permissions (TCC) & Hotkey Reality

### Permission Matrix (Verified on macOS 26.6.2)

| Permission | Needed in v1? | Exact Reason | UX Strategy |
| :--- | :--- | :--- | :--- |
| **Accessibility** | **Yes** | `AXUIElement` inspection, window focus/title (`kAXTitleAttribute`), synthetic clicks/keys. | Guided deep-link to System Settings with live green checkmark when granted. |
| **Input Monitoring** | **No (macOS 26.6.2 verified!)** | Confirmed on standalone `Lyre.app` (`com.lyre.app`): `.defaultTap` captures global clicks, `⌘Space`, and typed text with **Accessibility = ON, Input Monitoring = OFF** (app not listed in Input Monitoring). **Relaunch caveat:** toggling Accessibility *while running* leaves `CGPreflightListenEventAccess()` stale at `false` until relaunch. | **1-permission v1 onboarding (Accessibility only) + 1-click Relaunch guard** when `AXIsProcessTrusted() && !CGPreflightListenEventAccess()`. Keep fallback messaging if macOS 14/15 tightens `.defaultTap`. |
| **Screen Recording** | **No** | Reserved for v1.1 Visual Match / optional thumbnails. | Zero prompt in v1. Step cards show crisp icon + semantic label instead of blank thumbnails. |

### Hotkeys & Conflict Honesty
- **Dynamic Carbon hotkeys (`RegisterEventHotKey`):** App-scoped Mode A hotkeys register when `targetBundleID` activates and unregister when it deactivates — zero Input Monitoring required for playback triggers, zero collisions outside that app.
- **Palette-first (no forced conflicting default):** Onboarding asks the user to pick **one** global shortcut for the searchable **App-Action Palette** (suggesting safe presets like `⌃⌥Space` or `⌥⇧Space`), rather than hardcoding `⌥Space` and colliding with Raycast/Alfred/Option-space typing.
- **Recorded keys vs. trigger hotkeys:** Inside a recording, Lyre captures literally whatever keys the user presses with zero blocking. Validation applies only when binding **Lyre's own trigger hotkeys**.
- **Conflict detection reality:** macOS offers **no public API** to enumerate global shortcuts owned by third-party apps (Raycast, Alfred, Rectangle, Discord). Lyre honestly checks: (1) Lyre's own macros, (2) known macOS system shortcuts (static table + `CopySymbolicHotKeys` + essentials like `⌘C`/`⌘V`/`⌘Tab`/`⌘Space`), and (3) target app menu bar shortcuts via AX (`kAXMenuItemCmdCharAttribute`).

---

## 8. Brand & UI Architecture (Clean Spatial Minimalism)

### Design Direction & Native Guardrails
- **Direction C — Spatial Minimalism (`LyreTheme.swift`):** Neutral/monochrome tonal surfaces (`canvasBackground`, `surfacePrimary`/`Elevated`/`Hover`/`Selected`), `1px` hairline dividers, and generous breathing room. Real macOS app icons (`AppIconCache.swift`) supply natural color; warm **amber/gold** (`accent`) is reserved strictly for primary actions, key indicators, and active states alongside status green (`liveGreen`) and vermilion (`vermilion`).
- **Tactile Controls & Interaction Hygiene:**
  - `LyreHostingView` clears `focusRingType = .none` across underlying AppKit controls (`NSButton`, `NSTextField`, `NSSwitch`, `NSScrollView`) and hides scrollers on embedded `NSScrollView`s (paired with `.noFocusRing()` and `.scrollIndicators(.hidden)`).
  - `CursorTrackingNSView` provides `pointingHand` cursors on enabled buttons and interactive rows (resetting cleanly to arrow when disabled or unmounted).
  - Stock gray SwiftUI `Picker`s and `.bordered` buttons are replaced with `LyreDropdownPillLabel` `Menu`s and `LyreActionButtonStyle` (`.primary`, `.secondary`, `.destructive`).
  - **Zero emojis and zero clock/bolt symbols** across UI copy and SF Symbols.
- **Geometric lyre-harp mark (`LyreMascot.swift`):** Symmetrical curved frame, yoke, and 3 strings rendered as an `18×18pt` monochrome template `NSImage` in the menu bar and as a reactive SwiftUI `Canvas` in UI surfaces (Idle · Watching · Replaying · Paused/Password Guard · Snag).
- **Brief, plain, zero-jargon copy** (max ~7 words per status line):
  - *Tier 1 AX* → **Smart Lock**
  - *Tier 3 Relative* → **Pinned Spot**
  - *Saved:* `"4 moves learned."`
  - *Failure:* `"Couldn't spot 'Export' — click it once."`
  - *Not:* `"AXUIElementCopyAttributeValue failed (-25200)."`
- **Pure AppKit Entry Point (`LyreApp.swift`):** Uses `@main enum LyreMain` (`NSApplication.shared` + `AppDelegate`, `.accessory` policy) rather than a SwiftUI `App` / `Settings { EmptyView() }` scene, eliminating SwiftUI's phantom `900×450` empty window on activation.
- **Borderless Floating Panel Rendering (`MaskedPanelFactory`):** Borderless panels (`PalettePanel`, `TextPromptPanel`, `OverlayAlertPanel`, `SnagNoticePanel`) embed `NSGlassEffectView` (`cornerRadius`, macOS 26+) or masked `NSVisualEffectView` (`maskImage`, macOS 14–15) inside a padded `MaskedPanelContainerView` (`shadowInset = 32`, `panel.hasShadow = false`) with a `CAShapeLayer` even-odd cutout `PanelShadowView`. Disabling `hasShadow` avoids macOS 26 WindowServer's thin rectangular outline around borderless glass panels while keeping curved shadows clear of the glass interior. Keyable floating panels override `canBecomeKey = true` without `canBecomeMain = true`.
- **Optional Audio Cues (`SoundManager.swift`):** Off by default across 3 slots (`Captured`, `Finished`, `Snag / Stop`). Supports built-in macOS `NSSound` choices plus user-uploaded audio files (`.wav`/`.aiff`/`.caf`/`.mp3`/`.m4a`, copied into `~/Library/Application Support/Lyre/sounds/`, warns if clip > 3s).

### v1 Surface Inventory
1. **Menu Bar Dropdown (`StatusItemController.swift`):** Lightweight native `NSMenu` attached directly to `NSStatusItem` (`NSMenuDelegate`, rebuilt dynamically on open) so macOS keeps auto-hidden menu bars pinned open until dismissed *(verified on macOS 26.6.2 that separate popovers fail to pin the bar)*. Keeps status, recording controls (`Record Move` / live Pause, Undo, Reset, Save, Discard), contextual `Lock Last Move to …`, `Open Palette…`, `Open Lyre Studio…`, `Setup & Sounds…`, and `Quit Lyre`; browsing/editing moves lives cleanly in Palette and Studio.
2. **Lyre Studio (`StudioWindow.swift`):** Unified master-detail workspace combining the saved-move library and visual workflow editor (`920×640` titled window with `.fullSizeContentView` transparent titlebar):
   - Smooth collapsible sidebar (`0.34s` toggle transition; left-aligned `Lyre` branding, adjacent `+` Record and `sidebar.left` collapse button; collapsed state shows `Lyre` + reopen toggle flush left), search, `All` / `App-Locked` / `Flows` tabs, app-grouped rows with quick Play on hover, and 2-click `Clear All`.
   - Detail canvas with Enter-to-save inline rename (`Return` commits trimmed name and clears focus), app identity + `text.cursor` indicator, Magic Bridge Lock banner, Spatial Cards (`TRIGGER & SPEED`, `SCOPE & WINDOW` with custom `Menu` dropdowns and `Smart` / `Exact` timing pills), drag-and-drop vertical workflow timeline with always-visible delay, `Ask before running`, `Re-target`, `↑`/`↓`, and Delete controls (with 2-piece capsule Re-target banner), plus `Dry Run` (gated to `hasVisibleClickTargets`), `Play`, `Duplicate`, and `Delete`.
3. **App-Action Palette (`PalettePanel.swift`):** Spotlight-style `520×392` masked floating launcher opened via the user's global hotkey: app icons, `"Active"` badge on frontmost-app locked moves, mini workflow step preview strip, `Studio` + `Record` footer actions, keyboard navigation (`↑↓`, `↵`, `⌘R` inline rename saving on `↵`, `Esc`), and two-step press-again-to-confirm move deletion (`⌘⌫` or trailing row trash button -> `Delete?` / `Confirm`).
4. **Floating Recording HUD (`RecordingHUD.swift`):** Detached `GlassCapsuleBackground` pills (isolated backdrop shadow behind `.hudWindow` blur without `GlassEffectContainer`, avoiding blur/ghosting): `[×]` Discard (closes without saving), `[↺]` Reset (clears captured steps & restarts timer cleanly in-session), `[✓]` Save & Finish, step-count progress ring, and elapsed timer with live target app icon; Pause/Resume and Undo micro-circles mount conditionally on hover; right-click menu mirrors all controls alongside global `⌃⌥⌘.` start/stop shortcut support.
5. **Live Semantic Ripples (`RippleOverlay.swift`):** Click-through per-display overlay converting Quartz `(x, y)` to AppKit coordinates to render pulsing numbered rings + semantic labels during recording.
6. **Setup & Sounds Window (`OnboardingWindow.swift`):** Compact `500×508` titled `SpatialCard` window (`[.titled, .closable]`, transparent adaptive titlebar): live Accessibility check + **1-click Relaunch Lyre** guard, Palette shortcut picker (`⌃⌥Space` / `⌥⇧Space` / `⌃⇧Space` / custom / Skip) with conflict checks, custom sound `Menu` pickers/upload, and hover-only tip.
7. **Prompts, Dry Run & Alerts (`TextPromptPanel.swift`, `OverlayAlertPanel.swift`, `SnagNoticePanel.swift`, `DryRunOverlay.swift`):**
   - `TextPromptPanel.swift` — masked floating panel shown **before Step 1 fires** when any `textBlock` has `promptBeforeRun == true`; in-memory `textOverrides` (empty skips typing) leave saved defaults untouched.
   - `OverlayAlertPanel.swift` — pre-flight prompt when a target overlay is already open (`Cancel` / `Run Anyway`).
   - `SnagNoticePanel.swift` — non-activating top-right floating toast surfacing playback snags/pauses with direct **Edit** link to Studio.
   - `DryRunOverlay.swift` — click-through per-display numbered beacons (`① → ② → ③`) connected by curved Bezier trails sweeping non-overlay click/drag targets with zero real clicks or keys.

---

## 9. Pre-Code Technical Spikes & Empirical Results

### Spike 1 Results (macOS 26.6.2, `arm64`, terminal host) — Completed (1 caveat open)

| Check | Result | Impact on v1 Design |
| :--- | :--- | :--- |
| `ScreenCapture=false` window titles | **Pass:** `kAXTitleAttribute` returned full Zen (`"YouTube"`) & Discord (`"<server> \| <channel>"`) titles; `kCGWindowName` was `nil`. | **Confirmed:** Zero Screen Recording permission needed in v1. |
| Raycast closed vs. open | **Closed:** `AXWindows=0`, `CG=0`. **Open:** `AXWindow`/`AXSystemDialog "Main Window"`, `CG layer=8 alpha=1.0 bounds=(360,130 750x64)`. | Pre-flight guard uses `CGWindowList` (exact Raycast PID, `alpha > 0.05`, size `>=200×40`) + AX confirm. |
| Non-activating `NSPanel` attribution | **Confirmed trap:** `frontmostApplication` stayed on the host terminal while Raycast received clicks & keys. Hit-test & focused AX returned Raycast accurately. | Mandatory hit-test PID + focused AX PID attribution. |
| Synthetic `⌘Space` (`hid`/`hid`) | **Pass:** Opened Raycast in **`102ms`**; pre-flight guard aborted cleanly when already open; synthetic `Esc` closed Raycast (`0` visible windows). | Default to `source=.hidSystemState`, `location=.cghidEventTap`. |
| Unicode typing (`8ms`/char) | **Pass:** `20/20` chars in **`251ms`**, clipboard untouched; `Tab` fired as real `keyCode 48` (opened Raycast AI). | Keep `unicodeEvents` exclusively; emit `Tab`/`Return` as separate shortcut/key steps. |
| System-wide `kAXFocusedUIElementAttribute` | **Major trap confirmed (both `.defaultTap` & `.listenOnly`):** Returned `cannotComplete(-25204)` on **every** keystroke while typing `"hi from raycast"` after `⌘Space` (and intermittently in the host terminal), while clicking Raycast first made it succeed. | Never trust system-wide focused AX inside tap callbacks alone; test async overlay `AXUIElement` query + track open `layer > 0` overlays via `CGWindowList` during recording. |
| Validated `.defaultTap` & `.listenOnly` | **Pass (terminal host):** Both created cleanly with `timeouts=0, userDisabled=0` (`defaultTap`: 30 keys, 5 flags; `listenOnly`: 5 keys, 8 flags). | Still verify `.defaultTap` with `Input Monitoring = OFF, Accessibility = ON` before locking onboarding copy. |
| Finder `AXWindows` when no window open | Returned `AXScrollArea` (`title=nil`) with `CG=0`. | Filter strictly to `role == "AXWindow"` and exact `bundleIdentifier`. |
| Autorepeat key events | Held Backspace emitted 17 `kc=51` events in `740ms`. | Inspect `.keyboardEventAutorepeat`; fold Backspaces into preceding `textBlock`. |

### Spike 2+3 Results (macOS 26.6.2, `arm64`, terminal host) — Completed (1 depth check open)

| Check | Result | Impact on v1 Design |
| :--- | :--- | :--- |
| Off-tap Raycast `focused` query | **100% Pass:** Both `systemWide.focused` and `raycastAppAX.focused` returned `AXTextField "Search for apps or commands…"` while Raycast stayed `OPEN(750×64 → 750×475 → 750×64)` and `frontmost` stayed on the host terminal. When closed, `raycastAppAX` returned `noValue(-25212)`. | `-25204` in Spike 1 was caused by querying `systemWide` **inside** the `CGEventTap` callback. Run all AX inspection off the tap thread! |
| Zen `AXEnhancedUserInterface` | **`-25208` lie:** Set returned `notImplemented(-25208)`, yet tree jumped **`6 → 361` nodes (`depth=14`, `116` interactive)** immediately at `t+0ms`, and dropped back to **`6` nodes** `+300ms` after setting `false`! | Ignore `set` return code; verify tree expansion. Lazy-enable + reset-to-`false` works cleanly on Zen. |
| Discord `AXManualAccessibility` | `true` → `success`, `AXPress` bumped `3 → 8` at `t+2000ms`, `false` reset cleanly to `3`. **Clipped at `maxDepth=14`** (`AXGroup:28` wrappers around `AXWebArea`). | Raise resolver max depth (e.g., 60+) & re-probe Discord in Spike 4 to inspect real inner nodes. Also wait up to ~2s on Chromium wake-up. |
| `AXIdentifier` coverage | **`0/361` in Zen, `0/34` in Discord.** | Tier 1 cannot rely on `AXIdentifier`; score on role/subrole/title/desc/breadcrumb/siblingIndex/anchor. |
| `AXPress` / `AXScrollToVisible` in Gecko | Zen exposes `AXPress` on **`358/361`** nodes and `AXScrollToVisible` on **`355/361`**. | Never treat `actions.contains(kAXPressAction)` alone as proof of a real button or Silent Mode support. |
| Menu bar paths & shortcuts | **100% `AXPress`** on Finder (`137`, `93` shortcuts), Zen (`119`, `44`), Discord (`50`, `26`), Raycast (`77`, `45`). | Menu bar path capture & AX shortcut conflict checks are rock-solid across all 4 archetypes. |
| Silent Mode (`silent-press` menu) | Finder `File > New Finder Window` returned `success`, opened window, **`focusStolen=false`** (host terminal stayed active). | Silent Mode works cleanly for native menu bar actions out of the box. |
| Silent Mode (`silent-press` `--match`) | **5/5 returned `AXError.success` with `focusStolen=false`, yet only 2/5 actually worked:** Zen `AXButton "Create"` (**worked**), Zen video `AXHeading` (**worked**). Discord `AXCheckBox "Mute"` (**failed silently**), Zen `AXComboBox "Search..."` (**failed silently**), Zen `AXGroup "Youtube"` (**no-op**). | **Critical proof:** `kAXPressAction` returning `.success` **is unreliable** — the 1-click **"Test in Silent Mode"** human verification probe is mandatory, never optional! Also confirms Discord's deep DOM *is* reachable when depth isn't capped at 14 (`findFirstMatchingElement` had no depth cap). |

### Spike 4 Results (macOS 26.6.2, `arm64`, terminal host) — Completed

| Check | Result | Impact on v1 Design |
| :--- | :--- | :--- |
| Kill switch (`double-Esc` & `⌃⌥⌘.`) | **Pass:** `double-Esc` aborted in **`59.67ms`** (`202ms` apart); `⌃⌥⌘.` aborted in **`82.80ms`**; survived `500ms` simulated stall (`93.51ms`). Chords echoed (`^[^[`, `^[[46;7u`) only because spike used `.listenOnly`. | Use **`.defaultTap`** on `SafetyMonitor` and **swallow** `⌃⌥⌘.` + the aborting 2nd `Esc` (pass 1st `Esc` through normally). |
| `eventSourceUserData` round-trip | **Pass:** `sawTagged=1 sawUntagged=0` (`0x4C595245`). | Self-event filtering via `eventSourceUserData` works cleanly on macOS 26.6.2. |
| Modifier-bleed guard (`hidSystemState`) | **Pass:** Tracked `Opt`, `Opt+Shift`, `Opt+Cmd`, `Cmd`; `Opt+Shift → CLEAN` took **`373ms`**. | Set modifier release wait budget to **`600ms`**. |
| Discord deep AX (`maxDepth=60`) | **Pass:** Baseline **`2,139` nodes (`212ms`, `maxDepth=33`)**, interactive controls sit at depth **`17–32`** (`252` buttons, `5` checkboxes). With `AXManualAccessibility=true`: **`2,496` nodes (`224ms`, `310` buttons, `8` checkboxes)**; reset to `false` succeeded. | Set resolver max depth to **>= 60** (`2,500+` nodes in ~220ms off-main-thread). |
| Discord `AXCheckBox "Mute"` / labels | `title=nil`, label in **`desc="Mute"`**, **`value=""` (empty string!)**, `id=nil`, `pathTail=AXGroup>AXGroup>AXGroup>AXCheckBox`. | Match `title ?? description`; enable `ensureOn`/`ensureOff` **only** when `kAXValueAttribute` parses as bool/int. |

### All 4 Pre-Code Technical Spikes & Standalone TCC Check Complete
Standalone `Lyre.app` (`com.lyre.app`) verified on macOS 26.6.2: `.defaultTap` captures global clicks, shortcuts, and typed text with **Accessibility = ON, Input Monitoring = OFF** (relaunch required once if Accessibility is toggled mid-session). Re-verify on macOS 14/15 before public launch.

---

## 10. Current Repository Structure

```text
lyrebird/
├── README.md              # Repository overview
├── lyrebird.md            # Baseline design specification
├── PROGRESS.md            # Engineering progress report
├── ARCHITECTURE.md        # Architecture specification & spike report
├── .gitignore             # Ignores .env, builds, spike binaries, logs
├── Spikes/                # Standalone macOS 26.6.2 feasibility probes
└── Lyre/                  # SwiftPM package (macOS 14.0+, Swift 6)
    ├── README.md
    ├── Package.swift
    ├── scripts/
    │   └── build-app.sh   # Build, stop old instance, ad-hoc sign, relaunch
    ├── Sources/
    │   ├── LyreCore/      # Hotkeys, Models, Playback, Recording, Safety, Storage, Targeting
    │   └── LyreApp/       # Audio, Design (AppIconCache/LyreMascot/LyreTheme), State, UI (StudioWindow, PalettePanel, etc.), LyreApp.swift
    └── Tests/
        └── LyreCoreTests/ # Unit tests (27/27 passing)
```
