# IME (Chinese) Input + macOS Clipboard Sync — Design

Date: 2026-06-12
Status: implemented autonomously (user requested implementation and was away;
design decisions documented here for review).

## Problems

1. **Chinese cannot be typed.** `MirrorNSView.keyDown` forwards
   `event.characters` directly. With a macOS input method (Pinyin etc.) active,
   composition never happens because the view bypasses the IME — only raw
   ASCII keystrokes arrive. The device side is *not* the blocker:
   `uitest uiInput text '你好世界'` was verified to return success on the
   connected device (2LQ0223A11033575).
2. **No clipboard interop with macOS.** Nothing reads/writes the device
   pasteboard, and ⌘V on the Mac does nothing.

## Design

### 1. Mac-side IME composition (NSTextInputClient)

`MirrorNSView` adopts `NSTextInputClient`:

- `keyDown` routes events through `inputContext.handleEvent(_:)` so macOS
  input methods can compose. Unhandled events fall back to the legacy
  `KeyTranslator.translate(keyCode:characters:)` path.
- Composed/plain text arrives via `insertText(_:replacementRange:)` →
  `AppModel.commitText` → `InputController` → `uitest uiInput text '<s>'`.
- Editing keys arrive via `doCommandBySelector(_:)`;
  `KeyTranslator.action(forSelector:)` (pure, testable) maps
  `deleteBackward:`, `insertNewline:`, `moveLeft:` … to existing key actions.
- Marked text (the in-progress pinyin) is held by the view and mirrored to
  `AppModel.composingText`; ContentView shows it as an overlay pill because
  the phone cannot render Mac-side composition. The IME candidate window is
  anchored via `firstRect(forCharacterRange:)` near the bottom of the mirror.

### 2. Ordered input queue with text coalescing

Previously every keystroke spawned an independent `Task` → out-of-order
injection was possible, and each character cost a full `hdc shell` round trip
(~100–300 ms). `InputController` now owns a FIFO command queue drained by a
single loop; adjacent text commands coalesce into one `uiInput text` call.
Ordering between text and key events ("abc⏎") is preserved.

### 3. Clipboard sync over the existing control channel (port 8643)

The device app already runs a binary input channel on `127.0.0.1:8643`
(`InputInjector`), currently used by nobody on the Mac side. Extend its wire
protocol (big-endian):

```
type 3 SET_CLIPBOARD  (Mac→device): [u8 3][u32 len][utf8 bytes]
type 4 CLIPBOARD_TEXT (both ways):  [u8 4][u32 len][utf8 bytes]
   Mac→device: explicit "send me the clipboard" is NOT polled; instead the
   device *pushes* a type-4 frame whenever its pasteboard changes.
```

- **Device (C++)**: `OH_Pasteboard_SetData` for SET; `OH_Pasteboard_Subscribe`
  (NOTIFY_LOCAL_DATA_CHANGE) → on change `OH_Pasteboard_GetData` →
  `OH_UdmfData_GetPrimaryPlainText` → push type-4 frame to the connected
  client. Push-on-change (not Mac-side polling) avoids spamming the system
  paste-permission dialog. All pasteboard failures degrade silently.
  Links `libpasteboard.so` + `libudmf.so` (native API ≥ 13; device is API 23).
- **Mac**: new `ControlFrame` codec in HarmonyKit (pure, unit-tested) and a
  `DeviceControlChannel` (NWConnection → 127.0.0.1:18643). `AppModel` adds an
  `hdc fport 18643→8643` next to the existing video forward when the realtime
  path starts, and runs a `ClipboardSyncEngine`:
  - Mac→device: poll `NSPasteboard.changeCount` (1 s); on change send
    SET_CLIPBOARD.
  - Device→Mac: incoming type-4 frames write to `NSPasteboard`.
  - Echo suppression both ways via last-synced string (pure logic in
    `ClipboardSyncLogic`, unit-tested).
- **⌘V** in the mirror always works (even screenshot mode, no device app):
  `performKeyEquivalent` reads the Mac pasteboard and injects it as text via
  `uitest uiInput text`.

### Limitations (accepted)

- Device→Mac sync needs the device app streaming (realtime mode) and the
  pasteboard to be readable by the app. `ohos.permission.READ_PASTEBOARD` is
  system_basic/ACL and is deliberately **not** added to module.json5 — adding
  it without an ACL-enabled signing profile would break installation. Reads
  may therefore require the system paste-confirmation, or fail silently when
  the app is backgrounded; Mac→device sync and ⌘V are unaffected.
- Screenshot mode: only ⌘V/typing work (no channel → no pasteboard sync).

## Alternatives considered

- *Invoke the phone's own IME for typing*: rejected — composition on the Mac
  with the Mac's own IME is strictly better UX (local candidate window, no
  extra device round trips), and `uitest uiInput text` handles the committed
  CJK string.
- *Mac polls device clipboard via GET frames*: rejected — each read may
  trigger the system paste dialog; push-on-change reads only when content
  actually changed.
- *Clipboard via `hdc shell` CLI*: no pasteboard CLI exists on HarmonyOS.

## Testing

- `hmtest` (pure logic, 42 checks pass): selector→action mapping, ControlFrame
  encode/decode round-trips incl. CJK payloads and split-buffer decoding,
  clipboard echo suppression incl. injected-text echoes.
- `swift build` clean; HAP rebuilt, signed, installed on 2LQ0223A11033575.

## On-device verification results (2026-06-12)

- `uitest uiInput text '你好世界hello'` → string verified present in the
  global-search field via `uitest dumpLayout`. Chinese injection works.
- SET_CLIPBOARD over the control channel → 长按 → 粘贴 in the search field
  pasted the exact payload (`HM剪贴板测试一二三abc`). Mac→device sync works.
- Device→Mac push verified on connect while the app was foreground (received
  type-4 frame). With the app backgrounded, `OH_Pasteboard_GetData` fails with
  status 201 (permission) — matches the documented limitation.
- **Discovery**: `uitest uiInput text` is implemented by *pasting through the
  device clipboard* (the injected string shows up as pasteboard content).
  Consequence: typing from the Mac clobbers the phone clipboard, and the
  pasteboard observer fires for every injected string.
  `ClipboardSyncLogic.noteInjectedText` suppresses that echo.
- `Ctrl+V` as an injected key combo (`keyEvent 2072 2038`) does **not** paste
  on HarmonyOS NEXT — ⌘V therefore (correctly) uses text injection instead.

## Addendum: phone-keyboard handling (same day, follow-up request)

The phone IME panel is excluded from AVScreenCapture streams at the system
level (window `softKeyboard1` type 2105 has `isPrivacyMode: false`, yet shows
blank in the stream while `snapshot_display` captures it — render-service
exclusion of IME windows from virtual displays; no public capture API can
re-include it). Since composition is Mac-side, the panel is dead weight: a
blank but still *tappable* area. Added:

- `WindowDump.softKeyboardVisible` parses
  `hidumper -s WindowManagerService -a '-a'` (ZOrd −1 = hidden; verified live:
  visible 98 → Back → −1, and the search overlay/field survived, with text
  injection still landing afterwards).
- `AppModel.hidePhoneKeyboard()` (⌘K + ⋯ menu): sends Back only after
  verifying the keyboard is up — a stale press can't navigate back.
- *Auto-Hide Phone Keyboard* toggle (off by default, persisted): 1.5 s poller
  collapses the panel whenever it appears. Off by default because the
  check→Back window (~200 ms) can in principle race a keyboard the user just
  dismissed by tapping elsewhere.
