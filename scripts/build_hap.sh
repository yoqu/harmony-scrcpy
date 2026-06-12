#!/usr/bin/env bash
# Build the device HAP (unsigned) via the bundled hvigor.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/env.sh"

export DEVECO_SDK_HOME="$HM_CLT/sdk"
export OHPM_HOME="$HM_CLT/ohpm"
export PATH="$HM_CLT/ohpm/bin:$PATH"

cd "$HM_DEVICE_DIR"
echo "==> Building HAP with hvigor…" >&2
bash "$HVIGORW" assembleHap -p product=default --no-daemon "$@" 1>&2

# Prefer a signed HAP (produced when DevEco auto-signing has populated
# signingConfigs in build-profile.json5); fall back to the unsigned artifact.
SIGNED="$(find "$HM_DEVICE_DIR/entry/build" -name "*-signed.hap" ! -name "*-unsigned.hap" | head -1)"
UNSIGNED="$(find "$HM_DEVICE_DIR/entry/build" -name "*-unsigned.hap" | head -1)"
HAP="${SIGNED:-$UNSIGNED}"
echo "==> HAP: $HAP" >&2
# Only the path goes to stdout so callers can capture it.
echo "$HAP"
