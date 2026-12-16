#!/bin/sh
# Downloads every source listed in Tools/sources.lock into Tools/.cache/<folder>/
# and verifies its SHA-256. Stops at the first mismatch. Downloads are untrusted
# data: each folder is recreated empty, nothing downloaded is ever executed, and
# archives are only unpacked (never run).
#
# Usage: sh Tools/fetch.sh [folder ...]
#   With no arguments every source is fetched; otherwise only the named cache
#   folders (for example: sh Tools/fetch.sh geist).
# Set CACHE_DIR to use another cache location.
set -eu

# Largest download allowed. The biggest source is about 36 MB; this leaves plenty of room
# while stopping a misbehaving server from filling the disk. curl's --max-filesize only stops
# a download whose size isn't announced up front on curl 8.4 or later, so the size is also
# checked after each download, before hashing.
MAX_BYTES=268435456  # 256 MB

HERE="$(cd "$(dirname "$0")" && pwd)"
LOCK="$HERE/sources.lock"
CACHE="${CACHE_DIR:-$HERE/.cache}"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

wanted() {
  [ "$#" -eq 0 ] && return 0
  target="$1"; shift
  for w in "$@"; do [ "$w" = "$target" ] && return 0; done
  return 1
}

# Folders to fetch, then start each one empty.
folders=$(grep -v '^#' "$LOCK" | grep -v '^$' | awk '{print $3}' | sed 's|/.*||' | sort -u)
# Every folder asked for must be in the lock file.
for arg in "$@"; do
  found=no
  for d in $folders; do [ "$d" = "$arg" ] && found=yes; done
  if [ "$found" = no ]; then echo "unknown folder: $arg (not in $LOCK)" >&2; exit 1; fi
done
for d in $folders; do
  case "$d" in ''|.*|*/*) echo "bad folder name: $d" >&2; exit 1 ;; esac
  if wanted "$d" "$@"; then rm -rf "${CACHE:?}/$d"; mkdir -p "$CACHE/$d"; fi
done

# The `|| [ -n "$url" ]` also reads a last line with no newline at the end.
while read -r url hash name || [ -n "$url" ]; do
  case "$url" in ''|'#'*) continue ;; esac
  case "$name" in /*|*..*) echo "bad path: $name" >&2; exit 1 ;; esac
  folder="${name%%/*}"
  wanted "$folder" "$@" || continue
  tmp="$CACHE/$folder/.download.$$"
  curl --fail --location --proto '=https' --max-filesize "$MAX_BYTES" --silent --show-error -o "$tmp" "$url"
  size=$(wc -c < "$tmp" | tr -d ' ')
  if [ "$size" -gt "$MAX_BYTES" ]; then
    rm -f "$tmp"
    echo "TOO LARGE: $name is $size bytes (limit $MAX_BYTES)" >&2
    exit 1
  fi
  actual="$(sha256 "$tmp")"
  if [ "$actual" != "$hash" ]; then
    rm -f "$tmp"
    echo "CHECKSUM MISMATCH for $name" >&2
    echo "  url:      $url" >&2
    echo "  expected: $hash" >&2
    echo "  actual:   $actual" >&2
    exit 1
  fi
  mv "$tmp" "$CACHE/$name"
  echo "ok  $name"
done < "$LOCK"

# Unpack the verified archives (read only; nothing is executed).
for d in scowl-en_GB-ise scowl-en_AU scowl-en_AU-large; do
  if wanted "$d" "$@"; then
    for z in "$CACHE/$d"/*.zip; do unzip -o -q "$z" -d "$CACHE/$d"; done
  fi
done
if wanted cldr "$@"; then
  mkdir -p "$CACHE/cldr-licence"
  unzip -p "$CACHE/cldr/cldr-common-49.zip" LICENSE > "$CACHE/cldr-licence/LICENSE"
fi
if wanted geist "$@"; then
  mkdir -p "$CACHE/geist/extracted"
  unzip -q "$CACHE/geist/geist-font-v1.10.0.zip" -d "$CACHE/geist/extracted"
fi
echo "All requested sources verified."
