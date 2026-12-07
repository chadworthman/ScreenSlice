# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build Commands

```bash
swift build                    # Debug build
swift build -c release         # Release build
./scripts/build-app.sh         # Release build + .app bundle + codesign
./scripts/rebuild.sh           # Reset TCC + build + launch
./scripts/release.sh 1.0.6 "summary"  # Bump plist, commit+push, build, zip, tag, gh release
```

The build script outputs to `.build/release/ScreenSlice.app` and stamps the version from the highest `vX.Y.Z` tag (override with `VERSION=`). `rebuild.sh` resets Screen Recording permissions (stale after re-codesign), builds, and launches in one step; use `./scripts/build-app.sh && open .build/release/ScreenSlice.app` to skip the reset. Releases: work on `dev`, run `release.sh` there (it commits the plist bump to the current branch), then PR `dev` → `master` and fast-forward `dev`. No test suite exists; testing is manual (launch app, verify sharing lifecycle, test in Zoom/Meet).

## Architecture

ScreenSlice is a macOS menu bar app (~1250 lines of Swift) that captures a user-selected screen region and presents it as a virtual display for screen sharing. It uses Swift Package Manager with two targets:

- **CGVirtualDisplayPrivate** — C target bridging Apple's private `CGVirtualDisplay` API via an Objective-C header
- **ScreenSlice** — The executable, depending on the above

### Data Flow

```
MenuBar (start) → AppDelegate orchestrates →
  1. OverlayWindow appears on the screen under the mouse (dimming + resizable frame)
  2. VirtualDisplayManager creates CGVirtualDisplay (resolution matches aspect ratio)
  3. ScreenCaptureManager starts SCStream for the frame region, output scaled to the virtual display's pixel size
  4. Captured IOSurface frames → VirtualDisplayManager renders to window on virtual display
  5. Meeting app shares the "ScreenSlice" display
```

### Key Source Files (all under `ScreenSlice/Sources/`)

| File | Role |
|------|------|
| `AppDelegate.swift` | Orchestrator — wires all managers together, owns sharing lifecycle, handles system-stopped streams |
| `MenuBarController.swift` | NSStatusItem menu: start/stop, aspect ratio presets, dim slider, Launch at Login (SMAppService), version/GitHub link |
| `Preferences.swift` | `AspectPreset` list + pixel sizes; UserDefaults for preset, dim level, normalized region |
| `GlobalHotKey.swift` | ⌃⌥⌘S start/stop via Carbon `RegisterEventHotKey` (no Accessibility permission needed) |
| `VirtualDisplayManager.swift` | Creates CGVirtualDisplay, switches its mode in place, renders IOSurface frames to a window on it |
| `ScreenCaptureManager.swift` | SCStream setup, coordinate conversion (screen-local bottom-left ↔ top-left), coalesced config updates |
| `OverlayWindow.swift` | Borderless always-on-top transparent window |
| `OverlayContentView.swift` | Even-odd fill dimming, corner dot handles, edge bar handles (centered resize), top + bottom drag bars, aspect ratio enforcement with bounds clamping |

### Critical Patterns

- **Coordinate systems**: The overlay view and capture regions use *screen-local* points with a bottom-left origin ((0,0) = that screen's corner, so secondary monitors work). `ScreenCaptureManager` flips to the display-relative top-left origin SCStream wants.
- **Keep the display ID stable**: Never recreate the CGVirtualDisplay mid-share — a new ID silently ends the meeting app's share. Resolution changes re-apply `CGVirtualDisplaySettings` with a single mode (descriptor max is 1920×1920); this keeps the ID and takes ~80 ms. `CGDisplayCopyAllDisplayModes` doesn't list portrait modes, so don't switch modes via CGConfigureDisplay.
- **Capture output size**: SCStream `width`/`height` are the virtual display's pixel size, not the region's point size — ScreenCaptureKit samples at native Retina resolution and scales, and buffers stay fixed-size during drags.
- **Split callbacks**: `onRegionChanged` fires during drag (capture rect only); `onRegionFinished` on mouse-up (persists the region). Config updates are coalesced so only one `updateConfiguration` runs at a time.
- **Callback-based wiring**: Managers communicate via closures set up in `AppDelegate.applicationDidFinishLaunching`. No delegates or Combine.
- **`@MainActor`**: All manager classes are `@MainActor`. Frame delivery crosses actors via `@Sendable` closures; Carbon/Timer/notification callbacks use `MainActor.assumeIsolated`.
- **Physical display flashes**: Adding/removing a display makes macOS apply the saved config for that display *combination* (`~/Library/Preferences/ByHost/com.apple.windowserver.displays.*.plist`), or defaults if none — e.g. a MacBook set to 60 Hz jumps to 120 Hz and the XDR panel blanks. `VirtualDisplayManager` snapshots physical modes before creating the display and, for 3 s, restores any change with `.permanently` so macOS saves it for that combination (first share in a new combination flashes once; later ones don't). Keep the descriptor's vendor/product/serial fixed so the combination identity is stable.
- **Virtual display timing**: The display becomes an NSScreen in ~0.1 s; `VirtualDisplayManager` polls for it (5 s timeout) and resizes the render window on `didChangeScreenParametersNotification`.

## Platform & Frameworks

- **macOS 15.0+ (Sequoia)**, Swift 6.0 — last tested on macOS 27.2 / Swift 6.4
- **ScreenCaptureKit** for hardware-accelerated region capture
- **CGVirtualDisplay** (private API) for virtual display — may break in future macOS versions
- **IOSurface** for zero-copy frame delivery
- **AppKit** for UI (not SwiftUI, despite SwiftUI app entry point)

## Conventions

- Logging: `ssLog()` writes public `os.Logger` messages (subsystem `com.chadworthman.screenslice`). View with `/usr/bin/log stream --predicate 'subsystem == "com.chadworthman.screenslice"'` — use the full path in zsh, where `log` is a builtin.
- App runs as `.accessory` activation policy (menu bar only, no Dock icon)
- Virtual display resolution matches capture aspect ratio (e.g. 4:3 → 1440×1080, 16:9 → 1920×1080, 3:4 → 1080×1440)
- Bundle ID `com.chadworthman.screenslice`
- Ad-hoc codesigning only (no Developer ID) — TCC permissions reset on rebuild
