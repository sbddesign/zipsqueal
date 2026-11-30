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
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp "$bin/zipsqueal" "$app/Contents/MacOS/zipsqueal"
# Icons are generated from assets/*.svg by scripts/make-icons.sh and committed.
cp assets/AppIcon.icns assets/menubar.pdf "$app/Contents/Resources/"

# Versions. CFBundleShortVersionString must be three period-separated
# integers (Apple). It is the vX.Y.Z tag on HEAD when there is one, else the
# VERSION file. ZSQGitDescription is the exact source state for About:
# git describe (v0.1.0-3-gabc1234, or the commit when there are no tags,
# with -dirty for uncommitted changes). CFBundleVersion is the commit count.
version="$(git tag --points-at HEAD --list 'v[0-9]*.[0-9]*.[0-9]*' | sed 's/^v//' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1 || true)"
[ -n "$version" ] || version="$(tr -d '[:space:]' < VERSION)"
echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "VERSION must be X.Y.Z, got '$version'" >&2; exit 1; }
gitdesc="$(git describe --tags --always --dirty 2>/dev/null || echo unknown)"
build="$(git rev-list --count HEAD 2>/dev/null || echo 0)"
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
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>ZSQGitDescription</key><string>$gitdesc</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Stephen DeLorme. MIT License.</string>
  <key>ZSQRepositoryURL</key><string>https://github.com/sbddesign/zipsqueal</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Zipsqueal listens only while you hold the push-to-talk key, and transcribes on this Mac.</string>
</dict>
</plist>
PLIST

# Signing. macOS ties the Accessibility and Microphone grants to the
# app's designated requirement. With the local identity from
# scripts/signing-identity.sh that requirement is stable, so grants survive
# rebuilds. Without it the signature is ad hoc, its requirement is the
# cdhash, and every rebuild silently drops the grants.
signdir="${ZSQ_SIGNING_DIR:-$HOME/Library/Application Support/zipsqueal/signing}"
if [ -f "$signdir/identity" ] && [ -f "$signdir/keychain-password" ]; then
  identity="$(cat "$signdir/identity")"
  security unlock-keychain -p "$(cat "$signdir/keychain-password")" "$signdir/zipsqueal-signing.keychain-db"
  codesign --force --sign "$identity" "$app/Contents/Frameworks/whisper.framework"
  codesign --force --sign "$identity" --identifier me.delor.zipsqueal "$app"
  echo "signed with the local zipsqueal identity $identity"
else
  codesign --force --sign - "$app/Contents/Frameworks/whisper.framework"
  codesign --force --sign - --identifier me.delor.zipsqueal "$app"
  echo "WARNING: ad-hoc signature. Accessibility and Microphone grants will be lost on every rebuild." >&2
  echo "         Run scripts/signing-identity.sh once to fix that." >&2
fi
codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => /designated requirement: /p'
echo "built $app (version $version, $gitdesc, build $build)"
