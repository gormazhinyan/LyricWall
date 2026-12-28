#!/bin/bash
set -e
cd "$(dirname "$0")"
APP="LyricWall.app"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
if [ "$1" = "universal" ]; then ARCHS="arm64 x86_64"; else ARCHS="$(uname -m)"; fi

echo "Compiling for: $ARCHS"
PIDS=()
for arch in $ARCHS; do
  swiftc -j"$(sysctl -n hw.ncpu)" -O -parse-as-library -swift-version 5 -target "$arch-apple-macos14.0" \
    Sources/*.swift -o "$WORK/LyricWall-$arch" &
  PIDS+=($!)
done
for pid in "${PIDS[@]}"; do wait "$pid"; done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$WORK"/LyricWall-* -output "$APP/Contents/MacOS/LyricWall"
cp Info.plist "$APP/Contents/Info.plist"
[ ! -x Aligner/lyric-align ] || cp Aligner/lyric-align "$APP/Contents/MacOS/lyric-align"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
cp -R Extension "$APP/Contents/Resources/Extension"
if [ -f AppIcon.png ]; then
  ICONSET="$WORK/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi
./sign.sh "$APP"
touch "$APP"
echo "Done: $(pwd)/$APP"
