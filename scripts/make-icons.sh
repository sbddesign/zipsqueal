#!/bin/sh
# Regenerates the committed icon files from their SVG sources:
#   assets/icon.svg    -> assets/AppIcon.icns  (app icon, About box, Finder)
#   (assets/menubar.svg is the reference drawing for the menu bar icon,
#   which MenuBarIcon draws in code; see About.swift and #19.)
# Only needed when the artwork changes; bundle.sh just copies the results.
# Needs rsvg-convert (brew install librsvg) and iconutil (ships with macOS).
set -eu
cd "$(dirname "$0")/.."
command -v rsvg-convert >/dev/null || { echo "needs rsvg-convert: brew install librsvg" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
set_dir="$tmp/AppIcon.iconset"
mkdir "$set_dir"
for s in 16 32 128 256 512; do
  rsvg-convert -w "$s" -h "$s" assets/icon.svg -o "$set_dir/icon_${s}x${s}.png"
  d=$((s * 2))
  rsvg-convert -w "$d" -h "$d" assets/icon.svg -o "$set_dir/icon_${s}x${s}@2x.png"
done
iconutil -c icns "$set_dir" -o assets/AppIcon.icns
echo "wrote assets/AppIcon.icns"
