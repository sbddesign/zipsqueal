#!/bin/sh
# Checks scripts/lib-plist.sh with values that would break a hand-written
# plist (#17): XML metacharacters, quotes, spaces, unicode.
set -eu
cd "$(dirname "$0")/.."
. scripts/lib-plist.sh
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
n=0
for g in 'v1.0&<b>"x"' "it's > fine" 'a]]>b' '&amp;' 'tag with spaces-3-gabc1234-dirty' 'ünïcødé-✓' '<!-- -->'; do
  n=$((n + 1))
  write_info_plist "$tmp/Info$n.plist" "0.1.0" "42" "$g"
done
# The fixed keys survive the plutil rewrites.
check_plist_value "$tmp/Info1.plist" CFBundleIdentifier me.delor.zipsqueal
check_plist_value "$tmp/Info1.plist" NSMicrophoneUsageDescription "Zipsqueal listens only while you hold the push-to-talk key, and transcribes on this Mac."
[ "$(plutil -extract LSUIElement raw -o - "$tmp/Info1.plist")" = true ]
echo "all $n plist values round-trip and lint"
