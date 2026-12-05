#!/bin/bash
# Build Claude Profiles.app and install it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Claude Profiles.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"

swiftc -O -target arm64-apple-macos14.0 \
  -framework AppKit -framework Carbon -framework ServiceManagement \
  -o "$APP/Contents/MacOS/ClaudeProfiles" main.swift

codesign --force --sign - "$APP"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  pkill -x ClaudeProfiles 2>/dev/null || true
  rm -rf "$HOME/Applications/Claude Profiles.app"
  cp -R "$APP" "$HOME/Applications/"
  echo "Installed to ~/Applications/Claude Profiles.app"
fi
echo "Built $APP"
