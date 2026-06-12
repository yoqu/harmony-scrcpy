#!/usr/bin/env bash
# Environment & connectivity diagnostics.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/env.sh"

ok() { printf "  \033[32m✓\033[0m %s\n" "$1"; }
bad() { printf "  \033[31m✗\033[0m %s\n" "$1"; }

echo "HarmonyMirror doctor"
echo "Toolchain:"
[[ -x "$HDC" ]] && ok "hdc: $HDC ($("$HDC" -v 2>/dev/null | head -1))" || bad "hdc not found at $HDC"
[[ -f "$HVIGORW" ]] && ok "hvigorw: $HVIGORW" || bad "hvigorw not found"
[[ -f "$HAP_SIGN_TOOL" ]] && ok "hap-sign-tool.jar present" || bad "hap-sign-tool.jar missing"
command -v swift >/dev/null && ok "swift: $(swift --version 2>/dev/null | head -1)" || bad "swift not found"
command -v java >/dev/null && ok "java: $(java -version 2>&1 | head -1)" || bad "java not found"

echo "Devices:"
if [[ -x "$HDC" ]]; then
  TARGETS="$("$HDC" list targets 2>/dev/null)"
  if [[ -z "$TARGETS" || "$TARGETS" == *"Empty"* ]]; then
    bad "no devices connected"
  else
    while IFS= read -r s; do
      s="$(echo "$s" | tr -d '[:space:]')"; [[ -z "$s" ]] && continue
      brand="$("$HDC" -t "$s" shell param get const.product.brand 2>/dev/null | tr -d '[:space:]')"
      model="$("$HDC" -t "$s" shell param get const.product.model 2>/dev/null | tr -d '[:space:]')"
      ok "$s — $brand $model"
    done <<< "$TARGETS"
  fi
fi

echo "Signing:"
if [[ -f "$HM_SIGNING_DIR/signing.env" ]]; then
  ok "signing/signing.env present"
else
  bad "signing/signing.env missing (copy scripts/signing.env.template). Real-time install needs it."
fi

echo "Device-app installed:"
if [[ -x "$HDC" && -n "${TARGETS:-}" && "$TARGETS" != *"Empty"* ]]; then
  S="$(echo "$TARGETS" | head -1 | tr -d '[:space:]')"
  if "$HDC" -t "$S" shell "bm dump -n com.harmonymirror.stream" 2>/dev/null | grep -q com.harmonymirror.stream; then
    ok "com.harmonymirror.stream installed"
  else
    bad "com.harmonymirror.stream not installed (screenshot mode will be used)"
  fi
fi
