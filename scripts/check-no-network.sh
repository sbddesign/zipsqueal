#!/bin/sh
# Fails if the built app, or the whisper framework it loads, imports any
# networking symbols or frameworks. The unit test NoNetworkTests covers the
# Swift sources; this covers what actually got linked.
set -eu
cd "$(dirname "$0")/.."
bin="$(swift build -c "${1:-release}" --show-bin-path)"
[ -x "$bin/zipsqueal" ] || swift build -c "${1:-release}"

status=0
for f in "$bin/zipsqueal" "$bin/whisper.framework/whisper"; do
  [ -e "$f" ] || { echo "missing $f" >&2; exit 1; }
  # Fail loudly if nm/otool can't read the file; an empty result from a
  # failed nm would otherwise read as "no network symbols".
  nm -u -arch arm64 "$f" >/dev/null || { echo "nm failed on $f" >&2; exit 1; }
  otool -L -arch arm64 "$f" >/dev/null || { echo "otool failed on $f" >&2; exit 1; }
  syms="$(nm -u -arch arm64 "$f" | grep -E '^_(socket|connect|getaddrinfo|gethostbyname|sendto|recvfrom|nw_|CFSocket|CFStream|CFHTTP|CFNetwork)|NSURLSession|NSURLConnection|URLSession' || true)"
  libs="$(otool -L -arch arm64 "$f" | grep -E 'Network.framework|CFNetwork|libcurl' || true)"
  if [ -n "$syms$libs" ]; then
    echo "NETWORK in $f:"; echo "$syms"; echo "$libs"; status=1
  else
    echo "no network symbols: $f"
  fi
done
exit $status
