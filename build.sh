#!/bin/bash
# Build Claude Profiles.app and install it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

APP="build.noindex/Claude Profiles.app"   # .noindex: keep Spotlight from listing a second copy
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -target arm64-apple-macos14.0 \
  -framework AppKit -framework Carbon -framework ServiceManagement \
  -o "$APP/Contents/MacOS/ClaudeProfiles" main.swift

codesign --force --sign - "$APP"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  pkill -x ClaudeProfiles 2>/dev/null || true
  rm -rf "$HOME/Applications/Claude Profiles.app"
  cp -R "$APP" "$HOME/Applications/"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/Claude Profiles.app"
  mdimport "$HOME/Applications/Claude Profiles.app" 2>/dev/null || true
  echo "Installed to ~/Applications/Claude Profiles.app"
fi
echo "Built $APP"
