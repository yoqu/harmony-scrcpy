#!/usr/bin/env bash
# Centralized environment for the HarmonyOS scrcpy-class project.
# Source this from other scripts:  source "$(dirname "$0")/env.sh"
set -euo pipefail

# Root of the Huawei/OpenHarmony command-line-tools install.
export HM_CLT="${HM_CLT:-/Users/yoqu/Downloads/command-line-tools}"
export HM_SDK="${HM_SDK:-$HM_CLT/sdk/default/openharmony}"
export HM_TOOLCHAINS="${HM_TOOLCHAINS:-$HM_SDK/toolchains}"
export HDC="${HDC:-$HM_TOOLCHAINS/hdc}"
export HVIGORW="${HVIGORW:-$HM_CLT/bin/hvigorw}"
export HAP_SIGN_TOOL="${HAP_SIGN_TOOL:-$HM_TOOLCHAINS/lib/hap-sign-tool.jar}"

# Project layout
export HM_PROJECT_ROOT="${HM_PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
export HM_MAC_DIR="$HM_PROJECT_ROOT/mac"
export HM_DEVICE_DIR="$HM_PROJECT_ROOT/device"
export HM_SIGNING_DIR="${HM_SIGNING_DIR:-$HM_PROJECT_ROOT/signing}"

hm_require() {
  local p="$1" name="$2"
  if [[ ! -e "$p" ]]; then
    echo "ERROR: $name not found at: $p" >&2
    return 1
  fi
}

hdc() { "$HDC" "$@"; }
export -f hdc 2>/dev/null || true
