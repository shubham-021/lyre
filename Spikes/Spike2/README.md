# Spike 2+3 — AX Tree, `AXManualAccessibility`, Overlay Focus & Silent Mode Test Sheet

Run from this directory in a terminal with Accessibility enabled. All commands except `silent-press` are read-only.

---

### Test 1 — Baseline AX Tree Depth & Quality
```bash
./spike2 tree-probe
```

### Test 2 — `AXManualAccessibility` & `AXEnhancedUserInterface` Warm-Up Latency
```bash
./spike2 manual-ax-test com.hnc.Discord --attr manual --reset-after
./spike2 manual-ax-test app.zen-browser.zen --attr enhanced --reset-after
```

### Test 3 — Direct Raycast `appAX.focused` vs `systemWide.focused` (Outside CGEventTap)
During the 12 seconds: press `⌘Space`, type a few letters without clicking, then press `Esc`.
```bash
./spike2 raycast-focused-probe 12
```

### Test 4 — Menu Bar Path & Shortcut Discovery
```bash
./spike2 menubar-probe
```

### Test 5 — Silent Mode (`kAXPressAction`) Without Stealing Focus
```bash
./spike2 silent-press com.apple.finder --menu "File > New Finder Window"
```
