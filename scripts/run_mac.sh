#!/usr/bin/env bash
# Build and launch the macOS HarmonyMirror app.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/env.sh"

bash "$HERE/bundle_app.sh" "${1:-debug}"
# -n forces a fresh instance (avoids LaunchServices reusing a stale one).
open -n "$HM_PROJECT_ROOT/build/HarmonyMirror.app"
