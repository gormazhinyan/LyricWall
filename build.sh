#!/bin/bash
set -e
cd "$(dirname "$0")"
unset LIBRARY_PATH CPATH LDFLAGS CFLAGS CXXFLAGS
APP="${OUT:-LyricWall.app}"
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
if [ -x Aligner/lyric-align ]; then
  HAVE="$(lipo -archs Aligner/lyric-align 2>/dev/null || true)"
  OK=1
  for arch in $ARCHS; do
    case " $HAVE " in *" $arch "*) ;; *) OK=0 ;; esac
  done
  [ "$OK" -eq 0 ] || cp Aligner/lyric-align "$APP/Contents/MacOS/lyric-align"
fi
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
if [ "${ADHOC:-0}" = "1" ]; then
  codesign --force --deep --sign - "$APP"
else
  ./sign.sh "$APP"
fi
touch "$APP"
echo "Done: $APP"
