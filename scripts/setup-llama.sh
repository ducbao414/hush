#!/bin/bash
# Builds Packages/Llama/llama.xcframework (not committed) for Hush's next-word prediction:
# llama.cpp's official iOS framework, plus an empty iOS Simulator stub so the project still builds and
# tests in the Simulator (the official release has no Simulator build; predictions are off there).
# Run once after cloning, and again after changing the release below.
set -euo pipefail

RELEASE=b13098
SHA256=a7649dca2acb10f61a30bf977a1855883c5615a404cbc2f809f375077fb4fd7f

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Packages/Llama/llama.xcframework"
STAMP="$OUT/.release"
if [[ -f "$STAMP" && "$(cat "$STAMP")" == "$RELEASE" ]]; then
  echo "llama.xcframework ($RELEASE) is already set up."
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Downloading llama.cpp ${RELEASE}…"
curl -fsSL -o "$WORK/llama.zip" "https://github.com/ggml-org/llama.cpp/releases/download/$RELEASE/llama-$RELEASE-xcframework.zip"
echo "$SHA256  $WORK/llama.zip" | shasum -a 256 -c - >/dev/null
unzip -q "$WORK/llama.zip" -d "$WORK/zip"
DEVICE="$WORK/zip/build-apple/llama.xcframework/ios-arm64/llama.framework"

echo "Building the Simulator stub…"
STUB="$WORK/sim/llama.framework"
mkdir -p "$STUB"
cp -R "$DEVICE/Headers" "$DEVICE/Modules" "$DEVICE/Info.plist" "$STUB/"
echo 'void hush_llama_simulator_stub(void) {}' > "$WORK/stub.c"
xcrun -sdk iphonesimulator clang -target arm64-apple-ios18.0-simulator -dynamiclib \
  -install_name @rpath/llama.framework/llama -o "$STUB/llama" "$WORK/stub.c"

rm -rf "$OUT"
xcodebuild -create-xcframework -framework "$DEVICE" -framework "$STUB" -output "$OUT" >/dev/null
echo "$RELEASE" > "$STAMP"
echo "Done: $OUT"
