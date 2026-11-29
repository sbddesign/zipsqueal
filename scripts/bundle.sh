#!/bin/sh
# Build build/Zipsqueal.app: a menu bar app bundle, so macOS asks for
# Microphone and Accessibility on behalf of "Zipsqueal" rather than the
# terminal you launched it from.
set -eu
cd "$(dirname "$0")/.."

config="${1:-release}"
swift build -c "$config"
bin="$(swift build -c "$config" --show-bin-path)"

app="build/Zipsqueal.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks"
cp "$bin/zipsqueal" "$app/Contents/MacOS/zipsqueal"
cp -R "$bin/whisper.framework" "$app/Contents/Frameworks/"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$app/Contents/MacOS/zipsqueal" 2>/dev/null || true

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>me.delor.zipsqueal</string>
  <key>CFBundleName</key><string>Zipsqueal</string>
  <key>CFBundleExecutable</key><string>zipsqueal</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1-spike</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Zipsqueal listens only while you hold the push-to-talk key, and transcribes on this Mac.</string>
</dict>
</plist>
PLIST

# Ad-hoc signature. macOS ties permission grants to it, and every rebuild
# changes it: after rebuilding, remove and re-add Zipsqueal under
# Privacy & Security > Accessibility.
codesign --force --sign - "$app/Contents/Frameworks/whisper.framework"
codesign --force --sign - --identifier me.delor.zipsqueal "$app"
echo "built $app"
