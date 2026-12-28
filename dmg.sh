#!/bin/bash
set -e
cd "$(dirname "$0")"

VOLUME="LyricWall"
OUT_DMG="${1:-LyricWall.dmg}"
WORK="$(mktemp -d)"
STAGE="$WORK/stage"
RAW="$WORK/raw.dmg"
MOUNT=""

cleanup() {
  if [ -n "$MOUNT" ] && [ -d "$MOUNT" ]; then
    hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true
  fi
  rm -rf "${WORK:?}"
}
trap cleanup EXIT

mkdir -p "$STAGE/.background"

if [ -n "${APP_IN:-}" ]; then
  cp -R "$APP_IN" "$STAGE/LyricWall.app"
else
  OUT="$STAGE/LyricWall.app" ADHOC=1 ./build.sh universal
fi
ln -s /Applications "$STAGE/Applications"

swift - "$WORK/bg1x.png" "$WORK/bg2x.png" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

func render(scale: CGFloat, to path: String) {
    let w = Int(660 * scale)
    let h = Int(400 * scale)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: w,
        pixelsHigh: h,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { exit(1) }
    rep.size = NSSize(width: 660, height: 400)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { exit(1) }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let cs = CGColorSpaceCreateDeviceRGB()

    let bgColors = [
        CGColor(colorSpace: cs, components: [0.975, 0.968, 0.995, 1.0])!,
        CGColor(colorSpace: cs, components: [0.925, 0.910, 0.975, 1.0])!
    ] as CFArray
    if let g = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(g, start: CGPoint(x: 330, y: 400), end: CGPoint(x: 330, y: 0), options: [])
    }

    let glowLeft = [
        CGColor(colorSpace: cs, components: [0.54, 0.30, 0.98, 0.16])!,
        CGColor(colorSpace: cs, components: [0.54, 0.30, 0.98, 0.0])!
    ] as CFArray
    if let g = CGGradient(colorsSpace: cs, colors: glowLeft, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: 175, y: 215), startRadius: 10, endCenter: CGPoint(x: 175, y: 215), endRadius: 230, options: [])
    }

    let glowRight = [
        CGColor(colorSpace: cs, components: [0.98, 0.16, 0.80, 0.12])!,
        CGColor(colorSpace: cs, components: [0.98, 0.16, 0.80, 0.0])!
    ] as CFArray
    if let g = CGGradient(colorsSpace: cs, colors: glowRight, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: 485, y: 205), startRadius: 10, endCenter: CGPoint(x: 485, y: 205), endRadius: 220, options: [])
    }

    for cx in [175.0, 485.0] {
        let card = CGRect(x: cx - 96, y: 112, width: 192, height: 196)
        let path = NSBezierPath(roundedRect: card, xRadius: 26, yRadius: 26)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 24, color: CGColor(colorSpace: cs, components: [0.16, 0.08, 0.36, 0.10])!)
        NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 0.78).setFill()
        path.fill()
        ctx.restoreGState()
        NSColor(calibratedRed: 0.34, green: 0.22, blue: 0.62, alpha: 0.14).setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }

    let arrowY: CGFloat = 222
    let arrowPath = NSBezierPath()
    arrowPath.move(to: CGPoint(x: 292, y: arrowY))
    arrowPath.line(to: CGPoint(x: 364, y: arrowY))
    arrowPath.move(to: CGPoint(x: 344, y: arrowY + 18))
    arrowPath.line(to: CGPoint(x: 366, y: arrowY))
    arrowPath.line(to: CGPoint(x: 344, y: arrowY - 18))

    ctx.saveGState()
    let stroked = arrowPath.cgPath.copy(strokingWithWidth: 4.2, lineCap: .round, lineJoin: .round, miterLimit: 4)
    ctx.addPath(stroked)
    ctx.clip()
    let arrowColors = [
        CGColor(colorSpace: cs, components: [0.46, 0.24, 0.96, 0.95])!,
        CGColor(colorSpace: cs, components: [0.94, 0.14, 0.76, 0.95])!
    ] as CFArray
    if let g = CGGradient(colorsSpace: cs, colors: arrowColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(g, start: CGPoint(x: 290, y: arrowY), end: CGPoint(x: 368, y: arrowY), options: [])
    }
    ctx.restoreGState()

    let title = "LyricWall" as NSString
    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
        .foregroundColor: NSColor(calibratedRed: 0.10, green: 0.05, blue: 0.22, alpha: 0.92),
        .kern: -0.3
    ]
    let titleSize = title.size(withAttributes: titleAttrs)
    title.draw(at: CGPoint(x: (660 - titleSize.width) / 2, y: 344), withAttributes: titleAttrs)

    let hint = "Drag LyricWall to Applications" as NSString
    let hintAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor(calibratedRed: 0.18, green: 0.12, blue: 0.34, alpha: 0.62)
    ]
    let hintSize = hint.size(withAttributes: hintAttrs)
    hint.draw(at: CGPoint(x: (660 - hintSize.width) / 2, y: 44), withAttributes: hintAttrs)

    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try! png.write(to: URL(fileURLWithPath: path))
}

render(scale: 1, to: CommandLine.arguments[1])
render(scale: 2, to: CommandLine.arguments[2])
SWIFT

tiffutil -cathidpicheck "$WORK/bg1x.png" "$WORK/bg2x.png" -out "$STAGE/.background/background.tiff" >/dev/null
chflags hidden "$STAGE/.background"

STAGE_KB="$(du -sk "$STAGE" | awk '{print $1}')"
SIZE_MB="$(( (STAGE_KB / 1024) + 20 ))"

rm -f "$OUT_DMG"
hdiutil create -volname "$VOLUME" -srcfolder "$STAGE" -size "${SIZE_MB}m" -ov -format UDRW -fs HFS+ "$RAW" >/dev/null

ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RAW")"
DEVICE="$(echo "$ATTACH_OUT" | awk '/Apple_HFS/{print $1; exit}')"
MOUNT="$(echo "$ATTACH_OUT" | awk -F'\t' '/\/Volumes\//{print $NF; exit}')"
DISK_NAME="$(basename "$MOUNT")"

osascript <<EOF
tell application "Finder"
  tell disk "$DISK_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {260, 160, 920, 588}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 128
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "LyricWall.app" of container window to {175, 185}
    set position of item "Applications" of container window to {485, 185}
    close
    open
    update without registering applications
    delay 3
    close
    delay 1
  end tell
end tell
EOF

if [ -f "$STAGE/LyricWall.app/Contents/Resources/AppIcon.icns" ]; then
  cp "$STAGE/LyricWall.app/Contents/Resources/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
  SetFile -c icnC "$MOUNT/.VolumeIcon.icns"
  SetFile -a C "$MOUNT"
fi

sync
rm -rf "$MOUNT/.fseventsd" "$MOUNT/.Trashes"
hdiutil detach "$DEVICE" >/dev/null
MOUNT=""

hdiutil convert "$RAW" -format UDZO -imagekey zlib-level=9 -o "$OUT_DMG" >/dev/null
echo "Done: $OUT_DMG ($(du -h "$OUT_DMG" | awk '{print $1}'))"
