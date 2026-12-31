<div align="center">

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:07101f,50:10243f,100:1b4b7a&height=200&section=header&text=SnapCursor&fontSize=64&fontColor=ffffff&fontAlignY=38&desc=Aim%20assist%20for%20your%20Mac%20cursor.&descAlignY=60&descSize=18" alt="SnapCursor" width="100%" />

<p>
  <img src="https://img.shields.io/badge/Swift-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift" />
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14+" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-2c5364?style=for-the-badge" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/MCP-server-0a84ff?style=for-the-badge" alt="MCP server" />
  <a href="https://github.com/nsawill1405/snapcursor/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/nsawill1405/snapcursor/ci.yml?branch=main&style=for-the-badge&label=CI&logo=githubactions&logoColor=white" alt="CI" /></a>
</p>

<p><a href="#what-it-does">What it does</a> · <a href="#run-it">Run it</a> · <a href="#what-it-sees">Targets</a> · <a href="#controls">Controls</a> · <a href="#mcp-server">MCP server</a> · <a href="#how-it-works">How it works</a> · <a href="#limits">Limits</a> · <a href="#checks-and-diagnostics">Checks</a></p>

</div>

**Your cursor, but it knows where you're going.** SnapCursor adds a small, smooth steering pull toward the button, link, paragraph, Dock icon or menu item you are already heading for. It is aim assist for the Mac cursor. No snapping, no teleporting, no pinning.

Your hand still moves the cursor. Guidance is proportional to how fast you move, bounded, and stops the moment you enter a target. Leaving is plain 1:1 movement.

![Screen recording of SnapCursor steering the cursor into Star, Share and a paragraph](previews/hero.gif)

*Raw screen recording of the live app: real cursor, real Accessibility scan, real overlay. [Full 7.4s clip](previews/demo.mp4).*

## What it does

- **Steers, doesn't snap.** Each mouse report moves the cursor by your hand's delta plus a small amount toward the best target. It never jumps or takes over.
- **Works with real targets.** Buttons, links, text fields, checkboxes, tabs, menu bar items, menu items and Dock icons are full-strength targets. Paragraphs and headings are softer targets.
- **Stops inside the target.** Once the cursor is in a target rectangle, guidance stops. Moving off is completely free, in any direction.
- **Nothing at rest.** Hold still and the cursor stays still. Hints fade after about 0.25 seconds.
- **Hints are hidden by default.** Tap **⌥L** to toggle the aiming overlay on and off, or use the menu bar checkbox. The overlay is for checking what SnapCursor sees, not something you have to look at while using it.
- **Free aim is a toggle.** Tap **⌥ Option** once to turn guidance off, tap again to turn it back on. Option still works as a modifier for `⌥`-click and shortcuts.
- **Local and Accessibility-only.** No screen recording permission, no screenshots, no cloud, no model. SnapCursor reads the system Accessibility tree and runs on your Mac.
- **Controllable from MCP.** A small stdio MCP server can query status, pause/resume guidance, and show or hide visuals for an agent or script.

It is early software. Read [Limits](#limits) before relying on it.

## Run it

Requires macOS 14 or newer and a Swift 6 toolchain (Xcode 16 or newer). Built and tested on Apple Silicon; Intel is untested.

```bash
git clone https://github.com/nsawill1405/snapcursor.git
cd snapcursor
./scripts/build_app.sh
open dist/SnapCursor.app
```

The menu bar icon appears and onboarding asks for the one required permission: **Accessibility** (System Settings → Privacy & Security → Accessibility → SnapCursor). The bundle is ad-hoc signed. If macOS treats a rebuilt bundle as a new app, switch SnapCursor off and on in that list.

To run it from a terminal that already has Accessibility access:

```bash
swift run SnapCursor
```

Add `--paused` to start in the menu bar with guidance off. `./scripts/build_app.sh` also builds `dist/SnapCursorMCP`.

## What it sees

Targets come from the Accessibility tree of the window under the pointer, plus `AXPress`-capable generic containers that apps use for custom buttons.

- **Full-strength targets:** `AXButton`, `AXLink`, `AXCheckBox`, `AXRadioButton`, `AXPopUpButton`, `AXMenuButton`, `AXMenuItem`, `AXDisclosureTriangle`, `AXTab`, `AXTextField`, `AXSearchField`, `AXTextArea`, `AXComboBox`, `AXMenuBarItem`, `AXDockItem`, and generic containers that expose `AXPress`.
- **Soft targets:** `AXStaticText` and `AXHeading` blocks at least 60×14pt. They pull at 55% strength and rank 10° behind controls, so they help you land in a paragraph without fighting a nearby button. Selecting text inside the block is unassisted dragging.
- **Not targets:** decorative labels, tiny timestamps, icons without `AXPress`, and anything AX does not expose. Sliders are not assisted.

## Controls

| Input | Action |
| --- | --- |
| Move the mouse | Cursor moves with guided steering toward nearby targets. |
| **⌥ Option** tap | Toggle free aim off/on. A clean tap (under 0.5s, no other key, click, drag, scroll or modifier) is required. |
| **⌥L** | Show or hide the aiming overlay. The shortcut is swallowed so it does not type `¬`. |
| Click or drag | Mouse-down stops steering. Drags are never assisted. |
| Menu bar | Enabled, Show target hints (⌥L), Free aim (tap ⌥), Assist strength (Gentle / Balanced / Eager), live target count, Quit. |

**How it feels**

- **Pull scales with hand speed.** Slow approaches get a feather touch, quick flicks get a noticeable pull. At Balanced the steer adds at most 60% of hand speed, caps at 420px/s, and stops after 260pt of total help in one gesture.
- **Cone.** Within 12° of pointing at a target the pull is 100%, fading smoothly to zero at 30°.
- **Stable.** Steering is low-pass filtered over about 45ms and the primary target has 4° of hysteresis, so hand jitter cannot flip between adjacent buttons.
- **Leaving is free.** Inside a target there is no steering. Moving away in any direction is 1:1 with no latch.

### Tuning

All knobs live in `SnapConfig` in [Sources/SnapCore/Models.swift](Sources/SnapCore/Models.swift). Presets are under `Strength.config` in the same file.

| Setting | Effect |
| --- | --- |
| `assistGain` | Fraction of hand speed added toward the target at full alignment. The main "how strong" knob. |
| `assistMaxSpeed` | Cap on the assist speed in px/s. |
| `assistFullAngleDegrees` / `assistMaxAngleDegrees` | Cone where guidance is full strength and where it fades to zero. |
| `assistMaxPerGesture` | Total steering displacement allowed before you stop and restart a movement. |
| `assistSmoothingTime` | Low-pass time constant for steering velocity. Higher is softer, with less jitter. |
| `targetHysteresisDegrees` | How much better a rival target must score before it becomes primary. |
| `textScorePenaltyDegrees` / `textAssistStrength` | How far text blocks rank behind controls and how strongly they steer. |
| `maxAngleDegrees` / `maxRange` | Which targets can be candidates at all. |
| `leadBonusDegrees` / `landingMargin` / `leadTime` | Rank targets that contain the projected landing point ahead of equally aligned alternatives. |

Balanced defaults: `assistGain 0.6`, `assistMaxSpeed 420`, full 12° / fade to 30°, `assistMaxPerGesture 260`. Gentle is roughly half that and narrower. Eager is stronger, wider and caps at 380pt.

If it feels too grabby, pick Gentle or lower `assistGain` / `assistMaxPerGesture`. If it feels weak, raise `assistGain` or widen `assistFullAngleDegrees`.

## MCP server

`SnapCursorMCP` is a stdio MCP server that controls the running SnapCursor app. It needs no network port. It talks to the app over a user-only Unix socket at `~/Library/Application Support/SnapCursor/control.sock`.

Point an MCP client at `dist/SnapCursorMCP` using its absolute path:

```json
{
  "mcpServers": {
    "snapcursor": {
      "command": "/path/to/snapcursor/dist/SnapCursorMCP"
    }
  }
}
```

| Tool | Arguments | Effect |
| --- | --- | --- |
| `get_status` | none | Returns guidance on/off, visuals on/off, free aim, tap status, strength, target count and the last scanned app. |
| `set_enabled` | `enabled: boolean` | Turns SnapCursor guidance and cursor control on or off. Off releases the mouse back to macOS. The menu bar updates too. |
| `set_visuals` | `visible: boolean` | Shows or hides the on-screen aiming overlay. Showing visuals while free aim is active resumes guidance so the overlay is visible. |

The app must be running with Accessibility permission. Otherwise tool calls return an MCP error explaining that the control socket is unavailable or the engine is not ready. Results include a short text summary and `structuredContent` with the status fields.

## How it works

- **Targets:** `TargetScanner` hit-tests the element under the cursor, walks up to its window, then walks that window's AX tree. Attribute reads are batched with `AXUIElementCopyMultipleAttributeValues`. If a provider rejects the full batch, `AXAccess` retries without `AXEnabled`, then falls back to individual calls and only reads geometry for roles that can become targets. `AXPress` probes are prioritized for groups and capped at 64 per completed walk.
- **Window cache and incremental refresh:** A completed walk is cached per window for 0.6s. Moving inside a fresh cache only filters cached targets near the pointer, with no AX tree walk. Once stale, a refresh runs in 8ms slices. The first walk continues slices immediately; a background refresh keeps serving the previous snapshot while its slices run every 120ms. Up to four sibling subtrees are scanned in parallel inside a slice; providers that serialize AX process them in turn. A walk stops at 6,000 nodes or depth 90. Clicks, scrolls, app switches, window changes and screen changes drop the cache. Background refresh runs every 1.2s, or 2.4s after a heavy walk.
- **Virtual cursor:** While enabled, the engine calls `CGAssociateMouseAndMouseCursorPosition(false)` to disconnect the hardware pointer from the cursor. Hardware reports still arrive at the event tap, but the engine decides where the cursor goes. Pausing or quitting calls `CGAssociateMouseAndMouseCursorPosition(true)` to hand the pointer back to macOS. This is the approach Wine's macOS driver uses.
- **Intent:** `CursorBrain` is pure Swift with no AppKit. It owns the virtual cursor position and takes pure hand deltas. Cursor positions are quantized to integer points before warping because the window server truncates fractional warps. The engine records every warp displacement and subtracts it from the next hardware report's deltas because `CGWarpMouseCursorPosition` folds its movement into that report. Hand velocity is smoothed over 60ms. Candidates within 34° and 900pt are scored by angle to their nearest edge, with a bonus when the projected landing point falls inside a target.
- **Guidance:** For the top candidate, if it has been top for 16ms and sits inside the assist cone, the brain computes `min(assistMaxSpeed, handSpeed × assistGain × alignment)` px/s toward the target centre, smooths that velocity over about 45ms, and moves the virtual cursor by `velocity × dt`, capped by `assistMaxPerGesture`. A rival must beat the primary by `targetHysteresisDegrees`. No target, no movement, no steer, and smoothing resets immediately when the pull stops.
- **Applying it:** For each moving report the engine warps the real cursor to the new virtual position with `CGWarpMouseCursorPosition` and returns a replacement event whose `location` and delta fields describe that position, so apps, hover states and clicks agree with the cursor. Drags get the same treatment with no steering. Clicks and scrolls get a copy at the cursor's location.
- **Free aim:** `OptionTapDetector` watches `flagsChanged`, key-down and mouse events from the same tap. It only returns a toggle when Option goes down and comes back up within 0.5s with no other key, mouse button, drag, scroll or Shift/Control/Command/Fn in between. Caps Lock does not block it. Mouse events pass the persistent `freeAim` flag into `CursorBrain` as `bypass`.
- **Overlay:** One transparent, click-through `NSPanel` per screen at screen-saver level, ignoring the mouse, drawn with `CAShapeLayer`s. It is created once and hidden when idle or when hints are off. `HintShortcut` matches `⌥L` on key-down; the engine toggles hints and swallows the matching key-up so the character never reaches the focused app.

## Limits

Verified with the built-in end-to-end harness (`--e2e`). It drives synthetic pointer motion inside its own test panel only: no clicks, no keys, no focus changes, pointer restored afterwards.

- A 250pt hand flick aimed 8° off a button 318pt away would end 78.3pt from its centre. With guidance, the cursor ends about 27–31pt from the centre, inside the button, after 23–26 assisted reports and about 64–68pt of total steering. The largest cursor move in one report was around 15–16pt.
- Stopping for 0.35s causes zero drift. Leaving downward in six 10pt steps moves the cursor exactly 60pt, 1:1, with no pull back.
- Synthetic reports use nonzero deltas like real hardware, and each report folds the previous warp's displacement into its deltas. The engine's compensation removes it again, so the closed-loop test exercises the real delta path.
- 42 unit tests cover the off-centre flick, steering ramp smoothness, target hysteresis, speed proportionality, the speed cap, the per-gesture cap, no steering when pointing elsewhere, free-aim bypass, 1:1 exit, no drift at rest, hint fade, clean Option taps, long holds, modifiers, keys, mouse buttons, Option+L, and the control protocol.
- Live scans ran against Finder, Notes, Discord, Roblox Studio, T3 Code and Strawberry. A full T3 Code window (397 nodes) completed in 17–45ms, Strawberry (955 nodes) in 35–37ms, and Finder (5,512 nodes) in 4.6–5s spread across 8ms slices. Four sibling workers cut Strawberry from 43ms to 35ms and Finder from 5.6s to 4.6s. Cached repeat scans returned in 0–1ms.
- Live checks confirmed clean Option taps toggle free aim while a 0.7s hold does not, `⌥L` toggles hints without typing, and the MCP server reports and changes both states.
- **Huge trees are slow on first sight.** Finder's full tree takes several seconds of sliced background AX time. Clicks and scrolls drop the cache and start again. Menus, sheets, multiple displays, full-screen spaces, Stage Manager, secure input, text selection and sliders are untested.
- **Text blocks are landing zones, not word-level snapping.** Guidance gets you onto a paragraph or heading and releases once inside. It does not snap to words or characters. Text inside a clickable card can be covered by the card's target instead of separate text.
- **Many apps expose little or nothing to Accessibility.** Strawberry and T3 Code exposed page content when they were the window under the pointer, but Electron apps vary. Games, canvas editors, custom-drawn controls and images of text may expose only native window buttons. SnapCursor stays Accessibility-only and does not add a screenshot or Vision fallback.
- **No click interception.** The cursor is wherever guidance has taken it. A click goes there as-is. No snapping to a target the pointer has not reached.
- **SnapCursor owns pointer motion while enabled.** Other tools that post absolute mouse events may not work until you pause SnapCursor from the menu or an MCP tool.
- **Real hardware is confirmed on this machine.** Live mouse use logged `ASSIST total=...` accumulating, and `⌥` / `⌥L` checks ran through the real event tap.

## Demo recording

[previews/demo.mp4](previews/demo.mp4) is a raw 1280×800 capture of the live app. It runs `SnapCursor --demo`, which shows a clean nonactivating page with real AppKit controls, then moves the real cursor with the real engine and overlay. No cuts, no compositing, no fake cursor. `scripts/record_demo.sh` records the panel with `screencapture` and regenerates `previews/demo.mp4` and `previews/hero.gif`.

## Checks and diagnostics

```bash
swift test                                                # 42 logic, protocol and state tests
swift run SnapCursor --e2e                                # controlled closed-loop virtual-cursor test
swift run SnapCursor --demo                               # demo page used for the screen recording
swift run SnapCursor --scan [x y]                         # print AX targets near a point, or the cursor
swift run SnapCursor --scan-pid <pid> [x y]               # scan a specific app's focused window
swift run SnapCursor --windows                            # list on-screen windows and bounds
swift run SnapCursor --preview previews/demo.png          # offscreen overlay preview
swift run SnapCursor --live-preview previews/check.png    # same scene through real OverlayView layers
```

- `--e2e` moves the pointer with synthetic events only inside its own small test panel and restores it when done. It passes on a quiet machine. It can fail if another process moves the pointer at the same time.
- `--live-preview` renders through `OverlayView`'s CALayers, the same overlay code the live app uses.
- Logs go to `~/Library/Logs/SnapCursor.log` (scan summaries, control commands, engine start).

## Layout

```
Sources/SnapCore/            pure logic, unit tested
  Models.swift               Target, SnapConfig, Strength presets
  CursorBrain.swift          hand velocity, scoring, steering state machine, overlay scene builder
  OptionTapDetector.swift    clean Option-tap detection for the free-aim toggle
  HintShortcut.swift         Option+L shortcut matcher for target hints
  ControlProtocol.swift      local control IPC endpoint and message types
  OverlayScene.swift         shared colours, arcs, scene types
Sources/SnapCursor/          app
  main.swift                 CLI modes or NSApplication
  AppDelegate.swift          menu bar item, onboarding, permission polling, control handler
  EngineController.swift     event tap + brain + scanner + overlay wiring
  EventTap.swift             CGEvent tap wrapper
  ControlServer.swift        user-only Unix socket listener for MCP control
  AXAccess.swift             AX attribute helpers, batch fallback and target rules
  AXWalkSession.swift        incremental parallel tree walk and AXPress probes
  TargetScanner.swift        hit test, per-window cache and sliced refresh
  OverlayController.swift    per-screen click-through panels and CAShapeLayers
  Permissions.swift          Accessibility checks, settings URL, monotonic clock
  PreviewRenderer.swift      offscreen mock page renderer
  DemoMode.swift             scripted demo page for real screen recording
  EndToEndTest.swift         controlled closed-loop pointer test
  Diagnostics.swift          --scan / --scan-pid / --windows
  Log.swift
Sources/SnapCursorMCP/       stdio MCP server for the app
  main.swift                 entry point
  MCPServer.swift            JSON-RPC methods and tool definitions
  ControlClient.swift        Unix socket client
scripts/
  build_app.sh               release build for SnapCursor.app and SnapCursorMCP
  record_demo.sh             records the real demo panel to MP4 and GIF
previews/                    real demo MP4 and GIF, plus the older still
Support/Info.plist
Tests/SnapCoreTests/
```

## License

[MIT](LICENSE). Use it, change it, ship it.

---

<div align="center">

<sub>Made by <a href="https://github.com/nsawill1405">William North</a> · <a href="https://nsawill.co.uk">nsawill.co.uk</a></sub>

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:1b4b7a,50:10243f,100:07101f&height=110&section=footer" alt="" width="100%" />

</div>
