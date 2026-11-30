#!/bin/sh
# One-time: create a local code-signing identity for zipsqueal, so the
# Accessibility and Microphone grants survive rebuilds.
#
# Why: macOS ties those grants to the app's designated requirement. An
# ad-hoc signature's requirement is its cdhash, which changes on every
# build, so each rebuild silently loses the grant. With this identity the
# requirement becomes
#   identifier "me.delor.zipsqueal" and certificate leaf = H"<this cert>"
# which stays the same across builds, and only this Mac's private key can
# satisfy it.
#
# What it creates, all under $ZSQ_SIGNING_DIR
# (default ~/Library/Application Support/zipsqueal/signing):
#   zipsqueal-signing.keychain-db   a dedicated keychain holding the key
#   keychain-password               its random password (mode 0600)
#   identity                        the identity's SHA-1, read by bundle.sh
# and adds that keychain to your user keychain search list (codesign only
# finds identities there). Nothing touches your login keychain. The
# certificate is self-signed and not trusted system-wide; codesign doesn't
# need it to be, and nothing else will accept it.
#
# Undo: scripts/signing-identity.sh --remove
set -eu

dir="${ZSQ_SIGNING_DIR:-$HOME/Library/Application Support/zipsqueal/signing}"
# Resolve symlinks (/var -> /private/var): the keychain search list stores
# resolved paths, and entries are matched against it exactly.
if [ -d "$dir" ]; then dir=$(cd "$dir" && pwd -P); fi
kc="$dir/zipsqueal-signing.keychain-db"
pwfile="$dir/keychain-password"
idfile="$dir/identity"
name="zipsqueal local signing ($(scutil --get LocalHostName 2>/dev/null || hostname -s))"

search_list() { security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//'; }

if [ "${1:-}" = "--remove" ]; then
  if [ -f "$kc" ]; then
    # Drop it from the search list, keeping every other entry.
    remaining=$(search_list | grep -vxF "$kc" || true)
    # shellcheck disable=SC2086
    (IFS='
'; security list-keychains -d user -s $remaining)
    security delete-keychain "$kc" 2>/dev/null || rm -f "$kc"
  fi
  rm -f "$pwfile" "$idfile"
  echo "removed the zipsqueal signing identity"
  exit 0
fi

if [ -f "$idfile" ] && [ -f "$kc" ]; then
  echo "already set up: $(cat "$idfile") in $kc"
  exit 0
fi

mkdir -p "$dir"
chmod 700 "$dir"
dir=$(cd "$dir" && pwd -P)
kc="$dir/zipsqueal-signing.keychain-db"
pwfile="$dir/keychain-password"
idfile="$dir/identity"
umask 077

add_to_search_list() {
  if ! search_list | grep -qxF "$kc"; then
    current=$(search_list)
    # shellcheck disable=SC2086
    (IFS='
'; security list-keychains -d user -s $current "$kc")
  fi
}

# Resume an interrupted setup instead of starting over: a keychain left
# behind must keep the password it was created with.
if [ -f "$kc" ]; then
  if [ ! -f "$pwfile" ]; then
    echo "found $kc from an interrupted setup, but not its password file." >&2
    echo "it can't be unlocked; run: scripts/signing-identity.sh --remove, then run this again." >&2
    exit 1
  fi
  kcpass=$(cat "$pwfile")
  security unlock-keychain -p "$kcpass" "$kc"
  echo "resuming an interrupted setup in $kc"
else
  # Password file first, keychain second: an interruption in between
  # leaves a password file and no keychain, which the next run handles.
  kcpass=$(openssl rand -hex 24)
  printf '%s' "$kcpass" > "$pwfile"
  security create-keychain -p "$kcpass" "$kc"
  security set-keychain-settings "$kc" # no auto-lock timeout
  security unlock-keychain -p "$kcpass" "$kc"
fi

has_identity() { security find-identity -p codesigning "$kc" | grep -q '[0-9])'; }

if ! has_identity; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  cat > "$tmp/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
  openssl req -x509 -newkey rsa:3072 -nodes -keyout "$tmp/key.pem" -out "$tmp/cert.pem" \
    -days 3650 -config "$tmp/cert.cnf" 2>/dev/null
  p12pass=$(openssl rand -hex 16)
  openssl pkcs12 -export -legacy -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -out "$tmp/id.p12" \
    -passout "pass:$p12pass" 2>/dev/null \
    || openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -out "$tmp/id.p12" -passout "pass:$p12pass"
  security import "$tmp/id.p12" -k "$kc" -P "$p12pass" -T /usr/bin/codesign >/dev/null
fi
# Idempotent: let codesign use the key without a GUI "allow access" prompt.
security set-key-partition-list -S apple-tool:,apple: -s -k "$kcpass" "$kc" >/dev/null
add_to_search_list

sha=$(security find-identity -p codesigning "$kc" | awk '/\)/ {print $2; exit}')
[ -n "$sha" ] || { echo "could not find the new identity in $kc" >&2; exit 1; }
printf '%s\n' "$sha" > "$idfile"
echo "created signing identity $sha (\"$name\")"
echo "next: scripts/bundle.sh, then grant Zipsqueal Accessibility and Microphone once more."
echo "after that, rebuilds keep the grants."
