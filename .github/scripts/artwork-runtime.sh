#!/bin/bash
set -euo pipefail

WORK="$PWD/build/artwork-runtime"
mkdir -p "$WORK"
xcrun simctl list devices available --json > "$WORK/devices.json"
DEVICE_ID=$(jq -r '.devices | to_entries[] | select(.key | contains("iOS")) | .value[] | select(.isAvailable) | .udid' "$WORK/devices.json" | head -n 1)
test -n "$DEVICE_ID"
xcrun simctl boot "$DEVICE_ID"
xcrun simctl bootstatus "$DEVICE_ID" -b
trap 'xcrun simctl shutdown "$DEVICE_ID"' EXIT

SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun swiftc -parse-as-library -sdk "$SDK" \
  -target "$(uname -m)-apple-ios26.0-simulator" \
  MeloX/Core/Artwork/AnimatedArtworkStore.swift \
  MeloX/Core/Artwork/AnimatedArtworkRequest.swift \
  MeloX/Core/Artwork/StaticArtworkVideoEncoder.swift \
  .github/scripts/artwork-runtime.swift -o "$WORK/validate-artwork"
codesign --force --sign - "$WORK/validate-artwork"

curl --fail --location --silent --show-error \
  'https://p2.music.126.net/6MhAiNsF-Je1DtG15nY5ug==/109951164497419892.jpg?param=2048y2048' \
  -o "$WORK/cover.jpg"
export SIMCTL_CHILD_ARTWORK_VIDEO_URL="$ARTWORK_VIDEO_URL"
if xcrun simctl spawn "$DEVICE_ID" "$WORK/validate-artwork" \
  "$WORK/cover.jpg" "$WORK/diagnostics.txt"; then
  exit 0
else
  RESULT=$?
  xcrun simctl spawn "$DEVICE_ID" log show --last 5m --style compact \
    --predicate 'subsystem == "moye.MeloX"' > "$WORK/diagnostics.txt"
  cat "$WORK/diagnostics.txt"
  exit "$RESULT"
fi
