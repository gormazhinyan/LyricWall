#!/bin/bash
set -euo pipefail

MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
if [ "$MAJOR" -lt 14 ]; then
  echo "LyricWall requires macOS 14 or later." >&2
  exit 1
fi

URL="${LYRICWALL_DMG_URL:-https://github.com/gormazhinyan/LyricWall/releases/latest/download/LyricWall.dmg}"
WORK="$(mktemp -d)"
DMG="$WORK/LyricWall.dmg"
MNT="$WORK/mnt"
MOUNTED=0

cleanup() {
  if [ "$MOUNTED" -eq 1 ]; then
    hdiutil detach "$MNT" -force >/dev/null 2>&1 || true
  fi
  rm -rf "${WORK:?}"
}
trap cleanup EXIT

if [ -n "${LYRICWALL_DMG_FILE:-}" ]; then
  cp "$LYRICWALL_DMG_FILE" "$DMG"
else
  echo "Downloading LyricWall..."
  curl -fL# --retry 3 "$URL" -o "$DMG"
fi

mkdir -p "$MNT"
hdiutil attach -nobrowse -quiet -readonly -mountpoint "$MNT" "$DMG"
MOUNTED=1

if [ ! -d "$MNT/LyricWall.app" ]; then
  echo "LyricWall.app not found in disk image." >&2
  exit 1
fi

DEST="${LYRICWALL_DEST:-/Applications}"
if [ ! -d "$DEST" ]; then
  mkdir -p "$DEST"
elif [ ! -w "$DEST" ]; then
  DEST="$HOME/Applications"
  mkdir -p "$DEST"
fi

if [ -z "${LYRICWALL_DEST:-}" ] && pgrep -x LyricWall >/dev/null 2>&1; then
  pkill -x LyricWall || true
  sleep 0.5
  pkill -9 -x LyricWall 2>/dev/null || true
fi

rm -rf "$DEST/LyricWall.app"
ditto "$MNT/LyricWall.app" "$DEST/LyricWall.app"

hdiutil detach "$MNT" -quiet
MOUNTED=0

echo "Installed: $DEST/LyricWall.app"
if [ "${LYRICWALL_NO_OPEN:-0}" != "1" ]; then
  open "$DEST/LyricWall.app"
fi
