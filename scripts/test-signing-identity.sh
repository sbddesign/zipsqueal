#!/bin/sh
# Exercises scripts/signing-identity.sh against a scratch directory,
# including retries after interrupted setups. Restores the user keychain
# search list on exit. Run from the repo root.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
script="$here/signing-identity.sh"
export ZSQ_SIGNING_DIR="$(cd "$(mktemp -d)" && pwd -P)/signing"
kc="$ZSQ_SIGNING_DIR/zipsqueal-signing.keychain-db"
orig_list=$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')
cleanup() {
  security delete-keychain "$kc" 2>/dev/null || true
  # shellcheck disable=SC2086
  (IFS='
'; security list-keychains -d user -s $orig_list)
  rm -rf "$(dirname "$ZSQ_SIGNING_DIR")"
}
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
count_ids() { security find-identity -p codesigning "$kc" | grep -c '[0-9])' || true; }

echo "1. interrupted after create-keychain (password file + empty keychain, not in search list)"
mkdir -p "$ZSQ_SIGNING_DIR"; chmod 700 "$ZSQ_SIGNING_DIR"
printf 'partialpass' > "$ZSQ_SIGNING_DIR/keychain-password"
security create-keychain -p partialpass "$kc"
out=$("$script"); echo "$out" | grep -q "resuming" || fail "did not resume"
[ "$(cat "$ZSQ_SIGNING_DIR/keychain-password")" = partialpass ] || fail "password file was overwritten"
[ "$(count_ids)" = 1 ] || fail "expected 1 identity, got $(count_ids)"
[ -s "$ZSQ_SIGNING_DIR/identity" ] || fail "no identity file"
security list-keychains -d user | grep -qF "$kc" || fail "keychain not in search list"
# Count only this scratch keychain: a real identity may also be listed.
[ "$(security list-keychains -d user | grep -cF "\"$kc\"")" = 1 ] || fail "search list entry duplicated"

echo "2. interrupted after import (identity in keychain, no identity file)"
rm "$ZSQ_SIGNING_DIR/identity"
out=$("$script"); echo "$out" | grep -q "resuming" || fail "did not resume"
[ "$(count_ids)" = 1 ] || fail "re-imported: $(count_ids) identities"
[ -s "$ZSQ_SIGNING_DIR/identity" ] || fail "no identity file"

echo "3. complete setup is a no-op"
out=$("$script"); echo "$out" | grep -q "already set up" || fail "not idempotent"

echo "4. keychain without its password file is refused, not clobbered"
mv "$ZSQ_SIGNING_DIR/keychain-password" "$ZSQ_SIGNING_DIR/pw.bak"; rm "$ZSQ_SIGNING_DIR/identity"
if "$script" 2>/dev/null; then fail "should refuse a keychain it can't unlock"; fi
[ -f "$kc" ] || fail "keychain was deleted"
mv "$ZSQ_SIGNING_DIR/pw.bak" "$ZSQ_SIGNING_DIR/keychain-password"

echo "5. --remove"
"$script" --remove >/dev/null
[ ! -f "$kc" ] || fail "keychain still there"
if security list-keychains -d user | grep -qF "$kc"; then fail "still in search list"; fi
[ "$(security list-keychains -d user | grep -cF "\"$kc\"" || true)" = 0 ] || fail "duplicate search-list entries"
echo "all signing-identity checks passed"
