# HarmonyMirror

A **scrcpy-class remote-desktop tool for HarmonyOS NEXT**: view a Huawei/HarmonyOS
phone's screen live on macOS and control it with your mouse and keyboard.

- **macOS app** (`mac/`) — Swift / SwiftUI, VideoToolbox decode, Metal-backed rendering.
- **Device app** (`device/`) — ArkTS + a native C++ module using `AVScreenCapture`
  → H.264 encoder → TCP, streamed to the Mac over an `hdc fport` tunnel.

## Capabilities

| Feature | How |
|---|---|
| Live screen view (real-time, 30–60 fps) | Device HAP captures + H.264-encodes the screen; Mac decodes with VideoToolbox |
| Live screen view (no app, fallback) | `snapshot_display` screenshots (~2 fps) — works with zero install |
| Tap / double-tap / long-press | mouse click → `uitest uiInput click/doubleClick/longClick` |
| Swipe / drag / scroll | mouse drag & wheel → `uitest uiInput swipe/drag` |
| Text input | keyboard → `uitest uiInput text` |
| Keys (Back / Home / Power, arrows, enter, backspace) | ⋯ menu + keyboard → `uitest uiInput keyEvent` |

The two video paths are interchangeable; **Auto** mode tries real-time and falls
back to screenshots if the device app isn't installed/started.

## Architecture

```
 macOS (HarmonyMirror.app)                    HarmonyOS phone
 ┌───────────────────────────┐                ┌─────────────────────────────┐
 │ SwiftUI UI / MirrorSurface │                │ ArkTS UI (Start/Stop)       │
 │ AVSampleBufferDisplayLayer │◀── H.264 ──────│ libstreamer.so (native)     │
 │  ▲ CMSampleBuffer          │   TCP over     │  AVScreenCapture → surface  │
 │  │ H264SampleBuilder       │   hdc fport    │  → OH_VideoEncoder (H.264)  │
 │  │ FrameDeframer           │  :18642→:8642  │  → TCP server :8642         │
 │ Input: mouse/keyboard ─────┼── hdc shell ──▶│ uitest uiInput (system)     │
 │  → CoordinateMapper        │   uitest       │                             │
 └───────────────────────────┘                └─────────────────────────────┘
```

Input is driven from the Mac via `hdc shell uitest` (system-level injection),
independent of the video path — so control works even in screenshot mode.

## Quick start

```bash
# 0. Diagnostics
bash scripts/doctor.sh

# 1. Screenshot mode (works immediately, no signing/app needed)
bash scripts/run_mac.sh          # builds + launches the macOS app
#    Devices are detected automatically; press ▶ to start mirroring.
#    In "Auto" mode it uses screenshots until the device HAP is installed.

# 2. Real-time mode (requires installing the signed device app)
#    Easiest: in the app, open ⋯ → "Install Device App…" for a guided
#    (one-click, when signing material exists) install. Or from the terminal:
bash scripts/install_and_run.sh  # build + sign + install HAP, launch, forward port
bash scripts/run_mac.sh          # then on the phone: "Start Mirroring" + allow capture
```

The window is locked to the phone's aspect ratio (resize freely — no black bars).
The floating bottom bar shows the connection-mode icon (click it to switch
Auto / Real-time / Screenshot), the device, and a single start/stop button;
device switching and hardware keys live in the ⋯ menu. While streaming the bar
auto-hides; move the mouse to the bottom edge to bring it back.

**Important — screen capture is system-wide.** After tapping **Start Mirroring** on
the phone (and granting the capture prompt), press **Home** in the app's ⋯ menu.
That backgrounds the HarmonyMirror app so the Mac shows and controls the
*actual phone* (home screen, other apps), not the capture app's own UI. The stream
keeps running in the background.

> Device/SDK version note: if the device runs an older API than the SDK, set
> `compatibleSdkVersion` in `device/build-profile.json5` to the device's version
> (this device is API 23 → `"6.1.0(23)"`), or DevEco will report a
> compatibleSdkVersion/releaseType mismatch.

## Real-time requires signing

The connected device is a closed **HarmonyOS NEXT** phone, which only trusts the
**Huawei AppGallery Connect** signing chain. To install the capture app you must
provide your own signing material (keystore `.p12`, app certificate, provisioning
profile `.p7b`) in `signing/signing.env` — see `scripts/signing.env.template`.
Without it, the tool still works in screenshot mode.

## Layout

```
mac/      Swift package: HarmonyKit (engine) + HarmonyMirror (GUI) + hmctl (CLI) + hmtest
device/   ArkTS HAP: entry module + native cpp screen streamer
scripts/  env, doctor, build/sign/install, app bundling
docs/     additional documentation
```

## CLI (no GUI)

```bash
mac/.build/debug/hmctl devices
mac/.build/debug/hmctl shot out.jpeg --width 720
mac/.build/debug/hmctl tap 600 1200
mac/.build/debug/hmctl swipe 600 2000 600 800
mac/.build/debug/hmctl text "hello"
mac/.build/debug/hmctl key Home
```

## Tests

```bash
cd mac && swift run hmtest    # pure-logic unit checks (geometry, protocol, parsing)
cd mac && swift run hmrt      # real-time path self-test: encodes real H.264 and runs it
                              # through the Annex-B parser + CMSampleBuffer builder
```
