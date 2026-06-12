#!/usr/bin/env bash
# Run swift test on macOS with the Command Line Tools-only toolchain.
#
# The Swift Testing framework ships as Testing.framework (not a plain module),
# so the SPM-generated test runner can only discover tests once a symlink
# pointing at the framework's swiftmodule directory exists inside the build
# Modules folder.  This script ensures that symlink is present before calling
# swift test.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

TRIPLE="arm64-apple-macosx"
BUILD_MODULES=".build/${TRIPLE}/debug/Modules"
TESTING_MODULE="/Library/Developer/CommandLineTools/Library/Developer/Frameworks/Testing.framework/Modules/Testing.swiftmodule"

# Build first so the Modules directory exists.
swift build

# Create the symlink that lets the runner's -I path find Testing.
if [ ! -e "${BUILD_MODULES}/Testing.swiftmodule" ]; then
    ln -sf "${TESTING_MODULE}" "${BUILD_MODULES}/Testing.swiftmodule"
    echo "Created Testing.swiftmodule symlink in ${BUILD_MODULES}"
fi

# Force the runner to recompile so canImport(Testing) is evaluated with
# the symlink in place.
rm -f .build/"${TRIPLE}"/debug/HarmonyMirrorPackageTests.build/runner.swift.o \
      .build/"${TRIPLE}"/debug/Modules/HarmonyMirrorPackageTests.swiftmodule 2>/dev/null || true

swift test "$@"
