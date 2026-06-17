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
| Text input, incl. Chinese/IME (拼音 etc.) | macOS input methods compose locally (NSTextInputClient); committed text → `uitest uiInput text` |
| Keys (Back / Home / Power, arrows, enter, backspace) | ⋯ menu + keyboard → `uitest uiInput keyEvent` |
| ⌘V paste Mac clipboard into the focused field | works in every mode via `uitest uiInput text` |
| Clipboard sync with macOS | control channel :8643 (real-time mode); Mac→device always, device→Mac while the device app is foreground |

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

### Typing & clipboard

- **Chinese / any IME**: type normally — composition happens on the Mac (the
  candidate window and an on-mirror overlay show the in-progress pinyin); the
  committed string is injected into the focused field on the phone.
- **⌘V**: types the Mac clipboard into the focused field (all modes).
- **Clipboard sync** (real-time mode, device app ≥ this build): copy on the
  Mac → available to paste on the phone. Copy on the phone → lands on the Mac
  clipboard *while the HarmonyMirror app is in the foreground on the phone*
  (background pasteboard reads are denied without the restricted
  `READ_PASTEBOARD` permission, which a normal signing profile can't grant).
- Note: `uitest uiInput text` pastes through the device clipboard internally,
  so typing from the Mac overwrites the phone's clipboard. The app suppresses
  the resulting sync echo, but phone-local clipboard history will show typed text.
- **The phone's soft keyboard shows as a blank area in real-time mode.**
  HarmonyOS excludes input-method windows from capture/virtual displays at the
  system level (the IME window is not even privacy-mode; none of the public
  AVScreenCapture APIs can re-include it). Screenshot mode *does* capture the
  keyboard — switch modes via the bottom-bar icon if you need to see it.
  In practice you rarely do: composition happens on the Mac, and the committed
  text is injected directly.
- **⌘K collapses the phone keyboard** (the blank-but-tappable panel). It only
  sends Back after verifying the keyboard is actually up, so it can't navigate
  back by mistake. ⋯ menu → *Auto-Hide Phone Keyboard* dismisses it
  automatically a moment after it pops up (off by default); the focused text
  field keeps accepting Mac-side input either way.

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
