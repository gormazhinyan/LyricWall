import SwiftUI
import AppKit
import QuartzCore

enum VinylArt {
    static func render(_ img: NSImage?, px: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let s = CGFloat(px)
        let r = CGRect(x: 0, y: 0, width: s, height: s)
        ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1))
        ctx.fillEllipse(in: r)
        ctx.setLineWidth(1.2)
        for i in 0..<14 {
            let inset: CGFloat = s * 0.06 + CGFloat(i) * s * 0.012
            let alpha: CGFloat = i % 2 == 0 ? 0.09 : 0.04
            ctx.setStrokeColor(CGColor(gray: 1, alpha: alpha))
            ctx.strokeEllipse(in: r.insetBy(dx: inset, dy: inset))
        }
        ctx.saveGState()
        ctx.addEllipse(in: r)
        ctx.clip()
        let colors = [CGColor(gray: 1, alpha: 0.0), CGColor(gray: 1, alpha: 0.08), CGColor(gray: 1, alpha: 0.0)] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.3, 0.5, 0.7]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: s, y: s), options: [])
        }
        ctx.restoreGState()

        let labelR = r.insetBy(dx: s * 0.22, dy: s * 0.22)
        ctx.saveGState()
        ctx.addEllipse(in: labelR)
        ctx.clip()
        if let cg = img?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.draw(cg, in: labelR)
        } else {
            ctx.setFillColor(CGColor(red: 0.5, green: 0.2, blue: 0.9, alpha: 1))
            ctx.fill(labelR)
        }
        ctx.restoreGState()
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fillEllipse(in: r.insetBy(dx: s * 0.48, dy: s * 0.48))
        return ctx.makeImage()
    }

    static func fade(_ layer: CALayer) {
        let tr = CATransition()
        tr.type = .fade
        tr.duration = 0.8
        layer.add(tr, forKey: "fade")
    }
}

final class VinylNSView: NSView {
    private let disc = CALayer()
    private var currentImage: NSImage?
    private var rendered = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(disc)
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = 0.0
        a.toValue = -2.0 * Double.pi
        a.duration = 3.5
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        disc.add(a, forKey: "spin")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.bounds = bounds
        disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    func set(image: NSImage?, spinning: Bool) {
        if image !== currentImage || !rendered {
            if rendered { VinylArt.fade(disc) }
            currentImage = image
            rendered = true
            disc.contents = VinylArt.render(image, px: 400)
        }
        if spinning && disc.speed == 0 {
            let paused = disc.timeOffset
            disc.speed = 1
            disc.timeOffset = 0
            disc.beginTime = 0
            let since = disc.convertTime(CACurrentMediaTime(), from: nil) - paused
            disc.beginTime = since
        } else if !spinning && disc.speed != 0 {
            let t = disc.convertTime(CACurrentMediaTime(), from: nil)
            disc.speed = 0
            disc.timeOffset = t
        }
    }
}

struct VinylView: NSViewRepresentable {
    let image: NSImage?
    let spinning: Bool

    func makeNSView(context: Context) -> VinylNSView {
        VinylNSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    }

    func updateNSView(_ nsView: VinylNSView, context: Context) {
        nsView.set(image: image, spinning: spinning)
    }
}

struct NowPlayingCard: View {
    let track: TrackInfo
    let playing: Bool
    let image: NSImage?
    let theme: Theme

    var body: some View {
        let side: CGFloat = 110
        let imageID: ObjectIdentifier? = image.map { ObjectIdentifier($0) }
        HStack(spacing: 18) {
            ZStack(alignment: .leading) {
                VinylView(image: image, spinning: playing)
                    .frame(width: side, height: side)
                    .offset(x: side * 0.45)
                ZStack {
                    coverImage
                        .id(imageID)
                        .transition(.opacity)
                }
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(color: Color.black.opacity(0.5), radius: 12)
                .animation(.easeInOut(duration: 0.8), value: imageID)
            }
            .frame(width: side * 1.45, height: side, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.color(1))
                    .lineLimit(1)
            }
            .id(track.title + "|" + track.artist)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            Spacer()
        }
        .animation(.easeInOut(duration: 0.5), value: track.title)
    }

    @ViewBuilder
    private var coverImage: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(colors: [theme.color(0), theme.color(1)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

final class TurntableView: NSView {
    var onSeek: ((Double) -> Void)?
    var onToggle: (() -> Void)?

    private let base = CALayer()
    private let platter = CALayer()
    private let disc = CALayer()
    private let arm = CAShapeLayer()
    private let hint = CATextLayer()
    private var angle: CGFloat = 0
    private var spinning = false
    private var dragging = false
    private var lastDragAngle: CGFloat = 0
    private var accumulated: CGFloat = 0
    private var timer: Timer?
    private var lastTick: CFTimeInterval = CACurrentMediaTime()
    private var currentImage: NSImage?
    private var rendered = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        guard let root = layer else { return }
        base.cornerRadius = 22
        base.backgroundColor = CGColor(red: 0.08, green: 0.08, blue: 0.1, alpha: 0.92)
        base.borderColor = CGColor(gray: 1, alpha: 0.12)
        base.borderWidth = 1
        base.shadowColor = CGColor(gray: 0, alpha: 1)
        base.shadowOpacity = 0.5
        base.shadowRadius = 14
        base.shadowOffset = CGSize(width: 0, height: -4)
        root.addSublayer(base)
        platter.backgroundColor = CGColor(gray: 0.16, alpha: 1)
        root.addSublayer(platter)
        root.addSublayer(disc)
        arm.strokeColor = CGColor(gray: 0.85, alpha: 1)
        arm.fillColor = CGColor(gray: 0.85, alpha: 1)
        arm.lineWidth = 4
        arm.lineCap = .round
        root.addSublayer(arm)
        hint.string = tr("крути — перемотка · 2×клик — пауза")
        hint.fontSize = 9
        hint.foregroundColor = CGColor(gray: 1, alpha: 0.35)
        hint.alignmentMode = .center
        hint.contentsScale = 2
        root.addSublayer(hint)

        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var discCenter: CGPoint {
        CGPoint(x: bounds.midX - bounds.width * 0.05, y: bounds.midY + 6)
    }

    private var discSide: CGFloat { min(bounds.width, bounds.height) * 0.74 }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.frame = bounds.insetBy(dx: 8, dy: 8)
        let c = discCenter
        let ps: CGFloat = discSide + 10
        platter.bounds = CGRect(x: 0, y: 0, width: ps, height: ps)
        platter.cornerRadius = ps / 2
        platter.position = c
        disc.bounds = CGRect(x: 0, y: 0, width: discSide, height: discSide)
        disc.position = c
        arm.frame = bounds
        hint.frame = CGRect(x: 10, y: 12, width: bounds.width - 20, height: 14)
        CATransaction.commit()
        updateArm()
    }

    private func updateArm() {
        let pivot = CGPoint(x: bounds.maxX - 30, y: bounds.maxY - 30)
        let reach: CGFloat = discSide * 0.62
        let a: CGFloat = spinning ? -2.05 : -1.75
        let tip = CGPoint(x: pivot.x + cos(a) * reach, y: pivot.y + sin(a) * reach)
        let p = CGMutablePath()
        p.addEllipse(in: CGRect(x: pivot.x - 7, y: pivot.y - 7, width: 14, height: 14))
        p.move(to: pivot)
        p.addLine(to: tip)
        p.addRect(CGRect(x: tip.x - 4, y: tip.y - 4, width: 8, height: 8))
        arm.path = p
    }

    func set(image: NSImage?, spinning newSpinning: Bool) {
        if image !== currentImage || !rendered {
            if rendered { VinylArt.fade(disc) }
            currentImage = image
            rendered = true
            disc.contents = VinylArt.render(image, px: 420)
        }
        if newSpinning != spinning {
            spinning = newSpinning
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.6)
            updateArm()
            CATransaction.commit()
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(0.1, now - lastTick))
        lastTick = now
        if spinning && !dragging {
            angle -= dt * 2 * CGFloat.pi / 1.8
            if angle < -1000 { angle += 2 * CGFloat.pi * 100 }
            applyAngle()
        }
    }

    private func applyAngle() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        CATransaction.commit()
    }

    private func angleOf(_ e: NSEvent) -> CGFloat {
        let p = convert(e.locationInWindow, from: nil)
        let c = discCenter
        return atan2(p.y - c.y, p.x - c.x)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            dragging = false
            onToggle?()
            return
        }
        dragging = true
        accumulated = 0
        lastDragAngle = angleOf(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let a = angleOf(event)
        var d = a - lastDragAngle
        if d > CGFloat.pi { d -= 2 * CGFloat.pi }
        if d < -CGFloat.pi { d += 2 * CGFloat.pi }
        lastDragAngle = a
        angle += d
        accumulated += d
        applyAngle()
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        if abs(accumulated) > 0.12 {
            let seconds = Double(-accumulated / (2 * CGFloat.pi) * 4.0)
            onSeek?(seconds)
        }
        accumulated = 0
    }
}

struct LyricsView: View {
    @ObservedObject var np: NowPlaying
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings
    @ObservedObject var cover: CoverStore
    let clock: LyricsClock

    var body: some View {
        VStack {
            Spacer()
            if settings.showLyrics { center }
            Spacer()
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(settings.showLyrics ? 1 : 0)
        .animation(.easeInOut(duration: 0.4), value: settings.showLyrics)
        .overlay(alignment: .bottomLeading) {
            footer
                .frame(maxWidth: 490, alignment: .leading)
                .padding(.leading, 32)
                .padding(.bottom, 36)
        }
    }

    @ViewBuilder
    private var center: some View {
        let s: Double = settings.fontScale
        if let msg = np.message, np.track == nil {
            Text(msg)
                .font(.system(size: CGFloat(20 * s), weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.8))
                .multilineTextAlignment(.center)
        } else if np.track == nil {
            EmptyView()
        } else if settings.effectiveStyle == .apple {
            AppleLyricsView(np: np, clock: clock, store: store, settings: settings, cover: cover)
        } else if store.lines.isEmpty {
            Text(store.status)
                .font(.system(size: CGFloat(30 * s), weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.7))
        } else {
            styled(settings.effectiveStyle)
        }
    }

    @ViewBuilder
    private func styled(_ st: LyricsStyle) -> some View {
        switch st {
        case .words: WordModeView(clock: clock, store: store, settings: settings)
        case .flying: FlyingModeView(clock: clock, store: store, settings: settings)
        case .karaoke: KaraokeView(clock: clock, store: store, settings: settings)
        case .single: SingleLineView(clock: clock, store: store, settings: settings)
        case .stack: StackView(clock: clock, store: store, settings: settings)
        case .collage: CollageView(clock: clock, store: store, settings: settings)
        case .lines: LineModeView(clock: clock, store: store, settings: settings)
        case .film: FilmLyricsView(clock: clock, store: store, settings: settings)
        default:
            MotionLyricsView(clock: clock, store: store, settings: settings, style: st)
                .padding(.horizontal, -80)
                .padding(.vertical, -60)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let t = np.track, !(settings.showLyrics && settings.effectiveStyle == .apple) {
            if settings.showVinyl {
                NowPlayingCard(track: t, playing: np.isPlaying, image: cover.image, theme: settings.theme)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: np.isPlaying ? "waveform" : "pause.fill")
                    Text("\(t.title) — \(t.artist)")
                }
                .font(.system(size: CGFloat(15 * settings.fontScale), weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.6))
            }
        }
    }
}

struct SaverView: View {
    @ObservedObject var np: NowPlaying
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings
    @ObservedObject var cover: CoverStore
    let clock: LyricsClock

    var body: some View {
        let left = settings.effectiveStyle == .apple && settings.showLyrics && np.track != nil
        ZStack(alignment: left ? .topLeading : .top) {
            LyricsView(np: np, store: store, settings: settings, cover: cover, clock: clock)
            TimelineView(.everyMinute) { ctx in
                Text(ctx.date, format: .dateTime.hour().minute())
                    .font(.system(size: 110, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.85))
            }
            .padding(.top, left ? 44 : 50)
            .padding(.leading, left ? 74 : 0)
        }
    }
}

final class SaverWindow: NSWindow {
    var onUserAction: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func keyDown(with event: NSEvent) { onUserAction?() }
    override func mouseDown(with event: NSEvent) { onUserAction?() }
}
