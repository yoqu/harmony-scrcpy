#!/usr/bin/env bash
# Build + sign + install the device HAP, then launch the ability and set up the
# port forward. Run the macOS app afterwards (scripts/run_mac.sh).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/env.sh"

BUNDLE="com.harmonymirror.stream"
ABILITY="EntryAbility"
DEVICE_PORT=8642
LOCAL_PORT=18642

SERIAL="${1:-$("$HDC" list targets | head -1 | tr -d '[:space:]')}"
if [[ -z "$SERIAL" || "$SERIAL" == "[Empty]" ]]; then
  echo "ERROR: no device connected" >&2; exit 1
fi
echo "==> Target device: $SERIAL"

echo "==> [1/5] Build HAP"
HAP="$(bash "$HERE/build_hap.sh" | tail -1)"

echo "==> [2/5] Resolve signed HAP"
if [[ "$HAP" == *"-signed.hap" ]]; then
  echo "    Using DevEco-signed HAP: $HAP"
  SIGNED="$HAP"
elif [[ -f "$HM_SIGNING_DIR/signing.env" ]]; then
  echo "    Signing with signing/signing.env"
  SIGNED="$(bash "$HERE/sign_hap.sh" "$HAP" | tail -1)"
else
  echo "ERROR: HAP is unsigned and no signing material found." >&2
  echo "       Either enable DevEco auto-signing for device/ (see docs/SIGNING.md)," >&2
  echo "       or create signing/signing.env from scripts/signing.env.template." >&2
  exit 1
fi

echo "==> [3/5] Install HAP"
"$HDC" -t "$SERIAL" install -r "$SIGNED"

echo "==> [4/5] Launch ability (foreground for capture consent)"
"$HDC" -t "$SERIAL" shell "aa start -b $BUNDLE -a $ABILITY" || true

echo "==> [5/5] Forward port tcp:$LOCAL_PORT -> tcp:$DEVICE_PORT"
"$HDC" -t "$SERIAL" fport rm "tcp:$LOCAL_PORT" "tcp:$DEVICE_PORT" 2>/dev/null || true
"$HDC" -t "$SERIAL" fport "tcp:$LOCAL_PORT" "tcp:$DEVICE_PORT"

echo ""
echo "Done. On the phone, tap “Start Mirroring” and allow the screen-capture prompt."
echo "Then launch the macOS app:  bash scripts/run_mac.sh"
