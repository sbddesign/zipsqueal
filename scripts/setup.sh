#!/bin/sh
# One command to build zipsqueal from a fresh clone, or to update it later.
# Safe to run again: each step skips what is already done.
#
#   scripts/setup.sh              signing identity, both models, build/Zipsqueal.app
#   scripts/setup.sh --install    also copy the app to /Applications
#                                 (~/Applications if /Applications isn't writable)
#   scripts/setup.sh --restart    also quit a running Zipsqueal and open the new one
#
# Steps:
#   1. scripts/signing-identity.sh   once; keeps permission grants across rebuilds
#   2. scripts/fetch-model.sh        speech model (148 MB), skipped when verified
#   3. scripts/fetch-model.sh silero voice detector (885 KB), skipped when verified
#   4. scripts/bundle.sh             builds build/Zipsqueal.app
# Steps 2 and 3 and SwiftPM's first build are the only network access; the
# app itself has none.
set -eu
cd "$(dirname "$0")/.."

install=0 restart=0
for a in "$@"; do
  case "$a" in
    --install) install=1 ;;
    --restart) restart=1 ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $a (try --help)" >&2; exit 64 ;;
  esac
done

[ "$(uname)" = Darwin ] || { echo "zipsqueal builds on macOS only" >&2; exit 1; }
command -v swift >/dev/null || { echo "needs Swift: install Xcode or run xcode-select --install" >&2; exit 1; }

step() { printf '\n== %s\n' "$1"; }

step "1/4 signing identity"
scripts/signing-identity.sh

step "2/4 speech model"
scripts/fetch-model.sh

step "3/4 voice detector"
scripts/fetch-model.sh silero

step "4/4 build"
scripts/bundle.sh

app="build/Zipsqueal.app"
if [ "$install" = 1 ]; then
  dest="${ZSQ_INSTALL_DIR:-}"
  if [ -z "$dest" ]; then
    if [ -w /Applications ]; then dest=/Applications; else dest="$HOME/Applications"; fi
  fi
  mkdir -p "$dest"
  step "install to $dest"
  rm -rf "$dest/Zipsqueal.app.new"
  # ditto keeps the code signature intact; swap in place only once copied.
  ditto "$app" "$dest/Zipsqueal.app.new"
  rm -rf "$dest/Zipsqueal.app"
  mv "$dest/Zipsqueal.app.new" "$dest/Zipsqueal.app"
  app="$dest/Zipsqueal.app"
  echo "installed $app"
fi

if [ "$restart" = 1 ]; then
  step "restart"
  if pgrep -x zipsqueal >/dev/null; then
    osascript -e 'quit app id "me.delor.zipsqueal"' >/dev/null 2>&1 || true
    i=0
    while pgrep -x zipsqueal >/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
    if pgrep -x zipsqueal >/dev/null; then pkill -x zipsqueal || true; sleep 0.5; fi
    echo "quit the running Zipsqueal"
  fi
  open "$app"
  echo "opened $app"
fi

printf '\nDone.'
if [ "$restart" = 0 ]; then printf ' Open it with: open "%s"' "$app"; fi
printf '\nFirst launch: grant Accessibility and Microphone when macOS asks.\n'
