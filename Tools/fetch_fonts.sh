#!/bin/sh
# Fetches the Geist and Geist Mono static fonts (SIL Open Font Licence 1.1)
# from the pinned, checksum-verified release in Tools/sources.lock and copies
# the six weights flykType uses into Assets/Fonts. Run from anywhere:
#   sh Tools/fetch_fonts.sh
# Set FONTS_OUT and LICENCES_OUT to write somewhere other than Assets.
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
CACHE="${CACHE_DIR:-$HERE/.cache}"
OUT="${FONTS_OUT:-$ROOT/Assets/Fonts}"
LICENCES="${LICENCES_OUT:-$ROOT/Assets/Licences}"

# Downloads into its own empty folder and refuses on any checksum mismatch.
CACHE_DIR="$CACHE" sh "$HERE/fetch.sh" geist

SRC="$CACHE/geist/extracted/geist-font"
mkdir -p "$OUT" "$LICENCES"
for f in Geist-Regular Geist-Medium Geist-SemiBold; do
  cp "$SRC/Geist/ttf/$f.ttf" "$OUT/$f.ttf"
done
for f in GeistMono-Regular GeistMono-Medium GeistMono-SemiBold; do
  cp "$SRC/GeistMono/ttf/$f.ttf" "$OUT/$f.ttf"
done
cp "$SRC/OFL.txt" "$LICENCES/Geist-OFL.txt"

echo "Fonts written to $OUT"
