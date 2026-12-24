# Lyre — Engineering Progress Report

> Records architectural decisions, deviations from the baseline specification ([lyrebird.md](./lyrebird.md)), spike test results, and milestone status.

---

## Status

- **Stage:** Milestone 2b + Direction C Spatial Minimalism UI Refresh (`StudioWindow`, `NSGlassEffectView` borderless shadow panels, streamlined `NSMenu`, Palette 2-step delete & `⌘R` inline rename, HUD Discard/Reset/Save + global `⌃⌥⌘.`, hidden scrollbars — `27/27` tests passing, `Lyre.app` built & ad-hoc signed)
- **App Name:** **Lyre** *(working public name — see naming note in Risk Register below)*
- **Target Audience:** Everyday Mac users eliminating repetitive tasks (zero-scripting, zero-jargon)
- **Dev / Test Environment:** macOS 26.6.2 (`arm64`) — **Xcode 27.3**, **Swift 6.4.4**, SDK `MacOSX27.3.sdk`
- **Deployment Floor:** macOS 14.0+ (Sonoma)
- **Branch:** `main` *(local rename complete; remote default switch & `origin/master` delete pending on GitHub)*

---

## Locked Decisions

| Date | Decision | Notes |
| :--- | :--- | :--- |
| 2026-12-21 | **Public v1 first, thorough testing cycle** | Ship a rock-solid, focused v1 and stress-test bugs before layering advanced features. |
| 2026-12-21 | **App name set to `Lyre`** | Short 4-letter identifier replacing `Lyrebird` in application code. *(Open consideration: spoken homophone with "liar" and common dictionary term for domain/SEO prior to public distribution.)* |
| 2026-12-21 | **Primary v1 workflows** | (1) Simple multi-click sequences (*click here → click here*), (2) Full cross-app / overlay flows (e.g., `⌘Space` → click Raycast search → type text → click result). |
| 2026-12-21 | **Focused v1 scope** | **In v1:** Tier 1 AX targeting + Tier 3 window-relative edge-anchored fallback, Smart Replay, single unified recorder, opt-in Silent Mode (background) with 1-click live test, Palette-first UX, Self-Heal re-target. **Deferred to v1.1+:** Tier 2 Vision/OCR template matching, Exact Replay (raw mouse trajectories). |
| 2026-12-21 | **Brand Direction: Option B — "Living Mimic"** | Expressive minimal mascot in menu bar + warm, brief human copy + tactile UI + optional subtle sound ticks. Guardrail: sleek geometric craft, never cheesy/childish Clippy energy. |
| 2026-12-21 | **Pre-flight overlay guard (no silent skip)** | If a macro starts by opening an overlay (e.g., Raycast via `⌘Space`) and it is **already open**, abort before firing and prompt the user (*"Raycast is already open — close it and try again"* + optional **Run Anyway**). Never silently skip into an unknown sub-screen. |
| 2026-12-21 | **Clipboard-safe typing only (`unicodeEvents`)** | Never touch the user's clipboard for `textBlock` replay in v1. Emit paced Unicode events (~5–12ms/char); translate `Return`/`Tab` into real `keyCode` events. |
| 2026-12-21 | **Trigger UX vs. recorded keys** | Keys recorded *inside* a macro accept anything with zero blocking. Lyre's own **Palette trigger** is picked during onboarding (no hardcoded conflicting default) with safe presets; warn on Lyre duplicates, known macOS system chords, and target-app menu shortcuts. Stop/Kill switch: `double-Esc`, `⌃⌥⌘.`, or HUD Stop button. |
| 2026-12-21 | **Living Mimic concrete visual defaults** | Option B **geometric lyre-harp mark** (`18×18pt` monochrome template in menu bar, 3 pulsing strings in active states), adaptive dark graphite / frosted alabaster surfaces, warm **amber/gold** primary accent (replaced teal-emerald on 2026-12-24), status green (`Ready`/`Healthy`/`Allowed`), vermilion (`Stop`/`Snag`/`Delete`), crisp `LyreKeycap` badges. Optional sound cues **off by default** using built-in macOS `NSSound` or user-uploaded short clips (3 slots: `Captured`, `Finished`, `Snag / Stop`). |
| 2026-12-21 | **1-permission TCC onboarding (macOS 26.6.2 verified)** | Grant **Accessibility** only (zero Input Monitoring prompt, zero Screen Recording prompt). Include a **1-click Relaunch Lyre** guard when `AXIsProcessTrusted() && !CGPreflightListenEventAccess()`. Re-check macOS 14/15 before public launch. |
| 2026-12-24 | **"Ask before running" on typing steps** | Opt-in `promptBeforeRun` toggle per `textBlock` step. Prompts *before Step 1 fires* (so floating overlays aren't dismissed) with recorded defaults pre-filled and highlighted; overrides run in-memory without mutating saved defaults, empty clears skip typing. |
| 2026-12-24 | **Skip launcher sub-page state detection in v1** | Decided not to auto-reset or detect Raycast sub-pages left open from earlier sessions (users can manage Raycast's *Pop to Root Search* preference directly). Avoids heuristic misfires in v1. |
| 2026-12-24 | **Native `NSMenu` for menu bar dropdown** | Replaced custom `NSPanel` / `MenuBarExtra(.window)` popover with `NSStatusItem.menu` (`NSMenuDelegate`) so macOS pins an auto-hidden menu bar open until dismissed. Kept pure AppKit `@main enum LyreMain` (eliminates SwiftUI's phantom `900×450` `Settings` window). |
| 2026-12-21 | **Repo layout & source of truth** | All implementation lives in `lyrebird/`. Architectural specifications and status reports are maintained in `ARCHITECTURE.md` and `PROGRESS.md`, while `lyrebird.md` remains the baseline design specification. |

---

## Deviations vs. Baseline `lyrebird.md`

Architectural revisions established during engineering review:

1. **Pull Tier 1 AX into v1** (original draft left Phase 1 as Tier 3 coordinates only, which breaks on reflows/sidebars).
2. **Defer Tier 2 Vision/OCR & Exact Replay to v1.1+** to avoid Screen Recording prompts (and macOS periodic re-prompts), hover-state capture bugs, DPI/theme fragility, and bloated raw-path logs.
3. **Never rely on `NSWorkspace.frontmostApplication` for event attribution** — floating non-activating `NSPanel` overlays like Raycast/Spotlight receive clicks and keys while the previous app stays "frontmost." Attribute via hit-tested PID and focused AX element PID.
4. **Single `Esc` cannot stop recording** — users press `Esc` inside Raycast/Spotlight/dialogs. Use double-`Esc`, `⌃⌥⌘.`, or the HUD Stop button.
5. **Empirical TCC validation** — verified Accessibility vs. Input Monitoring behavior directly on macOS 26.6.2 (`.defaultTap` captures clicks and keys with Accessibility enabled and Input Monitoring omitted) rather than relying on static OS assumptions. Window titles use `kAXTitleAttribute` (zero Screen Recording needed).
6. **Add mandatory `AXUIElementSetMessagingTimeout`** — synchronous AX IPC hangs on beachballing apps; never call AX on `@MainActor`.
7. **Interrupt detection applies to Foreground only** — never pause Silent/Background runs when the user moves the mouse or types.
8. **Hotkey conflict honesty** — macOS exposes no public API to inspect Raycast/Alfred/Discord global shortcuts; detect only Lyre macros, known macOS system shortcuts, and target-app menu shortcuts.
9. **Plain-language UI terminology** — map Tier 1 → *Smart Lock*, Tier 3 → *Pinned Spot*, Background → *Silent Mode*, Checkpoint → *Pause for me*.
10. **Add 1-click "Re-target this step" (Self-Heal)** + **Menu bar path capture** + **idempotent checkbox states** + **window-title safety guards** into Schema v1.

---

## Milestone & Engineering Report

- [x] Audited [lyrebird.md](./lyrebird.md) for macOS TCC constraints, roadmap dependencies, and UI complexity.
- [x] Defined v1 feature scope, primary workflows, application naming (`Lyre`), and visual identity (`Living Mimic`).
- [x] Specified overlay pre-flight guards, clipboard-free Unicode typing, onboarding Palette hotkey selection, sound cues, and progressive TCC strategy.
- [x] Verified local build toolchain (`macOS 26.6.2`, `arm64`, Swift 6.4.4 / Xcode 27.3).
- [x] Established `PROGRESS.md` and [ARCHITECTURE.md](./ARCHITECTURE.md) as the engineering progress report and architecture specification.
- [x] **Spike 1 run on macOS 26.6.2 (terminal host: `AX=true`, `ListenEvent=true`, `PostEvent=true`, `ScreenCapture=false`).** Results logged in [ARCHITECTURE.md](./ARCHITECTURE.md#9-pre-code-technical-spikes--empirical-results).
  - **Proven:** `kAXTitleAttribute` reads Zen & Discord window titles with **zero Screen Recording** (`cgName=nil`).
  - **Proven:** `frontmostApplication` stays on the host terminal even when Raycast is open, clicked, and receiving keystrokes — hit-test PID + focused AX PID is mandatory.
  - **Proven:** Raycast closed (`AXWindows=0`, `CG=0`) vs. open (`AXSystemDialog "Main Window"`, `layer=8`, `750x64` compact bar).
  - **Proven:** Synthetic `⌘Space` (`source=hid`, `location=hid`) opened Raycast in **102ms**; pre-flight abort worked; synthetic `Esc` closed it cleanly.
  - **Proven:** Unicode typing delivered **20/20 chars in 251ms** at `8ms`/char, clipboard untouched; `Tab` fired as real `keyCode 48` (triggered Raycast AI).
  - **4 new bugs caught:** (1) System-wide `kAXFocusedUIElementAttribute` returned `-25204` on **every keystroke** of `"hi from raycast"` in both `.defaultTap` and `.listenOnly` (when opened via `⌘Space` without clicking) and intermittently in the host terminal — clicking Raycast first made it succeed, requiring queries outside the tap callback, direct overlay `AXUIElement` inspection, and `CGWindowList` tracking for visible `layer > 0` overlays; (2) Finder's Desktop appears as `AXScrollArea` in `AXWindows`; (3) held keys emit `autorepeat` bursts (`kc=51` × 17 in 740ms) — check `keyboardEventAutorepeat` and fold Backspaces in `textBlock`; (4) Raycast grows downward from `750×64` to taller results — top-anchor overlay Pinned Spots.
  - **Verified `.defaultTap` & `.listenOnly` cleanly:** Both succeeded with `timeouts=0, userDisabled=0` (`defaultTap`: 30 keys, 5 flags; `listenOnly`: 5 keys, 8 flags).
  - **Follow-up identified:** Host terminal already held `ListenEvent=true` (Input Monitoring ON) — `.defaultTap` key capture with Accessibility ON and Input Monitoring OFF remained to be verified in a standalone bundle (completed below).

---

- [x] **Spike 2+3 run on macOS 26.6.2 (terminal host).** Results logged in [ARCHITECTURE.md](./ARCHITECTURE.md#spike-23-results-macos-2662-arm64-terminal-host--completed-1-depth-check-open).
  - **Root cause (`-25204`):** Off-tap `systemWide.focused` and direct `raycastAppAX.focused` both worked **100%** (`AXTextField "Search for apps or commands…"`). `-25204` in Spike 1 came from querying `systemWide.focused` inside the `CGEventTap` callback itself — AX resolution must run off the tap thread.
  - **Zen (`app.zen-browser.zen`) `AXEnhancedUserInterface` quirk:** Setting `true` returned **`notImplemented(-25208)`** yet **immediately expanded** the tree from `6` nodes (`depth=3`) → `361` nodes (`depth=14`, `116` interactive, `355` `AXScrollToVisible`). Resetting to `false` also returned `-25208` yet **collapsed it back to `6` nodes** cleanly — verify tree size rather than gating on the return code.
  - **Discord (`com.hnc.Discord`) catch:** `maxDepth=14` cut off right at `AXWebArea` (`AXGroup:28` wrappers, `withID=0`), and `AXManualAccessibility=true` succeeded + reset cleanly to `false` (`AXPress: 3 → 8` at `t+2000ms`), motivating the `maxDepth=60` probe in Spike 4.
  - **Zero `AXIdentifier`s** in both Zen (`0/361`) and Discord (`0/34`) — confirms anchor/role/title/breadcrumb scoring is mandatory.
  - **Gecko `AXPress` false-positive risk:** Zen advertises `AXPress` on `358/361` nodes (`AXScrollToVisible` on `355/361`) — `actions.contains(kAXPressAction)` alone does not guarantee an interactive button or Silent Mode support.
  - **Menu bar + Silent Mode proven:** 100% of menu items across Finder (`137`), Zen (`119`), Discord (`50`), and Raycast (`77`) exposed `AXPress` and shortcut metadata (`kAXMenuItemCmdChar`). `silent-press com.apple.finder --menu "File > New Finder Window"` opened a Finder window with **`focusStolen=false`**.
  - **Silent Mode `--match` false-success proof (5/5 returned `.success`, only 2/5 worked):** Zen `AXButton "Create"` and a video `AXHeading` **worked** without stealing focus; Discord `AXCheckBox "Mute"`, Zen `AXComboBox "Search..."`, and Zen `AXGroup "Youtube"` **silently did nothing**. This confirms `AXError.success` is insufficient without live verification (and that Discord's deep DOM *is* reachable past depth 14 when uncapped).

---

- [x] **Spike 4 run on macOS 26.6.2 (terminal host) — ALL 4 spikes complete!** Results logged in [ARCHITECTURE.md](./ARCHITECTURE.md#spike-4-results-macos-2662-arm64-terminal-host--completed).
  - **Kill switch proven:** Dedicated high-priority thread caught **`double-Esc` (`202ms` apart → `59.67ms` abort)**, **`⌃⌥⌘.` (`82.80ms` abort)**, and survived a `500ms` simulated stall (`93.51ms` abort). *Production fix:* use **`.defaultTap`** on `SafetyMonitor` and swallow `⌃⌥⌘.` + the aborting 2nd `Esc` so chords don't echo/leak into apps (`^[[46;7u` / `^[^[`).
  - **`eventSourceUserData` round-trip = PASS:** `sawTagged=1 sawUntagged=0` (`0x4C595245`).
  - **Modifier-bleed guard = PASS:** `CGEventSource.flagsState(.hidSystemState)` tracked exact chord release transitions (`48ms` – `373ms`). Raise release-wait budget to **`600ms`**.
  - **Discord deep AX (`maxDepth=60`) = PASS:** Real controls sit at depth **`17–32`** (not `<=14`!): baseline `2,139` nodes (`252` buttons, `5` checkboxes, `212ms`) → with `AXManualAccessibility=true`: `2,496` nodes (`310` buttons, `8` checkboxes, `224ms`).
  - **2 new Electron catches:** (1) `AXCheckBox "Mute"` / `"Deafen"` return **empty string `""`** for `kAXValueAttribute` — enable `ensureOn`/`ensureOff` *only* when `kAXValueAttribute` parses as a real bool/int! (2) Almost all Discord buttons expose their label in **`kAXDescriptionAttribute`** with `title=nil` and `id=nil`.

---

- [x] **Milestone 1 Complete — `LyreCore` + minimal `LyreApp` + `build/Lyre.app` built and tested!**
  - Scaffolded SwiftPM package at `Lyre/` (opens directly in Xcode 27.3 / Swift 6.4.4, targets **macOS 14.0+**).
  - Implemented `LyreCore`: `MacroSchema` (Schema v1), `MacroStore` (atomic JSON + future-version guard + 1-click `retargetStep`), `TargetGeometry` (9-point edge anchors + top-edge overlay lock), `EventCoalescer` (unified clicks/keys, Backspace folding, `Tab`/`Return` kept discrete, `⌘Space` Raycast pre-flight hint, secure-input pause, Magic Bridge `suggestAppLock`), `AXHelpers` (`title ?? desc`, strict `AXValue` bool parsing, `AXWindow` filter, exact bundleID matching, menu bar paths/shortcuts, `-25208`-tolerant lazy AX wake-up), `TargetResolver` (depth `>=60`, anchor disambiguation, `AXScrollToVisible`, VoiceOver-safe flag reset with `100/200/400ms` settle), `SafetyMonitor` (dedicated RT thread, `.defaultTap` swallowing `⌃⌥⌘.` & 2nd `Esc`, `InputLedger` flush, Foreground-only user interrupts, `600ms` modifier-bleed guard), `RecorderEngine` (off-tap AX attribution), `PlaybackEngine` (pre-flight overlay abort guard, Unicode typing, Smart Waits, Silent Mode probe), and dynamic Carbon `HotkeyManager` + honest conflict checker.
  - Built minimal `LyreApp` menu bar shell + `scripts/build-app.sh` producing ad-hoc-signed `Lyre/build/Lyre.app` (`LSUIElement=true`, `com.lyre.app`).
  - **12/12 `LyreCoreTests` passing** (0 failures, 0 warnings).

---

- [x] **Real-world M1 Smoke Test & 5 Bug Fixes (14/14 tests passing):**
  - Inspected all 11 saved macros in `~/Library/Application Support/Lyre/macros/` and caught **5 exact root causes**:
    1. **Discord Soundboard clicks landed dead-center:** Electron had `AXManualAccessibility=false`, so hit-test returned the giant whole-window `AXWebArea` — replay matched `AXWebArea` and clicked its `midX/midY`! *Fix:* reject `AXWebArea`/`AXScrollArea`/`AXWindow`/elements >70% of window from Smart Lock (both capture & replay), and briefly wake `AXManualAccessibility` on `AXWebArea` hit-test.
    2. **All 11/11 macros ended with a leaked `KEY Esc` (closed Raycast 32ms after typing `"calc"`!):** `Esc #1` of `double-Esc` stop was recorded before `Esc #2` stopped recording. *Fix:* `RecorderEngine.trimTrailingEsc` strips the leaked `Esc #1` on `double-Esc` stop.
    3. **Raycast `"calc"` raced open animation:** `waitForOverlay` returned when `CGWindowList` appeared before `AXTextField` took focus. *Fix:* wait until overlay's `kAXFocusedUIElementAttribute` succeeds + `60ms` settle.
    4. **GitHub search bar recorded unlabeled `AXGroup` (`minScore = 22` matched random `AXGroup`!) & raced tab switch:** *Fix:* promote unlabeled `AXGroup` up to compact labeled parent control (`AXButton`), reject unlabeled non-interactive roles from Smart Lock, raise fallback `minScore` to `50`, and add smart **window-title change wait** between tab/page clicks.
    5. **Stray `com.lyre.app` attribution + false `failureCount`:** Dismiss Lyre popover when recording starts, ignore non-launcher keystrokes inside Lyre, and stop incrementing `failureCount` on safety pauses (`overlayAlreadyOpen`, `aborted`).
  - **Known Smart Replay boundary logged:** Hover-revealed chrome (Zen **compact mode** auto-hidden sidebar) isn't triggered because Smart Replay skips cursor movement. **v1 decision:** defer cursor-movement/hover-reveal replay to avoid window-resize fragility and display a plain-language warning instead.
- [x] **Last open TCC question CLOSED on macOS 26.6.2 (`Lyre.app` standalone bundle):**
  - Confirmed empirically: with **Accessibility = ON** and **Input Monitoring = OFF** (never granted, never prompted), `.defaultTap` captured global clicks, `⌘Space`, Raycast typing, Zen typing, Discord keys, `double-Esc`, and `⌃⌥⌘.` cleanly!
  - **Consumer onboarding win:** Lyre v1 needs **1 single permission (Accessibility)** — zero Input Monitoring prompt, zero Screen Recording prompt! *(Verify on macOS 14/15 before public launch.)*
- [x] **Milestone 1 Speed & Dropdown Polish (17/17 tests passing):**
  - Fixed `1,500ms` × N spin bug when `target.ax == nil` (Pinned Spots now resolve instantly in `0ms`).
  - Fixed redundant `180ms` `ensureWindowRaised` sleep when target app is already active/unminimized.
  - Added `recordedDelayMs` capture + backwards-compatible `timingMode` (`smart` vs `recorded` exact timeline) + bolt/clock icon toggle, per-move trash delete, scrollable full list, and inline 2-click `Clear All`.
- [x] **Discord Soundboard & Click-Multiplication Fixes + Hover-Only UI Warning:**
  - Removed `AXRow`/`AXCell` from Smart Lock (`interactiveRoles` → `nonLockableContainerRoles`) so Electron multi-column rows never get clicked at `midX/midY` (which hit the middle sound tile instead of the clicked tile).
  - Expanded `AXManualAccessibility` wake-up in `captureFingerprint` to cover `AXWebArea`, `AXRow`, and `AXCell` (kept awake through `buildAXFingerprint`, reset in `defer`), plus bounded child drill-down to the smallest interactive child containing `screenPoint`.
  - Fixed `PlaybackEngine.postClick` multiplying rapid taps (`1+2+3=6`, `1+..+6=21`): emits strictly **1** physical click per recorded `mouseDown` step and forwards `clickCount` via `.mouseEventClickState`.
  - **Hover-only UI decision (v1):** Deferred cursor-movement / hover-reveal replay (e.g., Zen compact mode auto-hidden sidebar) to avoid window-resize fragility; added a plain-language warning under Record Move instead.

---

- [x] **Milestone 2a Built — Living Mimic Identity, HUD, Ripples, Palette & 1-Permission Onboarding (19/19 tests passing):**
  - **Mid-session TCC relaunch catch:** Confirmed on macOS 26.6.2 that toggling Accessibility while Lyre is already running flips `AXIsProcessTrusted()` to `true` immediately, leaving `CGPreflightListenEventAccess()` stale at `false` until relaunch (breaking `double-Esc`/`⌃⌥⌘.`). Onboarding & popover now detect `AX && !ListenEvent` and surface a **1-click Relaunch Lyre** action; obsolete `Input Monitoring` row removed.
  - **Mascot & Surfaces:** Option B geometric lyre-harp mark (`18×18pt` monochrome template in menu bar + reactive Idle/Watching/Replaying/Paused/Snag SwiftUI view) with teal-emerald / amber / vermilion semantic tokens.
  - **Audio cues (off by default):** Built-in macOS `NSSound` choices + custom file upload (`.wav`/`.aiff`/`.caf`/`.mp3`/`.m4a`, copied to `~/Library/Application Support/Lyre/sounds/`, >3s duration warning) across 3 slots (`Captured`, `Finished`, `Snag / Stop`).
  - **Surfaces added:** 1-Permission Guided Onboarding (Accessibility + relaunch guard + Palette shortcut picker with presets `⌃⌥Space`/`⌥⇧Space`/`⌃⇧Space`/custom/Skip + sounds + hover-only warning), draggable non-activating Floating Recording HUD (live app chain, Pause/Resume, Undo, explicit **Stop**), click-through Live Semantic Ripples, Spotlight-style App-Action Palette (active-app locked moves first, keyboard nav), and upgraded Menu Bar Popover.
  - **Recorder bug fixed:** Drag replacement now matches the originating click UUID instead of blindly popping the last `.click` entry.
- [x] **M2a Native UI Polish, Inline Naming & Repo Prep (19/19 tests passing):**
  - Removed nested rounded borders & card soup: kept native `MenuBarExtra(.window)` chrome (no inner frame), switched `Lyre Setup` to a standard titled macOS window (`styleMask: [.titled, .closable]`, fixing traffic-light overlap) with flat hairline-divided rows on a unified translucent background, and added `MaskedPanelFactory` (`NSVisualEffectView.maskImage` + `invalidateShadow()`) so floating HUD & Palette have clean rounded shadows with no rectangular ghost box.
  - Added `LyreKeycap` styling and **inline move renaming** (`renameMacro(id:to:)` + pencil button on every saved move row, `↵` saves, `Esc` cancels).
  - Updated `Lyre/scripts/build-app.sh` to build first, stop any running `Lyre` instance, replace/ad-hoc-sign `build/Lyre.app`, and relaunch automatically.
  - Sanitized repo (no personal/system data, trimmed narration comments), added `.gitignore` (excluding `.env`, build outputs, spike binaries, logs), added placeholder `README.md` and `Lyre/README.md` (no emojis).

---

- [x] **Safety Gate, Tiling-Manager & Popover-Delay Fixes (2026-12-24, verified live — 22/22 tests):**
  - **System & click-through overlay hazard fixed:** Persistent invisible full-screen system capture layers (e.g., `com.apple.screencaptureui`) and bundleless window-border / status-bar helpers tripped naive `CGWindowList` safety checks on every click. `verifySafetyGate` now runs AX hit-testing first (following real OS event routing) and filters ignored system overlays, bundleless helpers, and non-known-overlay floating chrome while keeping real blocking app windows caught.
  - **Off-screen parked window fix:** Tiling window managers park inactive workspace windows off-screen; `PlaybackEngine` now raises and waits for the target window to settle onto a visible display *before* resolving click coordinates and running the safety gate.
  - **Smart Speed popover gap cap:** Preserves popover-open waits up to `1000ms` when moving >30pt to a new button after a >=500ms pause, keeping rapid same-spot taps capped at `250ms`.

---

- [x] **Milestone 2b Built — Step Editor, Ask Before Running, Self-Heal, Dry Run & Visible Alerts (24/24 tests passing):**
  - **`LyreCore`:** Backwards-compatible `TextBlockStep.promptBeforeRun` (`default false`), `PlaybackOptions.textOverrides` (empty string skips typing cleanly), `MacroStore.duplicate(id:)` (clears hotkey + health), `RecorderEngine.startSingleClickCapture` (swallows down/up outside cancel banner for 1-click Re-target), and `PlaybackEngine.previewDryRun` (non-destructive resolution reporting workspace/overlay status).
  - **`StepEditorWindow.swift`:** Standard titled resizable window with flat hairline dividers (no card soup): inline rename (debounced save), Lock-to-App toggle + missing-app policy, Window Title Safety Guard (`titleContains` + `strictGuard`), hotkey recorder with honest conflict checks, Smart/Recorded timing picker, **Silent Mode live probe** (*"Did that work without switching apps?"* verdict), step timeline (`↑`/`↓` reorder, delete, editable wait delay, `textBlock` default + **Ask before running** toggle, **1-click Re-target**), and footer (**Dry Run**, **Duplicate**, 2-click **Delete**, **Play**). Entry points wired in `PopoverView` and `PalettePanel` (`⌘E`).
  - **`TextPromptPanel.swift`:** Masked floating panel shown **before Step 1 fires** whenever any typing step has `promptBeforeRun == true`; defaults pre-filled & selected, `↵` runs with in-memory overrides, `Esc` cancels cleanly, empty skips typing. Small `text.cursor` badge shown in Popover & Palette.
  - **`OverlayAlertPanel.swift`:** Clean prompt when a launch overlay (e.g., Raycast) is already open (**Cancel** / **Run Anyway**).
  - **`SnagNoticePanel.swift`:** Non-activating floating snag/pause notice shown after the popover closes so errors aren't silently hidden, with direct **Edit** button.
  - **`DryRunOverlay.swift`:** Click-through numbered beacons (`① → ② → ③`) with connecting dashed trail and top banner showing target tiers/issues with zero real clicks or keys.

---

- [x] **M2b Polish, UI Refresh & Menu Bar Fixes (2026-12-24 — 25/25 tests passing):**
  - **Dry Run gated to visual screen clicks (`hasVisibleClickTargets`):** Disabled on overlay-only, menu-only, and keyboard-only moves; `DryRunOverlay` sweeps actual click/drag targets instead of empty banners.
  - **Adaptive machined-glass theme:** Removed teal-emerald; switched to dynamic warm **amber/gold** primary accent, status green (`liveGreen`), and vermilion (`vermilion`) with matte dark-graphite / frosted-alabaster tints, `lyreWell` containers, `1px` top-lit specular rims, and `GlassCapsuleBackground`.
  - **Lean 3-piece detached Recording HUD:** Split single wide toolbar into 3 floating micro-capsules (`[×]` Stop, `[○ count]` animated ring badge, `[◷ timer |||]` elapsed timer + drag grip); hovering reveals Pause/Resume and Undo micro-circles without shifting resting geometry (also available via right-click and menu bar). Matching 2-piece capsule used for Re-target banner.
  - **Phantom window fix:** Replaced SwiftUI `App` / `Settings { EmptyView() }` with pure AppKit `@main enum LyreMain`, eliminating the hidden `900×450` empty window spawned on activation.
  - **Auto-hidden menu bar fix:** Tested a sculpted `NSPanel` + invisible `1×1` `alpha=0` `NSPopover` anchor — WindowServer still hid the auto-hidden menu bar on macOS 26.6.2 once focus moved off the bar. Switched `StatusItemController.swift` to a native `NSMenu` (`NSMenuDelegate`, app-grouped `sectionHeader`s, 1-click Play, `Manage Moves ▸` submenu for Edit/Timing/Duplicate/Delete/Clear All); removed `PopoverView.swift` and dead popover-shape helpers.

- [x] **Direction C Spatial Minimalism UI Refresh (2026-12-24 — 26/26 tests passing):**
  - **Unified `StudioWindow.swift` (replaced `StepEditorWindow.swift`):** Built collapsible-sidebar master-detail Studio (`0.34s` toggle transition; left-aligned `Lyre` branding + adjacent `+` Record / sidebar controls; search & `All`/`App-Locked`/`Flows` filters; app-grouped rows with real macOS app icons via `AppIconCache.swift` and hover Play; Spatial Cards for Trigger & Scope with custom `Menu` dropdown pills; connected drag-and-drop workflow timeline with always-visible step controls).
  - **Focus-ring, cursor, & HUD clarity fixes:** Eliminated system accent focus borders via `LyreHostingView` (`focusRingType = .none`) + `.noFocusRing()`, added `CursorTrackingNSView` pointing-hand cursor handling on interactive controls, replaced generic SwiftUI pickers/buttons with `LyreDropdownPillLabel` / `LyreActionButtonStyle`, removed clock/bolt symbols and outer mascot `.watching` ring, tightened `OnboardingWindow` (`500×508`, no extra top gap/Ready pill), and dropped `GlassEffectContainer` + timer grip bars from `RecordingHUD` (isolating drop shadows behind `.hudWindow` blur with conditional Pause/Undo mounting).
  - **macOS 26 borderless panel outline fix:** Kept `NSGlassEffectView` (`cornerRadius`) inside `MaskedPanelContainerView` (`shadowInset = 32`) + even-odd `CAShapeLayer` `PanelShadowView` with `panel.hasShadow = false` across `PalettePanel`, `TextPromptPanel`, `OverlayAlertPanel`, and `SnagNoticePanel`, eliminating Tahoe's thin rectangular borderless window outline; kept keyable panels `canBecomeKey = true` without `canBecomeMain`.
  - **Streamlined Menu Bar, Palette Delete & Focused UI:** Removed Silent Mode UI rows/tags from `StudioWindow` and `PalettePanel` (retaining `LyreCore` support), streamlined `StatusItemController` into a lightweight `NSMenu` (moving per-action lists/management to Studio & Palette), and added two-step press-again-to-confirm move deletion (`⌘⌫` / row trash -> `Delete?` / `Confirm`) right inside `PalettePanel`.
  - **Recording HUD Controls, Global `⌃⌥⌘.`, Inline Palette Rename & Hidden Scrollbars (`27/27` tests passing):** Added `[×]` Discard, `[↺]` Reset (`RecorderEngine.resetCapturedSteps()`), and `[✓]` Save controls to `RecordingHUD` and matching `NSMenu` items; registered global `⌃⌥⌘.` in `HotkeyManager` (unregistering Carbon hotkeys while suspended during recording, playback, and re-target); replaced Palette `⌘E` with inline `⌘R` move renaming (saving on `↵` with optimistic updates and `Esc` cancellation); fixed Studio move-name `Return` to commit, trim, and exit focus cleanly; and hid scrollbars across all windows and panels.

---

## Next Step — Full Live Verification & Pre-Release Prep

1. Live-test the refreshed M2b Studio & Spatial UI in `Lyre/build/Lyre.app`:
   - **Lyre Studio** (sidebar collapse/expand transition, search & filters, inline rename, `↑`/`↓`/drag reorder, delay edits, Lock-to-App, Window guard, shortcut recorder, `Dry Run`, `Duplicate`, 2-click `Delete`, `Play`).
   - **App-Action Palette** (`520×392` borderless glass shadow with zero rectangular outline, app icons & `Active` badge, mini step preview strip, `⌘R` inline rename saving on `↵`, 2-step `⌘⌫` / trash Delete with `Esc` cancel, `Studio` & `Record` footer actions).
   - **Ask before running** (`text.cursor` icon, prompt before Step 1, `↵` default, override without mutating default, empty skips typing, `Esc` cancels).
   - **1-click Re-target** (swallowed down/up, 2-piece capsule banner, `Esc` cancel).
   - **Dry Run** (disabled on Raycast/keyboard/menu moves; numbered beacons + curved Bezier trails on Discord/Zen/Finder + workspace warning).
   - **Overlay Alert** (Raycast already open) and **Snag Notice** (with **Edit** action opening Studio).
   - **3-piece HUD** (resting center alignment, active app icon in timer capsule, hover Pause/Undo, Dark/Light contrast) and long-text typing speed (`100–500` chars).
2. **Release Preparation Backlog:** Verify `.defaultTap` without Input Monitoring on macOS 14/15, add Launch at Login (`SMAppService`), configure Developer ID signing + notarization + Sparkle updates, finalize branding/domain decision, and evaluate optional v1.1 Screen Recording Visual Match.

---

## Open Items

- **Mid-flow obstacle behavior:** Determine whether unexpected mid-flow dialogs should abort or pause with **Resume / Stop**.
- **Long text typing throughput:** Benchmark `unicodeEvents` reliability and latency for 100–500+ character payloads across Raycast, Zen, and Discord without clipboard mutation.
- **Stop/Kill-switch ergonomics:** Validate `double-Esc` and `⌃⌥⌘.` ergonomics during live Raycast recordings alongside the HUD Stop button.
- **Branding review before public release:** Evaluate `"Lyre"` homophone (`"liar"`) and domain availability ahead of release packaging.

---

## Risk Register

- **Name collision / homophone:** `"Lyre"` sounds like `"Liar"` spoken aloud and competes with a common dictionary term in search/domain namespaces.
- **Ad-hoc signing resets Accessibility on rebuild:** Local ad-hoc builds generate a new CDHash per rebuild, resetting TCC Accessibility trust until signed with a persistent development certificate or Developer ID.
- **macOS 14/15 TCC parity:** `.defaultTap` key capture without Input Monitoring is verified on macOS 26.6.2; macOS 14/15 behavior still requires matrix verification before public release.
- **Electron/Web AX lag:** Enabling `AXManualAccessibility` can add `100ms–1s+` latency or degrade scrolling in Chromium/Electron apps if not reset cleanly when idle.
- **Code signing & notarization:** Direct consumer distribution requires Developer ID signing, notarization, and Sparkle auto-update configuration.
- **Liquid Glass / macOS 26 compatibility vs. macOS 14/15:** Preserve fallback rendering paths so translucent panels remain sharp across both macOS 26 and macOS 14–15.
