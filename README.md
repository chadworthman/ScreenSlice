# ScreenSlice

A macOS menu bar app that captures a resizable region of your ultrawide monitor and presents it as a virtual display for screen sharing.

## Why

Ultrawide monitors are great for productivity, but screen sharing the entire display in Zoom or Google Meet gives viewers a tiny, unreadable window. ScreenSlice lets you select just the region you want to share, and meeting apps see it as a separate display at a normal aspect ratio.

## How It Works

1. ScreenSlice creates a virtual display (resolution matched to aspect ratio) using the CGVirtualDisplay private API
2. A dimming overlay appears on your screen with a resizable frame showing the shared region (dimming is adjustable)
3. ScreenCaptureKit captures the frame region at native resolution and renders it to the virtual display
4. In your meeting app, share the "ScreenSlice" display instead of your ultrawide

## Requirements

- macOS 15 (Sequoia) or later
- Screen Recording permission

## Install

1. Download `ScreenSlice.zip` from the [latest release](https://github.com/chadworthman/ScreenSlice/releases/latest)
2. Unzip and move `ScreenSlice.app` to `/Applications/`
3. Open it. macOS blocks it the first time because it isn't notarized: go to **System Settings → Privacy & Security**, click **Open Anyway**, and open it again
4. Grant **Screen Recording** permission when prompted, then quit and relaunch

## Build

```bash
./scripts/build-app.sh                 # release build → .build/release/ScreenSlice.app
cp -r .build/release/ScreenSlice.app /Applications/
```

To publish a release (tags, zips, and creates the GitHub release with install notes):

```bash
./scripts/release.sh 1.0.6 "What's new in one line"
```

## Usage

1. Launch ScreenSlice -- a `rectangle.dashed` icon appears in the menu bar
2. Click **Start Sharing** (or press **⌃⌥⌘S** from anywhere) -- the overlay appears on the screen your mouse is on
3. **Move** the frame using the drag bars (white pills at the top and bottom)
4. **Resize** using the corner handles (dots) or edge handles (bars) -- edge resizing keeps the frame centered, corner resizing anchors the opposite corner
5. Open your meeting app and share the **ScreenSlice** display
6. Change aspect ratio any time from the menu (landscape: 4:3, 16:9, 16:10 / portrait: 3:4, 9:16, 10:16) -- the share keeps going
7. Click **Stop Sharing** (or ⌃⌥⌘S) when done

Aspect ratio, dim level and frame position are remembered between launches. **Launch at Login** is in the menu.

Share audio from your meeting app's own "share sound" option; a display can't carry audio.

## Permissions

ScreenSlice requires **Screen Recording** permission. On first launch, macOS will prompt you. If capture fails:

1. Open System Settings > Privacy & Security > Screen Recording
2. Enable ScreenSlice
3. Quit and relaunch the app

Use **Check Permissions** in the menu bar to verify access.

## Troubleshooting

- **Laptop screen flashes once when sharing starts.** Adding a display makes macOS apply its saved settings for that combination of displays, which can change another screen's refresh rate (e.g. a MacBook set to 60 Hz jumping to 120 Hz). ScreenSlice changes it back and macOS remembers, so it only happens the first time with a new monitor setup.
- **Logs:** `/usr/bin/log stream --predicate 'subsystem == "com.chadworthman.screenslice"'` (use the full path in zsh, where `log` is a built-in).

## Tech Stack

- Swift 6, AppKit (SwiftUI only for the app entry point)
- ScreenCaptureKit (region capture)
- CGVirtualDisplay (private API, virtual display creation)
- IOSurface (frame rendering)

## Limitations

- CGVirtualDisplay is a private API and may break in future macOS updates (last tested on macOS 27.2)
- The virtual display resolution adapts to the selected aspect ratio but uses a fixed base dimension (1080)
- No code signing with a Developer ID -- TCC permissions reset on rebuild, and macOS asks you to approve the first launch
