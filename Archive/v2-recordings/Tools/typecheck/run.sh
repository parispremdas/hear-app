#!/bin/zsh
# Type-checks the whole iOS app against the installed iPhoneOS SDK, with
# FluidAudio replaced by FluidAudioStub.swift. For when the installed Xcode is
# too old to build the real package; a current Xcode should just build the project.
set -e
cd "${0:A:h}/../.."
if [[ -z "$DEVELOPER_DIR" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
out="${TMPDIR:-/tmp}/verbatim-typecheck"
mkdir -p "$out"
xcrun swiftc -sdk "$sdk" -target arm64-apple-ios17.0 -parse-as-library -emit-module \
  -module-name FluidAudio -emit-module-path "$out/FluidAudio.swiftmodule" \
  Tools/typecheck/FluidAudioStub.swift
xcrun swiftc -typecheck -sdk "$sdk" -target arm64-apple-ios17.0 -I "$out" -module-name Verbatim \
  -parse-as-library $(find Verbatim -name '*.swift')
echo "typecheck: iOS $(xcrun --sdk iphoneos --show-sdk-version) SDK, $(find Verbatim -name '*.swift' | wc -l | tr -d ' ') files, no errors"
