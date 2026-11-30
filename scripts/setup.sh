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
  # Copy into a unique staging folder next to the target (same volume), so
  # concurrent runs never share it, then put it in place in one step: a
  # exclusive rename when there is no app yet (RENAME_EXCL), an atomic
  # swap (RENAME_SWAP) when there is. The old app stays whole throughout.
  stage="$(mktemp -d "$dest/.Zipsqueal-install.XXXXXX")"
  trap 'rm -rf "$stage"' EXIT
  ditto "$app" "$stage/Zipsqueal.app"
  /usr/bin/python3 -I - "$stage/Zipsqueal.app" "$dest/Zipsqueal.app" <<'PY'
import ctypes, errno, os, sys
libc = ctypes.CDLL(None, use_errno=True)
src, dst = os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2])
RENAME_SWAP, RENAME_EXCL = 0x2, 0x4
# First install: exclusive rename, so two installers racing can't nest one
# app inside the other. If an app is already there, swap atomically.
if libc.renamex_np(src, dst, RENAME_EXCL) != 0:
    e = ctypes.get_errno()
    if e != errno.EEXIST or libc.renamex_np(src, dst, RENAME_SWAP) != 0:
        sys.exit("install: couldn't put the new app in place: " + os.strerror(ctypes.get_errno()))
PY
  # After a swap the old app sits in the staging folder; the trap removes it.
  rm -rf "$stage"; trap - EXIT
  app="$dest/Zipsqueal.app"
  echo "installed $app"
fi

if [ "$restart" = 1 ]; then
  step "restart"
  # Only the menu bar app: instances registered with LaunchServices under
  # its bundle id. CLI runs of the same binary (vad-calibrate, transcribe)
  # aren't registered there, so they are never touched.
  pids() { for a in $(lsappinfo find bundleid=me.delor.zipsqueal); do lsappinfo info -only pid "$a" | sed -n 's/^"pid"=//p'; done; }
  waitgone() { i=0; while [ -n "$(pids)" ] && [ "$i" -lt "$1" ]; do sleep 0.1; i=$((i + 1)); done; [ -z "$(pids)" ]; }
  if [ -n "$(pids)" ]; then
    osascript -e 'quit app id "me.delor.zipsqueal"' >/dev/null 2>&1 || true
    if ! waitgone 30; then
      for p in $(pids); do kill "$p" 2>/dev/null || true; done
      if ! waitgone 30; then
        echo "Zipsqueal (pid $(pids | tr '\n' ' ')) didn't quit; not opening the new build. Quit it and run: open \"$app\"" >&2
        exit 1
      fi
    fi
    echo "quit the running Zipsqueal"
  fi
  open "$app"
  echo "opened $app"
fi

printf '\nDone.'
if [ "$restart" = 0 ]; then printf ' Open it with: open "%s"' "$app"; fi
printf '\nFirst launch: grant Accessibility and Microphone when macOS asks.\n'
