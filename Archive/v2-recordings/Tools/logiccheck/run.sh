#!/bin/zsh
# Compiles the app's platform-independent sources for macOS and runs the checks.
# Needs a macOS 14+ SDK (Observation); uses whichever Xcode is installed.
set -e
cd "${0:A:h}/../.."
if [[ -z "$DEVELOPER_DIR" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
out="${TMPDIR:-/tmp}/verbatim-logiccheck"
xcrun swiftc -O -target arm64-apple-macos14 -module-name Verbatim \
  Verbatim/Core/*.swift Verbatim/Store/Library.swift Verbatim/Audio/AudioFiles.swift Verbatim/Audio/StreamConverter.swift \
  Tools/logiccheck/main.swift -o "$out"
"$out"
