#!/usr/bin/env bash
# Builds "PhoneBox Server.app" (window + menu bar app that runs the PhoneBox agent for the iPhone) without an Xcode project.
#   ./build.sh            build into mac-server/build/
#   ./build.sh --install  also copy it to ~/Applications and open it
set -euo pipefail
cd "$(dirname "$0")"

app="build/PhoneBox Server.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"

# one binary for Apple silicon and Intel; the agent control and chat relay are shared with the Starter
for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -parse-as-library -module-name PhoneBoxServer -target "$arch-apple-macos13.0" \
    PhoneBoxServer.swift ../mac-starter/AgentController.swift ../mac-starter/ChatRelay.swift -o "build/PhoneBoxServer-$arch"
done
lipo -create build/PhoneBoxServer-arm64 build/PhoneBoxServer-x86_64 -output "$app/Contents/MacOS/PhoneBoxServer"
rm build/PhoneBoxServer-arm64 build/PhoneBoxServer-x86_64

# icon: the phone app's icon
icon=../PhoneBox/Assets.xcassets/AppIcon.appiconset/icon.png
if [ -f "$icon" ]; then
  set_dir="build/AppIcon.iconset"
  rm -rf "$set_dir"; mkdir -p "$set_dir"
  for size in 16 32 128 256 512; do
    sips -z $size $size "$icon" --out "$set_dir/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$icon" --out "$set_dir/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$set_dir" -o "$app/Contents/Resources/AppIcon.icns"
  rm -rf "$set_dir"
fi

codesign --force --sign - "$app" >/dev/null
echo "built: mac-server/$app"

if [ "${1:-}" = "--install" ]; then
  mkdir -p "$HOME/Applications"
  osascript -e 'tell application "PhoneBox Server" to quit' >/dev/null 2>&1 || true
  rm -rf "$HOME/Applications/PhoneBox Server.app"
  cp -R "$app" "$HOME/Applications/"
  open "$HOME/Applications/PhoneBox Server.app"
  echo "installed: ~/Applications/PhoneBox Server.app"
fi
