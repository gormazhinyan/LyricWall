import AppKit
import CoreImage
import ImageIO
import CoreText

enum CoverColors {
    struct HSB { var h: Double; var s: Double; var b: Double }

    static func image(from data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func scaled(_ img: CGImage, side: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let factor = CGFloat(side) / CGFloat(min(img.width, img.height))
        let width = CGFloat(img.width) * factor
        let height = CGFloat(img.height) * factor
        ctx.draw(img, in: CGRect(x: (CGFloat(side) - width) / 2, y: (CGFloat(side) - height) / 2,
                                 width: width, height: height))
        return ctx.makeImage()
    }

    static func toHSB(_ r: Double, _ g: Double, _ b: Double) -> HSB {
        let mx: Double = max(r, g, b)
        let mn: Double = min(r, g, b)
        let d: Double = mx - mn
        var h: Double = 0
        if d > 0.0001 {
            if mx == r {
                h = (g - b) / d
                if h < 0 { h += 6 }
            } else if mx == g {
                h = (b - r) / d + 2
            } else {
                h = (r - g) / d + 4
            }
            h /= 6
        }
        let sat: Double = mx > 0 ? d / mx : 0
        return HSB(h: h, s: sat, b: mx)
    }

    static func toHex(_ c: HSB) -> UInt32 {
        let h6: Double = (c.h - floor(c.h)) * 6
        let i: Int = Int(h6) % 6
        let f: Double = h6 - floor(h6)
        let v: Double = c.b
        let p: Double = v * (1 - c.s)
        let q: Double = v * (1 - c.s * f)
        let t: Double = v * (1 - c.s * (1 - f))
        var rgb: (Double, Double, Double)
        switch i {
        case 0: rgb = (v, t, p)
        case 1: rgb = (q, v, p)
        case 2: rgb = (p, v, t)
        case 3: rgb = (p, q, v)
        case 4: rgb = (t, p, v)
        default: rgb = (v, p, q)
        }
        let r: UInt32 = UInt32(max(0, min(255, rgb.0 * 255)))
        let g: UInt32 = UInt32(max(0, min(255, rgb.1 * 255)))
        let b: UInt32 = UInt32(max(0, min(255, rgb.2 * 255)))
        return (r << 16) | (g << 8) | b
    }

    static func boost(_ c: HSB) -> HSB {
        HSB(h: c.h, s: max(c.s, 0.55), b: max(c.b, 0.85))
    }

    static func theme(from img: CGImage) -> Theme? {
        let w = 32
        let h = 32
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }

        let bins = 12
        var weight = [Double](repeating: 0, count: bins)
        var sumR = [Double](repeating: 0, count: bins)
        var sumG = [Double](repeating: 0, count: bins)
        var sumB = [Double](repeating: 0, count: bins)
        var grayR: Double = 0
        var grayG: Double = 0
        var grayB: Double = 0
        var grayN: Double = 0
        for i in 0..<(w * h) {
            let r: Double = Double(px[i * 4]) / 255
            let g: Double = Double(px[i * 4 + 1]) / 255
            let b: Double = Double(px[i * 4 + 2]) / 255
            let c = toHSB(r, g, b)
            if c.b < 0.12 { continue }
            if c.s < 0.15 {
                grayR += r
                grayG += g
                grayB += b
                grayN += 1
                continue
            }
            let k: Int = min(bins - 1, Int(c.h * Double(bins)))
            let wt: Double = c.s * c.b + 0.05
            weight[k] += wt
            sumR[k] += r * wt
            sumG[k] += g * wt
            sumB[k] += b * wt
        }

        let order: [Int] = (0..<bins).filter { weight[$0] > 0 }.sorted { weight[$0] > weight[$1] }
        var picks: [HSB] = []
        for k in order {
            let wt = weight[k]
            let c = toHSB(sumR[k] / wt, sumG[k] / wt, sumB[k] / wt)
            picks.append(boost(c))
            if picks.count == 3 { break }
        }
        if picks.isEmpty {
            let base: HSB
            if grayN > 0 {
                base = toHSB(grayR / grayN, grayG / grayN, grayB / grayN)
            } else {
                base = HSB(h: 0, s: 0, b: 0.8)
            }
            picks = [HSB(h: base.h, s: 0, b: 0.55), HSB(h: base.h, s: 0, b: 1.0), HSB(h: base.h, s: 0, b: 0.75)]
        }
        while picks.count < 3 {
            let last = picks[picks.count - 1]
            picks.append(HSB(h: last.h + 0.08, s: last.s, b: last.b))
        }
        let box = picks[1]
        let accent: HSB = box.s < 0.1 ? HSB(h: 0, s: 0, b: 0) : HSB(h: box.h + 0.5, s: 0.85, b: 1.0)
        return Theme(hex: [toHex(picks[0]), toHex(picks[1]), toHex(picks[2]), toHex(accent)])
    }
}

enum LockWallpaper {
    private static let renderer = CIContext(options: [.cacheIntermediates: false])

    private static func scaled(_ img: CGImage, side: Int) -> CGImage? { CoverColors.scaled(img, side: side) }

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LyricWall", isDirectory: true)
    }

    static func drawText(_ ctx: CGContext, _ s: String, size: CGFloat, weight: NSFont.Weight,
                         alpha: CGFloat, y: CGFloat, width: CGFloat) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let colorKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, colorKey: CGColor(gray: 1, alpha: alpha)]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
        let maxW: CGFloat = width * 0.8
        if CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) > maxW {
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
            if let tr = CTLineCreateTruncatedLine(line, Double(maxW), .end, token) { line = tr }
        }
        let lw: CGFloat = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        ctx.textPosition = CGPoint(x: (width - lw) / 2, y: y)
        CTLineDraw(line, ctx)
    }

    static func make(cover: CGImage, title: String, artist: String, size: CGSize) -> URL? {
        let w: Int = max(Int(size.width), 640)
        let h: Int = max(Int(size.height), 400)
        let W = CGFloat(w)
        let H = CGFloat(h)
        let full = CGRect(x: 0, y: 0, width: W, height: H)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        let shrink: CGFloat = 8
        let part = CGRect(x: 0, y: 0, width: ceil(W / shrink), height: ceil(H / shrink))
        let ci = CIImage(cgImage: scaled(cover, side: 256) ?? cover)
        let ext = ci.extent
        let sc: CGFloat = max(part.width / ext.width, part.height / ext.height) * 1.2
        let scaledImg = ci.transformed(by: CGAffineTransform(scaleX: sc, y: sc))
        let dx: CGFloat = (part.width - scaledImg.extent.width) / 2
        let dy: CGFloat = (part.height - scaledImg.extent.height) / 2
        let moved = scaledImg.transformed(by: CGAffineTransform(translationX: dx, y: dy))
        let blurred = moved.clampedToExtent().applyingGaussianBlur(sigma: 70 / shrink).cropped(to: part)
        ctx.interpolationQuality = .high
        if let bg = renderer.createCGImage(blurred, from: part) { ctx.draw(bg, in: full) }
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.38))
        ctx.fill(full)

        let side: CGFloat = H * 0.36
        let card = CGRect(x: (W - side) / 2, y: H * 0.30, width: side, height: side)
        let radius: CGFloat = side * 0.06
        let path = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.04), blur: side * 0.18,
                      color: CGColor(gray: 0, alpha: 0.6))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(cover, in: card)
        ctx.restoreGState()

        drawText(ctx, title, size: H * 0.034, weight: .heavy, alpha: 1.0, y: H * 0.235, width: W)
        drawText(ctx, artist, size: H * 0.024, weight: .medium, alpha: 0.75, y: H * 0.195, width: W)

        guard let out = ctx.makeImage() else { return nil }
        let dir = folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("lock-\(Int(Date().timeIntervalSince1970)).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return url
    }

    static func cleanup(keeping keep: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for f in files where f.lastPathComponent.hasPrefix("lock-") && f.lastPathComponent != keep.lastPathComponent {
            try? FileManager.default.removeItem(at: f)
        }
    }
}
