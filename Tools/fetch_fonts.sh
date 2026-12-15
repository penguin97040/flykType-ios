#!/bin/sh
# Fetches the Geist and Geist Mono static fonts (SIL Open Font Licence 1.1)
# from the official release and copies the six weights flykType uses into
# Assets/Fonts. Run from anywhere: sh Tools/fetch_fonts.sh
set -eu

VERSION="v1.10.0"
URL="https://github.com/vercel/geist-font/releases/download/${VERSION}/geist-font-${VERSION}.zip"

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
CACHE="$HERE/.cache/geist"
OUT="$ROOT/Assets/Fonts"

# The download goes in its own empty directory and is never executed.
rm -rf "$CACHE"
mkdir -p "$CACHE/extracted" "$OUT" "$ROOT/Assets/Licences"
curl -fsSL -o "$CACHE/geist-font.zip" "$URL"
unzip -q "$CACHE/geist-font.zip" -d "$CACHE/extracted"

for f in Geist-Regular Geist-Medium Geist-SemiBold; do
  cp "$CACHE/extracted/geist-font/Geist/ttf/$f.ttf" "$OUT/$f.ttf"
done
for f in GeistMono-Regular GeistMono-Medium GeistMono-SemiBold; do
  cp "$CACHE/extracted/geist-font/GeistMono/ttf/$f.ttf" "$OUT/$f.ttf"
done
cp "$CACHE/extracted/geist-font/OFL.txt" "$ROOT/Assets/Licences/Geist-OFL.txt"

echo "Fonts written to $OUT"
