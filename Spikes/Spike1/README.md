# Spike 1 — Interactive Test Sheet (macOS 26.6.2)

Build from this directory:
```bash
swiftc -swift-version 6 -target arm64-apple-macosx14.0 \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework CoreGraphics \
  Sources/Spike1/main.swift -o spike1
```

All commands are non-destructive and never modify the clipboard.

---

### Test 1 — Baseline Permissions & Window Visibility (Raycast CLOSED)
```bash
./spike1 status
./spike1 raycast-check
```

### Test 2 — Window Visibility (Raycast OPEN)
Press `⌘Space` during the 2-second countdown:
```bash
sleep 2 && ./spike1 raycast-check
```

### Test 3 — TCC Matrix: `.defaultTap` vs `.listenOnly`
With Accessibility enabled for the host terminal and Input Monitoring disabled:
```bash
./spike1 tap-test defaultTap 10
```
During the 10 seconds: open Raycast (`⌘Space`), click its search bar, and type 2–3 letters. Then test passive tap:
```bash
./spike1 tap-test listenOnly 10
```

### Test 4 — Synthetic `⌘Space` → Raycast + Pre-flight Guard
With Raycast closed:
```bash
./spike1 raycast-cmd-space hid --close-after
```
Fallbacks if needed:
```bash
./spike1 raycast-cmd-space combined --close-after
./spike1 raycast-cmd-space private --close-after
```
Open Raycast and confirm the pre-flight abort (exit code 3):
```bash
sleep 2 && ./spike1 raycast-cmd-space hid
```

### Test 5 — Unicode Typing Pacing (Clipboard Untouched)
Click into a scratch text box during the 2.5s delay:
```bash
./spike1 typing-test "hello lyre 123\tworld" 8 --wait-ms 2500
```
