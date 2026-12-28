import AppKit
import IOSurface
import CoreAudio
import AudioToolbox
import QuartzCore

enum SystemVolume {
    private static func device() -> AudioDeviceID? {
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var at = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &at, 0, nil, &size, &id) == noErr ? id : nil
    }
    private static var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                            mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    static var value: Double? {
        get {
            guard let id = device() else { return nil }
            var v = Float32(0), size = UInt32(MemoryLayout<Float32>.size), at = address
            return AudioObjectGetPropertyData(id, &at, 0, nil, &size, &v) == noErr ? Double(v) : nil
        }
        set {
            guard let id = device(), let newValue else { return }
            var v = Float32(min(1, max(0, newValue))), at = address
            AudioObjectSetPropertyData(id, &at, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        }
    }
}

struct TBFeed {
    var lines: [LyricLine] = []
    var trackKey = ""
    var title = ""
    var artist = ""
    var status = ""
    var hasTrack = false
    var playing = false
    var duration = 0.0
    var position = 0.0
    var shift = 0.0
    var at = 0.0
    var offset = 0.0
    var showTitle = true
    var config = TBConfig()
    var image: NSImage?
}

final class TBPainter: @unchecked Sendable {
    let queue = DispatchQueue(label: "lyricwall.touchbar", qos: .userInteractive)
    let bounds: NSRect
    let layer = CALayer()
    var clockOverride: CFTimeInterval?

    private var feed = TBFeed()
    private var timer: DispatchSourceTimer?
    private var pages: [Page] = []
    private var turn = 0
    private var fonts: [CGFloat: NSFont] = [:]
    private var dirty = true
    private var shownTrack = ""
    private var titleUntil = 0.0
    private(set) var f = TBFrame()
    private var config = TBConfig()
    private var image: NSImage?
    private var arts: [ArtKey: Art] = [:]
    private var artAlpha: CGFloat = 1
    private var fade: (left: CGFloat, avail: CGFloat, image: CGImage)?
    private var tileSource: NSImage?
    private var coverTile: CGImage?
    private var old: TBFrame?
    private var lineChangedAt: CFTimeInterval = -10
    private var bands = [Double](repeating: 0, count: 8)
    private var peaks = [Double](repeating: 0.01, count: 8)
    private var lastTick: CFTimeInterval = 0

    enum Overlay { case text(String, Double), scrub(Double), volume(Double) }
    private var overlay: Overlay?
    private var overlayUntil: CFTimeInterval = 0

    private var scrubbing = false
    private var syncUntil: CFTimeInterval = 0
    let syncWidth: CGFloat = 46
    var syncVisible: Bool { (config.syncButtons || now() < syncUntil) && !f.dim }

    init(width: CGFloat) {
        bounds = NSRect(x: 0, y: 0, width: width, height: 30)
        layer.frame = bounds
        layer.contentsScale = 2
        layer.isOpaque = true
        pages = (0..<4).compactMap { _ in Self.page(width: Int(width * 2), height: 60) }
    }

    private func now() -> CFTimeInterval { clockOverride ?? CACurrentMediaTime() }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in autoreleasepool { self?.tick() } }
            timer = t
            t.resume()
        }
    }

    func stop() { queue.async { [self] in timer?.cancel(); timer = nil } }
    func send(_ new: TBFeed) { queue.async { [self] in feed = new } }
    func show(_ o: Overlay, for d: Double) { queue.async { [self] in overlay = o; overlayUntil = now() + d; dirty = true } }
    func setScrub(_ part: Double?) {
        queue.async { [self] in
            scrubbing = part != nil
            if let part { overlay = .scrub(part) } else { overlayUntil = now() + 0.25 }
            dirty = true
        }
    }
    func openSync() { queue.async { [self] in syncUntil = now() + 6; dirty = true } }

    private func tick() {
        update(frame: makeFrame(), config: feed.config, image: feed.config.cover ? feed.image : nil)
        guard dirty, let free = (1...max(1, pages.count)).lazy.map({ (self.turn + $0) % max(1, self.pages.count) }).first(where: { $0 < self.pages.count && !self.pages[$0].surface.isInUse })
        else { return }
        dirty = false
        turn = free
        let surface = pages[turn].surface, canvas = pages[turn].canvas
        surface.lock(options: [], seed: nil)
        canvas.saveGState()
        if let data = canvas.data {
            var black: UInt32 = 0xFF00_0000
            memset_pattern4(data, &black, canvas.bytesPerRow * canvas.height)
        }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
        draw()
        NSGraphicsContext.current = nil
        canvas.restoreGState()
        surface.unlock(options: [], seed: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = surface
        CATransaction.commit()
        CATransaction.flush()
    }

    private static let format = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    private struct Page { let surface: IOSurface; let canvas: CGContext }

    private static func page(width: Int, height: Int) -> Page? {
        guard let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: 0x42475241]),
              let canvas = CGContext(data: surface.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format) else { return nil }
        if let space = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() {
            IOSurfaceSetValue(surface, "IOSurfaceColorSpace" as CFString, space)
        }
        canvas.scaleBy(x: 2, y: 2)
        return Page(surface: surface, canvas: canvas)
    }

    private func makeFrame() -> TBFrame {
        let t = now()
        let position = feed.position + (feed.playing ? t - feed.at : 0)
        var out = TBFrame()
        out.playing = feed.playing
        out.duration = feed.duration
        out.position = feed.hasTrack ? min(position, max(feed.duration, 1)) : 0
        out.offset = feed.offset
        let s = SharedState.shared.snapshot()
        out.audio = s.audioActive
        if s.audioActive && (config.equalizer > 0 || config.background > 0) {
            out.bands = (0..<4).map { s.rawBands0[$0] } + (0..<4).map { s.rawBands1[$0] }
        }
        if feed.hasTrack, feed.trackKey != shownTrack {
            shownTrack = feed.trackKey
            titleUntil = feed.showTitle ? t + 2.8 : 0
        }
        let time = position + feed.shift, lines = feed.lines
        if t < titleUntil, feed.hasTrack {
            out.words = ["♪", feed.title, "—", feed.artist]
            out.title = true
            out.lineID = -100 - abs(stableHash(feed.trackKey))
        } else if feed.hasTrack, let i = line(at: time), !lines[i].words.isEmpty {
            out.words = lines[i].words
            out.progress = LyricsClock.wordProgress(lines[i], time)
            out.lineID = i
            out.isChorus = lines[i].isChorus
            if config.style == 3, i + 1 < lines.count { out.next = lines[i + 1].text }
        } else if !lines.isEmpty && feed.playing && feed.hasTrack {
            out.instrumental = true
            out.lineID = -2
        } else if feed.hasTrack {
            out.words = ["♪ \(feed.title) — \(feed.artist)" + (feed.status.isEmpty ? "" : "  ·  \(feed.status)")]
            out.dim = true
            out.lineID = -1
        } else {
            out.words = [tr("LyricWall · ничего не играет")]
            out.dim = true
            out.lineID = -3
        }
        return out
    }

    private func line(at time: Double) -> Int? {
        guard let i = feed.lines.lastIndex(where: { $0.time <= time }) else { return nil }
        let next = i + 1 < feed.lines.count ? feed.lines[i + 1].time : .infinity
        return time > feed.lines[i].end + 1.2 && next - time > 2 ? nil : i
    }

    func update(frame nf: TBFrame, config nc: TBConfig, image ni: NSImage?) {
        var nf = nf
        let t = now()
        nf.position = (nf.position * 4).rounded() / 4
        if nf.lineID != f.lineID {
            old = f
            old?.progress = Double(f.words.count)
            lineChangedAt = t
        }
        follow(nf, t)
        let changed = nf != f || nc != config || ni !== image
        if nc != config {
            arts.removeAll()
            fonts.removeAll()
        }
        f = nf; config = nc; image = ni
        dirty = dirty || changed || isAnimating
    }

    private func follow(_ nf: TBFrame, _ t: CFTimeInterval) {
        let dt = min(0.1, max(0, t - lastTick))
        lastTick = t
        if nf.audio, nf.bands.count == 8 {
            for i in 0..<8 { peaks[i] = max(peaks[i] * (1 - 0.12 * dt), Double(nf.bands[i]), 0.002) }
        }
        for i in 0..<8 {
            let goal: Double = !nf.playing ? 0 : nf.audio && nf.bands.count == 8 ? min(1, Double(nf.bands[i]) / peaks[i])
                : 0.38 + 0.26 * sin(t * (2.1 + Double(i) * 0.43) + Double(i) * 1.7) + 0.16 * sin(t * 5.3 + Double(i))
            bands[i] += (goal - bands[i]) * (1 - exp(-dt * (goal > bands[i] ? 26 : 8)))
        }
    }

    private var isAnimating: Bool {
        let t = now()
        if overlay != nil || t < syncUntil + 0.4 { return true }
        if t - lineChangedAt < 1.1 { return true }
        if f.playing && (config.equalizer > 0 || config.background > 0) { return true }
        if config.rainbow || f.instrumental || (config.chorus && f.isChorus) { return true }
        return config.wordFX > 0 && !f.dim && config.style != 1
    }

    func debugOverlay(_ kind: Int) {
        switch kind {
        case 1: overlay = .scrub(0.42)
        case 2: overlay = .volume(0.65)
        default: syncUntil = .infinity
        }
        overlayUntil = .infinity
    }

    private struct Line {
        var words: [String] = []
        var xs: [CGFloat] = []
        var widths: [CGFloat] = []
        var letters: [[(ch: String, x: CGFloat, w: CGFloat)]] = []
        var total: CGFloat = 0
        var height: CGFloat = 0
        var font = NSFont.systemFont(ofSize: 17)
    }
    private var cache: [String: Line] = [:]

    private func makeFont(size: CGFloat) -> NSFont {
        if let known = fonts[size] { return known }
        let font = newFont(size: size)
        fonts[size] = font
        return font
    }

    private func newFont(size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .semibold)
        let designs: [NSFontDescriptor.SystemDesign?] = [nil, .rounded, .monospaced, .serif]
        if let design = designs[max(0, min(3, config.font))], let desc = base.fontDescriptor.withDesign(design) {
            return NSFont(descriptor: desc, size: size) ?? base
        }
        return base
    }

    private func layout(_ words: [String], size: CGFloat) -> Line {
        let key = "\(config.font)|\(size)|" + words.joined(separator: "\u{1}")
        if let line = cache[key] { return line }
        if cache.count > 60 { cache.removeAll() }
        var out = Line()
        out.font = makeFont(size: size)
        out.words = words
        let attrs: [NSAttributedString.Key: Any] = [.font: out.font]
        let space = (" " as NSString).size(withAttributes: attrs).width
        out.height = ("Аg" as NSString).size(withAttributes: attrs).height
        var x: CGFloat = 0
        for w in words {
            let width = (w as NSString).size(withAttributes: attrs).width
            out.xs.append(x)
            out.widths.append(width)
            var letters: [(String, CGFloat, CGFloat)] = []
            var before: CGFloat = 0
            for i in w.indices {
                let upto = (String(w[...i]) as NSString).size(withAttributes: attrs).width
                letters.append((String(w[i]), x + before, upto - before))
                before = upto
            }
            out.letters.append(letters.map { (ch: $0.0, x: $0.1, w: $0.2) })
            x += width + space
        }
        out.total = max(0, x - space)
        cache[key] = out
        return out
    }

    private func tile(for image: NSImage) -> CGImage? {
        if tileSource === image { return coverTile }
        tileSource = image
        coverTile = nil
        guard let ctx = CGContext(data: nil, width: 52, height: 52, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let r = NSRect(x: 0, y: 0, width: 26, height: 26)
        NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).addClip()
        image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        coverTile = ctx.makeImage()
        return coverTile
    }

    private func color(_ i: Int, _ t: CFTimeInterval) -> NSColor {
        guard config.rainbow else { return config.accent }
        let h = (t * 0.15 + Double(i) * 0.08).truncatingRemainder(dividingBy: 1)
        return NSColor(hue: CGFloat(h), saturation: 0.6, brightness: 1, alpha: 1)
    }

    static func time(_ s: Double) -> String {
        let v = max(0, Int(s)); return String(format: "%d:%02d", v / 60, v % 60)
    }

    func draw() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let t = now()
        ctx.clip(to: bounds)
        drawBackground(ctx, t)
        if config.equalizer > 0 { drawEqualizer(t) }

        var left: CGFloat = 8
        if let image {
            if let tile = tile(for: image) {
                ctx.saveGState()
                ctx.setAlpha(f.playing ? 1 : 0.55)
                ctx.draw(tile, in: CGRect(x: 4, y: (bounds.height - 26) / 2, width: 26, height: 26))
                ctx.restoreGState()
            }
            left = 38
        }
        let sync = syncVisible
        let avail = bounds.width - left - 8 - (sync ? syncWidth * 2 : 0)

        if config.progress && f.duration > 1 {
            let p = CGFloat(min(1, max(0, f.position / f.duration)))
            NSColor.white.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: NSRect(x: left, y: 0.5, width: avail, height: 2), xRadius: 1, yRadius: 1).fill()
            color(0, t).withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: NSRect(x: left, y: 0.5, width: max(2, avail * p), height: 2), xRadius: 1, yRadius: 1).fill()
        }

        let ov = overlayAlpha(t)
        if ov < 1 {
            ctx.saveGState()
            ctx.clip(to: NSRect(x: left - 2, y: 0, width: avail + 4, height: bounds.height))
            if ov == 0, let area = steadyArea(t, left: left, avail: avail), area.minX > left + 12, area.maxX < left + avail - 18 {
                drawText(ctx, t, left: left, avail: avail)
            } else {
                if let fade = fadeMask(left: left, avail: avail) { ctx.clip(to: bounds, mask: fade) }
                if ov > 0 {
                    ctx.setAlpha(1 - ov)
                    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                }
                drawText(ctx, t, left: left, avail: avail)
                if ov > 0 { ctx.endTransparencyLayer() }
            }
            ctx.restoreGState()
        }
        if sync { drawSync(t) }
        if ov > 0 { drawOverlay(ov, t) }
    }

    private struct Pose { var dx: CGFloat = 0, dy: CGFloat = 0, scale: CGFloat = 1, alpha: CGFloat = 1, turn: CGFloat = 0 }

    private func smooth(_ v: Double) -> CGFloat { CGFloat(Stage.smooth(v)) }

    private func drawText(_ ctx: CGContext, _ t: CFTimeInterval, left: CGFloat, avail: CGFloat) {
        let a = t - lineChangedAt
        if let old, !old.words.isEmpty, a < 0.4, config.lineAnim > 0, config.lineAnim != 4 {
            let k = smooth(a / 0.30)
            var out = Pose(alpha: pow(1 - k, 2.2))
            switch config.lineAnim {
            case 1: out.dx = -46 * k
            case 5: out.dy = 24 * k; out.scale = 1 - 0.15 * k
            case 6: out.scale = 1 + 0.5 * k
            case 3, 7, 8, 9: out.dy = 14 * k
            default: break
            }
            drawLine(ctx, old, t, left: left, avail: avail, whole: out, entering: nil)
        }
        var pose = Pose()
        switch config.lineAnim {
        case 1: pose.dx = 46 * (1 - smooth(a / 0.38)); pose.alpha = smooth(a / 0.3)
        case 2: pose.alpha = smooth((a - 0.08) / 0.34)
        case 3: pose.dy = CGFloat(1 - Stage.spring(a, speed: 13, damping: 0.42)) * 20; pose.alpha = smooth(a / 0.12)
        case 5: pose.dy = -24 * CGFloat(1 - Stage.spring(a, speed: 13, damping: 0.85)); pose.alpha = smooth(a / 0.26)
        case 6: pose.scale = 0.55 + 0.45 * CGFloat(Stage.spring(a, speed: 13, damping: 0.7)); pose.alpha = smooth(a / 0.2)
        default: break
        }
        if f.instrumental { drawNotes(ctx, t, left: left, avail: avail, alpha: pose.alpha) }
        else { drawLine(ctx, f, t, left: left, avail: avail, whole: pose, entering: a) }
    }

    private func steadyArea(_ t: CFTimeInterval, left: CGFloat, avail: CGFloat) -> CGRect? {
        guard t - lineChangedAt > 1.1, !f.instrumental, !f.words.isEmpty, config.style != 2, config.style != 3 else { return nil }
        let total = layout(f.words, size: config.size).total
        guard total < avail else { return nil }
        return CGRect(x: config.alignLeft ? left : left + (avail - total) / 2, y: 0, width: total, height: bounds.height).insetBy(dx: config.wordFX == 4 ? -36 : -10, dy: 0)
    }

    private func letterPose(_ n: Int, _ a: Double) -> Pose {
        let p = CGFloat(Stage.spring(a - Double(n) * 0.016, speed: 15, damping: 0.6))
        let shown = min(1, max(0, p * 1.6))
        switch config.lineAnim {
        case 4: return Pose(alpha: a * 42 >= Double(n) ? 1 : 0)
        case 7:
            let q = CGFloat(Stage.spring(a - hashD(n * 7) * 0.28, speed: 14, damping: 0.5))
            return Pose(dy: (1 - q) * 26, alpha: min(1, max(0, q * 2)), turn: (1 - q) * CGFloat(hashD(n) - 0.5) * 1.6)
        case 8: return Pose(dy: (1 - p) * -18, scale: 0.6 + 0.4 * p, alpha: shown)
        case 9:
            let q = CGFloat(Stage.spring(a - 0.02, speed: 9, damping: 0.8))
            return Pose(dx: (1 - q) * CGFloat(hashD(n * 13) - 0.5) * 220, dy: (1 - q) * CGFloat(hashD(n * 5) - 0.5) * 40, alpha: min(1, max(0, q * 1.2)), turn: (1 - q) * CGFloat(hashD(n * 3) - 0.5) * 3)
        default: return Pose()
        }
    }

    private func drawLine(_ ctx: CGContext, _ fr: TBFrame, _ t: CFTimeInterval, left: CGFloat, avail: CGFloat, whole: Pose, entering: Double?) {
        guard !fr.words.isEmpty, whole.alpha > 0.01 else { return }
        var words = fr.words
        var progress = fr.progress
        var size = config.size
        if config.style == 2 && !fr.dim && !fr.title {
            let i = max(0, min(words.count - 1, Int(progress)))
            words = [words[i]]
            progress = min(1, progress - Double(i))
            size = min(24, size + 4)
        }
        let line = layout(words, size: size)
        let plain = fr.dim || fr.title || config.style == 1
        let sung = plain ? Double(words.count) : progress
        let k = max(0, min(words.count - 1, Int(sung)))
        let frac = CGFloat(min(1, max(0, sung - Double(k))))
        let head = line.xs[k] + line.widths[k] * frac

        var x = config.alignLeft ? left : left + (avail - line.total) / 2
        if line.total > avail {
            let goal = plain ? CGFloat(min(1, max(0, (t - lineChangedAt - 1) / 4))) * (line.total - avail) : head - avail * 0.38
            x = left - min(line.total - avail, max(0, goal))
        }
        let base = (bounds.height - line.height) / 2 + (config.progress ? 1 : 0)
        let lettered = entering.map { $0 < 1.1 && [4, 7, 8, 9].contains(config.lineAnim) } ?? false

        ctx.saveGState()
        if whole.dx != 0 || whole.dy != 0 || whole.scale != 1 {
            ctx.translateBy(x: left + avail / 2 + whole.dx, y: bounds.midY + whole.dy)
            ctx.scaleBy(x: whole.scale, y: whole.scale)
            ctx.translateBy(x: -(left + avail / 2), y: -bounds.midY)
        }
        ctx.setAlpha(whole.alpha)
        let edge: CGFloat = 9
        let at = x + head - edge + 2 * edge * CGFloat(min(1, max(0, sung / Double(words.count))))
        let still = !config.rainbow && config.style != 2 && !lettered && (config.wordFX == 0 || plain || entering == nil)
        if still {
            let origin = ((x - Self.margin) * 2).rounded(.down) / 2
            let key = ArtKey(words: words, shift: line.total > avail ? 0 : x - Self.margin - origin, base: base, dim: fr.dim, title: fr.title, plain: plain, pulse: config.chorus && fr.isChorus && !fr.dim)
            artAlpha = whole.alpha
            drawArt(ctx, art(key, line), t, x: origin, at: plain ? nil : at)
            drawNext(fr, plain, line, x, base, size)
            ctx.restoreGState()
            return
        }

        func paint(before limit: CGFloat = .infinity, _ tone: (Int) -> NSColor) {
            var n = 0
            for i in words.indices {
                if x + line.xs[i] - 40 > limit { break }
                let c = tone(i)
                let attrs: [NSAttributedString.Key: Any] = [.font: line.font, .foregroundColor: c]
                let live = !plain && i == k && entering != nil
                let bump = live ? sin(frac * .pi) : 0
                if lettered || (live && config.wordFX == 3) {
                    for l in line.letters[i] {
                        var p = lettered ? letterPose(n, entering ?? 9) : Pose()
                        if live && config.wordFX == 3 {
                            let d = (x + l.x + l.w / 2) - (x + head)
                            p.dy += 4.5 * exp(-d * d / 130)
                        }
                        n += 1
                        guard p.alpha > 0.01 else { continue }
                        ctx.saveGState()
                        ctx.translateBy(x: x + l.x + l.w / 2 + p.dx, y: bounds.midY + p.dy)
                        ctx.rotate(by: p.turn)
                        ctx.scaleBy(x: p.scale, y: p.scale)
                        ctx.setAlpha(whole.alpha * p.alpha)
                        (l.ch as NSString).draw(at: NSPoint(x: -l.w / 2, y: base - bounds.midY), withAttributes: attrs)
                        ctx.restoreGState()
                    }
                } else {
                    n += line.letters[i].count
                    let grow: CGFloat = config.wordFX == 2 ? 1 + 0.09 * bump : 1
                    let hop: CGFloat = config.wordFX == 1 ? 3.5 * bump : 0
                    ctx.saveGState()
                    ctx.translateBy(x: x + line.xs[i] + line.widths[i] / 2, y: bounds.midY + hop)
                    ctx.scaleBy(x: grow, y: grow)
                    (words[i] as NSString).draw(at: NSPoint(x: -line.widths[i] / 2, y: base - bounds.midY), withAttributes: attrs)
                    ctx.restoreGState()
                }
            }
        }

        let shine: CGFloat? = config.chorus && fr.isChorus ? 5 + 3 * CGFloat(sin(t * 7)) : (config.glow ? 6 : nil)
        if fr.dim {
            paint { _ in NSColor.white.withAlphaComponent(0.6) }
        } else if plain {
            if let shine { ctx.setShadow(offset: .zero, blur: shine, color: color(0, t).withAlphaComponent(0.9).cgColor) }
            paint { fr.title && $0 == 0 ? config.palette[1] : color($0, t) }
        } else {
            paint { _ in NSColor.white.withAlphaComponent(0.36) }
            ctx.saveGState()
            if let shine { ctx.setShadow(offset: .zero, blur: shine, color: color(k, t).withAlphaComponent(0.9).cgColor) }
            let limit = lettered ? CGFloat.infinity : at + edge
            let start = lettered ? -20 : max(x, left) - 40
            ctx.beginTransparencyLayer(in: CGRect(x: start, y: -30, width: max(1, at + edge + 2 - start), height: 90), auxiliaryInfo: nil)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            paint(before: limit) { color($0, t) }
            if at - edge < x + line.total + 40 {
                ctx.clip(to: CGRect(x: at - edge - 1, y: -30, width: 2 * edge + 400, height: 90))
                ctx.setBlendMode(.destinationIn)
                if let sweep {
                    ctx.drawLinearGradient(sweep, start: CGPoint(x: at - edge, y: 0), end: CGPoint(x: at + edge, y: 0),
                                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
            }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
            if config.wordFX == 4 && entering != nil && fr.playing && sung < Double(words.count) { drawSparks(ctx, t, x: x + head) }
        }
        drawNext(fr, plain, line, x, base, size)
        ctx.restoreGState()
    }

    private func drawNext(_ fr: TBFrame, _ plain: Bool, _ line: Line, _ x: CGFloat, _ base: CGFloat, _ size: CGFloat) {
        guard config.style == 3, !plain, let next = fr.next, !next.isEmpty else { return }
        let tail = layout(["›  " + next], size: size)
        (tail.words[0] as NSString).draw(at: NSPoint(x: x + line.total + 14, y: base), withAttributes:
            [.font: tail.font, .foregroundColor: NSColor.white.withAlphaComponent(0.26)])
    }

    private let sweep = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                   colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1])

    private static func mask(width: Int, _ level: (CGFloat) -> CGFloat) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: 60, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: width * 60)
        for x in 0..<width {
            let v = UInt8(max(0, min(255, level((CGFloat(x) + 0.5) / 2) * 255)).rounded())
            for y in 0..<60 { px[y * width + x] = v }
        }
        return ctx.makeImage()
    }

    private static let sweepMask = mask(width: 36) { 1 - $0 / 18 }

    private func fadeMask(left: CGFloat, avail: CGFloat) -> CGImage? {
        if let fade, fade.left == left, fade.avail == avail { return fade.image }
        let from = left - 6, length = avail + 10
        let image = Self.mask(width: Int(bounds.width * 2)) { x in
            let u = (x - from) / length
            return min(1, max(0, min(u * avail / 10, (1 - u) * avail / 14)))
        }
        guard let image else { return nil }
        fade = (left, avail, image)
        return image
    }

    private func picture(width: CGFloat, _ body: (CGContext) -> Void) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(width * 2), height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: 2, y: 2)
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body(ctx)
        NSGraphicsContext.current = before
        return ctx.makeImage()
    }

    private struct ArtKey: Hashable {
        let words: [String]
        let shift: CGFloat
        let base: CGFloat
        let dim: Bool
        let title: Bool
        let plain: Bool
        let pulse: Bool
    }

    private struct Art {
        var dim: CGImage?
        var lit: CGImage?
        var bright: CGImage?
        var width: CGFloat = 0
    }

    private func art(_ key: ArtKey, _ line: Line) -> Art {
        if let found = arts[key] { return found }
        if arts.count >= 6 { arts.removeAll() }
        let width = ceil(line.total + 1 + Self.margin * 2)
        func words(_ tone: (Int) -> NSColor) {
            for i in key.words.indices {
                (key.words[i] as NSString).draw(at: NSPoint(x: Self.margin + key.shift + line.xs[i], y: key.base), withAttributes: [.font: line.font, .foregroundColor: tone(i)])
            }
        }
        func lit(_ blur: CGFloat?) -> CGImage? {
            picture(width: width) { ctx in
                if let blur { ctx.setShadow(offset: .zero, blur: blur, color: config.accent.withAlphaComponent(0.9).cgColor) }
                if !key.plain {
                    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                    ctx.setShadow(offset: .zero, blur: 0, color: nil)
                }
                words { key.title && $0 == 0 ? config.palette[1] : config.accent }
                if !key.plain { ctx.endTransparencyLayer() }
            }
        }
        var out = Art(width: width)
        if key.dim {
            out.lit = picture(width: width) { _ in words { _ in NSColor.white.withAlphaComponent(0.6) } }
        } else {
            if !key.plain { out.dim = picture(width: width) { _ in words { _ in NSColor.white.withAlphaComponent(0.36) } } }
            out.lit = lit(key.pulse ? 2 : (config.glow ? 6 : nil))
            if key.pulse { out.bright = lit(8) }
        }
        arts[key] = out
        return out
    }

    private static let margin: CGFloat = 16

    private func drawArt(_ ctx: CGContext, _ art: Art, _ t: CFTimeInterval, x: CGFloat, at: CGFloat?) {
        let place = CGRect(x: x, y: 0, width: art.width, height: bounds.height)
        func lit() {
            guard let image = art.lit else { return }
            ctx.draw(image, in: place)
            guard let bright = art.bright else { return }
            ctx.saveGState()
            ctx.setAlpha(artAlpha * CGFloat(0.5 + 0.5 * sin(t * 7)))
            ctx.draw(bright, in: place)
            ctx.restoreGState()
        }
        if let dim = art.dim { ctx.draw(dim, in: place) }
        guard let at else { return lit() }
        let start = ((at - 9) * 2).rounded() / 2
        if start > place.minX {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: place.minX, y: 0, width: start - place.minX, height: bounds.height))
            lit()
            ctx.restoreGState()
        }
        guard start < place.maxX, let sweepMask = Self.sweepMask else { return }
        ctx.saveGState()
        ctx.clip(to: CGRect(x: start, y: 0, width: 18, height: bounds.height), mask: sweepMask)
        lit()
        ctx.restoreGState()
    }

    private func drawSparks(_ ctx: CGContext, _ t: CFTimeInterval, x: CGFloat) {
        for i in 0..<16 {
            let life = 0.55 + 0.35 * hashD(i + 3)
            let phase = t / life + hashD(i * 7)
            let p = phase - floor(phase), seed = Int(floor(phase)) * 31 + i
            let a = (hashD(seed) - 0.3) * .pi * 1.3
            let far = 7 + 26 * hashD(seed + 5)
            let px = x - CGFloat(cos(a) * far * p) , py = bounds.midY + CGFloat(sin(a) * far * p - 16 * p * p)
            let r = CGFloat((1 - p) * (1.1 + 1.4 * hashD(seed + 9)))
            ctx.setFillColor((i % 3 == 0 ? NSColor.white : color(i, t)).withAlphaComponent(CGFloat(1 - p)).cgColor)
            ctx.fillEllipse(in: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2))
        }
    }

    private func drawNotes(_ ctx: CGContext, _ t: CFTimeInterval, left: CGFloat, avail: CGFloat, alpha: CGFloat) {
        let font = makeFont(size: config.size)
        let glyphs = ["♪", "♫", "♪", "♫", "♪"]
        let gap = config.size * 1.4
        let x0 = config.alignLeft ? left + 8 : left + (avail - gap * 4) / 2
        for (i, g) in glyphs.enumerated() {
            let wave = sin(t * 3.4 - Double(i) * 0.8)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color(i, t).withAlphaComponent(CGFloat(0.6 + 0.4 * wave) * alpha)]
            let sz = (g as NSString).size(withAttributes: attrs)
            (g as NSString).draw(at: NSPoint(x: x0 + gap * CGFloat(i) - sz.width / 2, y: (bounds.height - sz.height) / 2 + 4 * CGFloat(wave)), withAttributes: attrs)
        }
    }

    private func drawBackground(_ ctx: CGContext, _ t: CFTimeInterval) {
        let c = config.palette
        guard c.count == 3 else { return }
        let bass = bands[0] * 0.6 + bands[1] * 0.4
        let space = CGColorSpaceCreateDeviceRGB()
        switch config.background {
        case 1:
            let cells = 8
            let stops = (0...cells).map { i -> CGColor in
                let v = Double(i) / Double(cells) * 1.6 + t * 0.07
                let m = (v - floor(v)) * 3, a = Int(m) % 3
                return (c[a].blended(withFraction: CGFloat(m - floor(m)), of: c[(a + 1) % 3]) ?? c[a]).withAlphaComponent(0.42).cgColor
            }
            if let g = CGGradient(colorsSpace: space, colors: stops as CFArray, locations: nil) {
                ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: bounds.width, y: 0), options: [])
            }
        case 2:
            if let g = CGGradient(colorsSpace: space, colors: [c[1].withAlphaComponent(0.20 + 0.42 * bass).cgColor, c[0].withAlphaComponent(0.10 + 0.12 * bass).cgColor,
                                                               c[0].withAlphaComponent(0).cgColor] as CFArray, locations: [0, 0.5, 1]) {
                ctx.saveGState()
                ctx.translateBy(x: bounds.midX, y: bounds.midY)
                ctx.scaleBy(x: bounds.width / 60, y: 1)
                ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 18 + 16 * bass, options: [])
                ctx.restoreGState()
            }
        case 3:
            for i in 0..<46 {
                let depth = 0.3 + 0.7 * hashD(i + 11)
                var x = hashD(i) - t * 0.016 * depth
                x -= floor(x)
                let glow = 0.25 + 0.75 * pow(0.5 + 0.5 * sin(t * (0.8 + 2 * hashD(i + 5)) + Double(i)), 2)
                let r = 0.5 + 0.8 * depth + bass * 0.5
                ctx.setFillColor((i % 4 == 0 ? c[i % 3] : .white).withAlphaComponent(glow * 0.75 * depth).cgColor)
                ctx.fillEllipse(in: CGRect(x: x * bounds.width - r, y: 3 + hashD(i + 31) * 24 - r, width: r * 2, height: r * 2))
            }
        case 4:
            for k in 0..<3 {
                let path = CGMutablePath()
                path.move(to: .zero)
                for s in 0...44 {
                    let u = Double(s) / 44
                    let y = 11 + 5 * Double(k) + (4 + 5 * bass) * sin(u * (6 + 2 * Double(k)) + t * (0.7 + 0.25 * Double(k)) + Double(k) * 2) + 2.5 * sin(u * 15 - t)
                    path.addLine(to: CGPoint(x: u * bounds.width, y: y))
                }
                path.addLine(to: CGPoint(x: bounds.width, y: 0))
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor(c[k].withAlphaComponent(0.24).cgColor)
                ctx.fillPath()
            }
        default: break
        }
    }

    private func level(_ u: Double) -> Double {
        let v = min(6.999, max(0, u * 7)), i = Int(v)
        return bands[i] + (bands[i + 1] - bands[i]) * Double(Stage.smooth(v - Double(i)))
    }

    private func drawEqualizer(_ t: CFTimeInterval) {
        let n = config.equalizer == 3 ? 54 : 48
        let w = bounds.width / CGFloat(n)
        func tone(_ u: Double, _ a: CGFloat) -> NSColor {
            config.rainbow ? color(Int(u * 24), t).withAlphaComponent(a)
                : (config.palette[0].blended(withFraction: u, of: config.palette[1]) ?? config.accent).withAlphaComponent(a)
        }
        func height(_ i: Int) -> CGFloat {
            let u = Double(i) / Double(n - 1)
            return CGFloat(min(1, max(0.04, level(u) * (0.72 + 0.28 * sin(t * 6 + Double(i) * 1.9)))))
        }
        switch config.equalizer {
        case 2:
            for k in 0..<2 {
                let path = NSBezierPath()
                for s in 0...90 {
                    let u = Double(s) / 90
                    let y = bounds.midY + CGFloat(sin(u * 22 + t * (k == 0 ? 5 : -4)) * level(u) * 12)
                    s == 0 ? path.move(to: NSPoint(x: 0, y: y)) : path.line(to: NSPoint(x: CGFloat(u) * bounds.width, y: y))
                }
                path.lineWidth = 1.6
                tone(Double(k), 0.55).setStroke()
                path.stroke()
            }
        case 3:
            for i in 0..<n {
                let on = Int((height(i) * 5).rounded())
                for row in 0..<5 {
                    tone(Double(i) / Double(n), row < on ? 0.5 : 0.07).setFill()
                    NSBezierPath(ovalIn: NSRect(x: (CGFloat(i) + 0.5) * w - 1.6, y: 3 + CGFloat(row) * 5.4, width: 3.2, height: 3.2)).fill()
                }
            }
        case 4:
            for i in 0..<n {
                let h = height(i) * 14
                tone(Double(i) / Double(n), 0.34).setFill()
                NSBezierPath(roundedRect: NSRect(x: CGFloat(i) * w + 1.5, y: bounds.midY - h, width: w - 3, height: h * 2), xRadius: 2, yRadius: 2).fill()
            }
        default:
            for i in 0..<n {
                tone(Double(i) / Double(n), 0.30).setFill()
                NSBezierPath(roundedRect: NSRect(x: CGFloat(i) * w + 1.5, y: 0, width: w - 3, height: height(i) * bounds.height * 0.92), xRadius: 2, yRadius: 2).fill()
            }
        }
    }

    private func drawSync(_ t: CFTimeInterval) {
        let alpha: CGFloat = config.syncButtons ? 1 : CGFloat(min(1, max(0, (syncUntil - t) / 0.3)))
        for (i, title) in [tr("−0,1"), tr("+0,1")].enumerated() {
            let r = NSRect(x: bounds.width - syncWidth * CGFloat(2 - i) + 2, y: 2, width: syncWidth - 4, height: bounds.height - 4)
            NSColor.white.withAlphaComponent(0.17 * alpha).setFill()
            NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white.withAlphaComponent(alpha)]
            let sz = (title as NSString).size(withAttributes: attrs)
            (title as NSString).draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2), withAttributes: attrs)
        }
    }

    private func overlayAlpha(_ t: CFTimeInterval) -> CGFloat {
        guard overlay != nil else { return 0 }
        if scrubbing || t < overlayUntil { return 1 }
        let a = 1 - (t - overlayUntil) / 0.25
        if a <= 0 { overlay = nil; return 0 }
        return CGFloat(a)
    }

    private func drawOverlay(_ a: CGFloat, _ t: CFTimeInterval) {
        guard let overlay else { return }
        let digits: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
                                                     .foregroundColor: NSColor.white.withAlphaComponent(0.85 * a)]
        func bar(_ part: Double, _ l: CGFloat, _ r: CGFloat) -> CGFloat {
            let w = bounds.width - l - r
            NSColor.white.withAlphaComponent(0.22 * a).setFill()
            NSBezierPath(roundedRect: NSRect(x: l, y: 12, width: w, height: 6), xRadius: 3, yRadius: 3).fill()
            color(0, t).withAlphaComponent(a).setFill()
            NSBezierPath(roundedRect: NSRect(x: l, y: 12, width: max(6, w * part), height: 6), xRadius: 3, yRadius: 3).fill()
            return l + w * part
        }
        switch overlay {
        case .scrub(let part):
            let x = bar(part, 44, 44)
            (Self.time(0) as NSString).draw(at: NSPoint(x: 8, y: 7), withAttributes: digits)
            (Self.time(f.duration) as NSString).draw(at: NSPoint(x: bounds.width - 37, y: 7), withAttributes: digits)
            let text = Self.time(part * f.duration) as NSString
            let big: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .bold), .foregroundColor: NSColor.black.withAlphaComponent(a)]
            let sz = text.size(withAttributes: big), w = sz.width + 18
            let r = NSRect(x: min(bounds.width - 44 - w / 2, max(44 - w / 2, x - w / 2)), y: 2, width: w, height: 26)
            NSColor.white.withAlphaComponent(a).setFill()
            NSBezierPath(roundedRect: r, xRadius: 13, yRadius: 13).fill()
            text.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2), withAttributes: big)
        case .volume(let v):
            _ = bar(v, 44, 60)
            let name = v < 0.01 ? "speaker.slash.fill" : (v < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
            if let icon = NSImage(systemSymbolName: name, accessibilityDescription: tr("Громкость"))?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold).applying(.init(paletteColors: [.white.withAlphaComponent(a)]))) {
                icon.draw(in: NSRect(x: 12, y: 15 - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
            }
            ("\(Int((v * 100).rounded())) %" as NSString).draw(at: NSPoint(x: bounds.width - 50, y: 7), withAttributes: digits)
        case .text(let text, let dir):
            let attrs: [NSAttributedString.Key: Any] = [.font: makeFont(size: 17), .foregroundColor: NSColor.white.withAlphaComponent(a)]
            let sz = (text as NSString).size(withAttributes: attrs), w = sz.width + 28
            let cx: CGFloat = dir < 0 ? w / 2 + 6 : (dir > 0 ? bounds.width - w / 2 - 6 : bounds.midX)
            color(0, t).withAlphaComponent(0.28 * a).setFill()
            NSBezierPath(roundedRect: NSRect(x: cx - w / 2, y: 2, width: w, height: bounds.height - 4), xRadius: 13, yRadius: 13).fill()
            (text as NSString).draw(at: NSPoint(x: cx - sz.width / 2, y: (bounds.height - sz.height) / 2), withAttributes: attrs)
        }
    }
}

final class TouchBarLyricView: NSView {
    var onTap: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onSeekTo: ((Double) -> Void)?
    var onOffset: ((Double) -> Void)?
    var onNext: (() -> Void)?
    var onPrev: (() -> Void)?
    let painter: TBPainter

    private var touchSide: Double = 1
    private var touchStartX: CGFloat = 0
    private var swiped = false
    private var scrubbing = false
    private var scrubMoved = false
    private var twoStart: CGFloat?
    private var twoVolume = 0.0
    private var twoMoved = false
    private var holdTimer: Timer?
    private var pendingTap: DispatchWorkItem?
    private var scrubPart = 0.0
    private var scrubLength = 0.0
    private var syncTouch = false

    init(width: CGFloat) {
        painter = TBPainter(width: width)
        super.init(frame: painter.bounds)
        allowedTouchTypes = [.direct]
        wantsLayer = true
        layer?.addSublayer(painter.layer)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { painter.bounds.size }

    private func touching(_ e: NSEvent) -> [CGFloat] {
        e.touches(matching: .touching, in: self).map { $0.location(in: self).x }
    }

    private func shown() -> (f: TBFrame, sync: Bool) { painter.queue.sync { (painter.f, painter.syncVisible) } }

    override func touchesBegan(with event: NSEvent) {
        let all = touching(event)
        if all.count >= 2 {
            holdTimer?.invalidate(); holdTimer = nil
            pendingTap?.cancel(); pendingTap = nil
            scrubbing = false
            swiped = true
            twoMoved = false
            twoStart = all.reduce(0, +) / CGFloat(all.count)
            twoVolume = SystemVolume.value ?? 0.5
            return
        }
        guard let x = all.first else { return }
        touchStartX = x
        touchSide = x < bounds.midX ? -1 : 1
        swiped = false; scrubbing = false; scrubMoved = false; twoStart = nil; syncTouch = false
        let state = shown(), syncWidth = painter.syncWidth
        if state.sync, x > bounds.width - syncWidth * 2 {
            syncTouch = true
            let step = x > bounds.width - syncWidth ? 0.1 : -0.1
            onOffset?(step)
            painter.openSync()
            painter.show(.text(tr("Сдвиг текста ") + decimal("%+.1f с", state.f.offset + step), 0), for: 0.9)
            return
        }
        holdTimer?.invalidate()
        let ht = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.beginScrub() }
        }
        RunLoop.main.add(ht, forMode: .common)
        holdTimer = ht
    }

    override func touchesMoved(with event: NSEvent) {
        let all = touching(event)
        if let start = twoStart {
            guard all.count >= 2 else { return }
            let dx = all.reduce(0, +) / CGFloat(all.count) - start
            if abs(dx) > 8 { twoMoved = true }
            guard twoMoved else { return }
            let v = min(1, max(0, twoVolume + Double(dx / bounds.width) * 1.6))
            SystemVolume.value = v
            painter.show(.volume(v), for: 0.8)
            return
        }
        guard !syncTouch, let x = all.first else { return }
        if scrubbing {
            if abs(x - touchStartX) > 5 { scrubMoved = true }
            if scrubMoved { scrubPart = fraction(x); painter.setScrub(scrubPart) }
            return
        }
        guard !swiped else { return }
        let dx = x - touchStartX
        if abs(dx) >= 35 {
            swiped = true
            holdTimer?.invalidate(); holdTimer = nil
            pendingTap?.cancel(); pendingTap = nil
            if dx < 0 { onNext?(); painter.show(.text(tr("⏭ След. трек"), 1), for: 0.8) }
            else { onPrev?(); painter.show(.text(tr("⏮ Пред. трек"), -1), for: 0.8) }
        }
    }

    override func touchesEnded(with event: NSEvent) {
        holdTimer?.invalidate(); holdTimer = nil
        if twoStart != nil {
            guard touching(event).isEmpty else { return }
            if !twoMoved { painter.openSync() }
            twoStart = nil
            return
        }
        if swiped || syncTouch { return }
        if scrubbing { endScrub(commit: true); return }
        if let p = pendingTap {
            p.cancel(); pendingTap = nil
            onSeek?(touchSide * 10)
            painter.show(.text(touchSide < 0 ? tr("⏪ −10 с") : tr("⏩ +10 с"), touchSide), for: 0.7)
        } else {
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pendingTap = nil
                    let wasPlaying = self.shown().f.playing
                    self.onTap?()
                    self.painter.show(.text(wasPlaying ? "⏸" : "▶︎", 0), for: 0.6)
                }
            }
            pendingTap = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: w)
        }
    }

    override func touchesCancelled(with event: NSEvent) {
        holdTimer?.invalidate(); holdTimer = nil
        twoStart = nil
        if scrubbing { endScrub(commit: false) }
    }

    private func fraction(_ x: CGFloat) -> Double { Double(min(1, max(0, (x - 44) / max(1, bounds.width - 88)))) }

    private func beginScrub() {
        let f = shown().f
        guard f.duration > 1 else { return }
        pendingTap?.cancel(); pendingTap = nil
        scrubbing = true
        scrubMoved = false
        scrubLength = f.duration
        painter.setScrub(f.position / f.duration)
    }

    private func endScrub(commit: Bool) {
        scrubbing = false
        if commit, scrubMoved { onSeekTo?(scrubPart * scrubLength) }
        painter.setScrub(nil)
    }
}
