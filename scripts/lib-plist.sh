# Sourced by scripts/bundle.sh and scripts/test-plist.sh.
#
# write_info_plist <out> <version> <build> <git-description>
# Writes the app's Info.plist. The fixed keys come from the template below.
# The three values that come from outside (VERSION, the commit count and
# `git describe`, which includes tag names) are set with plutil, which
# escapes them, so a tag like `v1&2<b>` can't break the XML (#17). The
# result is linted and every value is read back.
write_info_plist() {
  out="$1"; v="$2"; b="$3"; g="$4"
  cat > "$out" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>me.delor.zipsqueal</string>
  <key>CFBundleName</key><string>Zipsqueal</string>
  <key>CFBundleExecutable</key><string>zipsqueal</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string></string>
  <key>CFBundleVersion</key><string></string>
  <key>ZSQGitDescription</key><string></string>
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
  plutil -replace CFBundleShortVersionString -string "$v" "$out"
  plutil -replace CFBundleVersion -string "$b" "$out"
  plutil -replace ZSQGitDescription -string "$g" "$out"
  plutil -lint -s "$out" || { echo "Info.plist does not lint: $out" >&2; return 1; }
  check_plist_value "$out" CFBundleShortVersionString "$v" &&
    check_plist_value "$out" CFBundleVersion "$b" &&
    check_plist_value "$out" ZSQGitDescription "$g"
}

check_plist_value() {
  got="$(plutil -extract "$2" raw -o - "$1")" || return 1
  [ "$got" = "$3" ] || { echo "Info.plist $2 is '$got', expected '$3'" >&2; return 1; }
}
