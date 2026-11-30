#!/bin/sh
# Download the whisper model once and verify it. This is the only network
# access zipsqueal needs, and it happens here, not in the app.
#   scripts/fetch-model.sh            # base.en (148 MB), the spike default
#   scripts/fetch-model.sh base.en-q5_1   # quantized, 60 MB
#   scripts/fetch-model.sh silero         # voice activity detector (885 KB), gates push-to-talk (#33)
set -eu

name="${1:-base.en}"
# Pinned Hugging Face revision of ggerganov/whisper.cpp; sha256 is the LFS oid.
rev="5359861c739e955e79d9a303bcbc70fb988958b1"
case "$name" in
  base.en)      sha="a03779c86df3323075f5e796cb2ce5029f00ec8869eee3fdfb897afe36c6d002" ;;
  base.en-q5_1) sha="4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f" ;;
  small.en)     sha="c6138d6d58ecc8322097e0f987c32f1be8bb0a18532a3f88f734d1bbf9c41e5d" ;;
  # Silero VAD v5.1.2 converted for whisper.cpp's built-in VAD, from a
  # pinned revision of ggml-org/whisper-vad.
  silero)       sha="29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf" ;;
  *) echo "unknown model: $name (base.en, base.en-q5_1, small.en, silero)" >&2; exit 64 ;;
esac

dir="${ZSQ_MODEL_DIR:-$HOME/Library/Application Support/zipsqueal/models}"
file="$dir/ggml-$name.bin"
[ "$name" = silero ] && file="$dir/ggml-silero-v5.1.2.bin"
mkdir -p "$dir"

check() { [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" = "$sha" ]; }

if [ -f "$file" ] && check "$file"; then
  echo "ok: $file (sha256 verified)"
  exit 0
fi

tmp="$file.part"
url="https://huggingface.co/ggerganov/whisper.cpp/resolve/$rev/ggml-$name.bin"
[ "$name" = silero ] && url="https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v5.1.2.bin"
echo "downloading $url"
curl -fL --proto '=https' -o "$tmp" "$url"
if ! check "$tmp"; then
  echo "sha256 mismatch for $tmp; not installing it" >&2
  rm -f "$tmp"
  exit 1
fi
mv "$tmp" "$file"
echo "ok: $file (sha256 verified)"
[ "$name" = base.en ] || [ "$name" = silero ] || echo "use it with: ZSQ_MODEL=\"$file\" zipsqueal"
