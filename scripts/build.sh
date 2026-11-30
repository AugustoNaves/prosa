#!/bin/bash
# Builds the app and assembles "build/Prosa.app" (does not install it).
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Prosa"
BUNDLE_ID="local.meetingminutes"
APP="build/$APP_NAME.app"

if ! command -v swift >/dev/null 2>&1; then
  echo "The Swift compiler is missing. Run:  xcode-select --install  and try again."
  exit 1
fi

echo "==> Building (the first build takes about a minute)…"
# No folder names of this Mac inside the app (they would reveal who built it and where).
MAP=(-Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=." -Xcxx "-ffile-prefix-map=$PWD=.")
swift build -c release --arch arm64 "${MAP[@]}"
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

echo "==> Assembling the app…"
mkdir -p build
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MeetingMinutes" "$APP/Contents/MacOS/MeetingMinutes"
strip -S -x "$APP/Contents/MacOS/MeetingMinutes"
if LC_ALL=C grep -aqF "$HOME/" "$APP/Contents/MacOS/MeetingMinutes"; then
  echo "The app contains folder names of this Mac ($HOME); not continuing."
  exit 1
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"

# The licenses of the code inside the app travel with it.
mkdir -p "$APP/Contents/Resources/Licenses"
cp LICENSE "$APP/Contents/Resources/Licenses/Prosa.txt"
cp Vendor/FluidAudio/LICENSE "$APP/Contents/Resources/Licenses/FluidAudio.txt"
cp Vendor/FluidAudio/ThirdPartyLicenses/fastcluster-LICENSE.md "$APP/Contents/Resources/Licenses/fastcluster.md"
cp Vendor/FluidAudio/ThirdPartyLicenses/vbx-LICENSE.md "$APP/Contents/Resources/Licenses/vbx.md"
chmod u+w "$APP/Contents/Resources/Licenses/"*

if [ ! -f build/AppIcon.icns ]; then
  echo "==> Drawing the icon…"
  if swiftc -O scripts/make-icon.swift -o build/make-icon 2>/dev/null; then
    build/make-icon build/AppIcon.icns || echo "   (icon skipped)"
  fi
fi
if [ -f build/AppIcon.icns ]; then
  cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

echo "==> Signing (local ad-hoc signature, no developer account needed)…"
codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
codesign --verify "$APP"

echo "Done: $APP"
