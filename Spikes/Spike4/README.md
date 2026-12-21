# Spike 4 — Kill Switch, Self-Tag, Modifier-Bleed & Deep Discord AX Probe

Run from this directory. All commands are non-destructive (`self-tag-test` posts one harmless `mouseMoved` at the current cursor position).

---

### Test 1 — Kill Switch on Dedicated High-Priority Thread
Run once and abort with `double-Esc`, then again and abort with `⌃⌥⌘.`:
```bash
./spike4 kill-switch-test 15
```
Optional stall/timeout recovery check (press any normal key first, then `double-Esc`):
```bash
./spike4 kill-switch-test 15 --simulate-stall
```

### Test 2 — `eventSourceUserData` Self-Tag Round-Trip
```bash
./spike4 self-tag-test
```

### Test 3 — Modifier-Bleed Release Guard
Hold down `⌥⇧` (or `⌘⌥`) and release during the 10s window:
```bash
./spike4 modifier-bleed-test 10
```

### Test 4 — Deep Discord AX Probe (`maxDepth=60`) & `AXCheckBox "Mute"` Value Check
```bash
./spike4 discord-deep-probe
./spike4 discord-deep-probe --enable-manual --reset-after
```
