import SwiftUI
import AppKit
import CoreText

struct AppleLyricsView: View {
    @ObservedObject var np: NowPlaying
    let clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings
    @ObservedObject var cover: CoverStore

    var body: some View {
        if let track = np.track {
            AppleLyricsScene(track: track, playing: np.isPlaying, image: cover.image, theme: settings.theme,
                             lines: store.lines, status: store.status, scale: settings.fontScale,
                             position: { np.position(at: Date()) }, lyricTime: { clock.position })
        }
    }
}

struct AppleLyricsScene: View {
    let track: TrackInfo
    let playing: Bool
    let image: NSImage?
    let theme: Theme
    let lines: [LyricLine]
    let status: String
    let scale: Double
    let position: () -> Double
    let lyricTime: () -> Double

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width * 0.34, geo.size.height * 0.58)
            HStack(spacing: geo.size.width * 0.06) {
                AppleNowPlaying(track: track, playing: playing, image: image, theme: theme, position: position)
                    .frame(width: side)
                if lines.isEmpty {
                    Text(status)
                        .font(.system(size: 30 * scale, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    AppleLines(lines: lines, playing: playing, size: min(46 * scale, geo.size.width * 0.06), time: lyricTime)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

private struct AppleNowPlaying: View {
    let track: TrackInfo
    let playing: Bool
    let image: NSImage?
    let theme: Theme
    let position: () -> Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let imageID = image.map { ObjectIdentifier($0) }
        VStack(alignment: .leading, spacing: 22) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    ZStack { artwork.id(imageID).transition(.opacity) }
                        .animation(.easeInOut(duration: 0.8), value: imageID)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.45), radius: 26, y: 14)
                .scaleEffect(playing || reduceMotion ? 1 : 0.86)
                .animation(.spring(response: 0.55, dampingFraction: 0.68), value: playing)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(.white)
                Text(track.artist)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .lineLimit(1)
            if track.duration > 1 {
                TimelineView(.periodic(from: .now, by: 1)) { _ in timeBar }
            }
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(colors: [theme.color(0), theme.color(1)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var timeBar: some View {
        let now = min(track.duration, max(0, position()))
        return VStack(spacing: 7) {
            Capsule().fill(.white.opacity(0.22))
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Rectangle().fill(.white.opacity(0.85))
                            .frame(width: geo.size.width * now / track.duration)
                            .animation(.linear(duration: 1), value: now)
                    }
                }
                .clipShape(Capsule())
                .frame(height: 6)
            HStack {
                Text(Self.time(now))
                Spacer()
                Text("-" + Self.time(track.duration - now))
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
        }
    }

    private static func time(_ seconds: Double) -> String {
        let s = Int(seconds)
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

private struct AppleLines: View {
    let lines: [LyricLine]
    let playing: Bool
    let size: CGFloat
    let time: () -> Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cache = LineImages()

    var body: some View {
        TimelineView(.animation(minimumInterval: playing ? nil : 0.25)) { _ in
            let now = time()
            Canvas { context, area in
                AppleScroll(context: context, area: area, lines: lines, time: now, size: size, still: reduceMotion, cache: cache).draw()
            }
        }
        .accessibilityHidden(true)
    }
}

final class LineImages {
    struct Word { let x: CGFloat; let y: CGFloat; let width: CGFloat; let shift: CGFloat }
    struct Line { let image: Image?; let words: [Word]; let rows: Int; let size: CGSize; let height: CGFloat }
    static let pad: CGFloat = 6
    private var store: [String: Line] = [:]

    func line(_ words: [String], size: CGFloat, room: CGFloat) -> Line {
        let key = "\(size)|\(room)|" + words.joined(separator: " ")
        if let ready = store[key] { return ready }
        if store.count > 40 { store.removeAll() }
        let made = make(words, size: size, room: room)
        store[key] = made
        return made
    }

    private func make(_ words: [String], size: CGFloat, room: CGFloat) -> Line {
        let row = size * 1.20, loose = size * 1.70
        var count = 0
        let font = NSFont.systemFont(ofSize: size, weight: .bold)
        let color = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        let set = words.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: [.font: font, color: CGColor(gray: 1, alpha: 1)])) }
        var out: [Word] = []
        var x: CGFloat = 0, y: CGFloat = 0, widest: CGFloat = 0
        for item in set {
            let w = CGFloat(CTLineGetTypographicBounds(item, nil, nil, nil))
            if x > 0 && x + w > room { x = 0; y += row; count += 1 }
            out.append(Word(x: x, y: y, width: w, shift: CGFloat(count) * (loose - row)))
            x += w + size * 0.26
            widest = max(widest, out[out.count - 1].x + w)
        }
        let pad = Self.pad, scale: CGFloat = 2
        let full = CGSize(width: widest + pad * 2, height: CGFloat(count + 1) * loose + pad * 2)
        guard let ctx = CGContext(data: nil, width: Int(full.width * scale), height: Int(full.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return Line(image: nil, words: out, rows: count + 1, size: full, height: y + row) }
        ctx.scaleBy(x: scale, y: scale)
        for (item, spot) in zip(set, out) {
            ctx.textPosition = CGPoint(x: pad + spot.x, y: full.height - pad - spot.y - spot.shift - size * 0.95)
            CTLineDraw(item, ctx)
        }
        let image = ctx.makeImage().map { Image(decorative: $0, scale: scale) }
        return Line(image: image, words: out, rows: count + 1, size: full, height: y + row)
    }
}

struct AppleScroll {
    let context: GraphicsContext
    let area: CGSize
    let lines: [LyricLine]
    let time: Double
    let size: CGFloat
    let still: Bool
    let cache: LineImages
    var probe: ((Int, Double, Double) -> Void)? = nil

    private struct Row { let index: Int; let line: LineImages.Line?; let height: CGFloat }

    private func gap(after i: Int) -> ClosedRange<Double>? {
        let from = i < 0 ? 0 : lines[i].end + 0.8
        guard i + 1 < lines.count else { return nil }
        let to = lines[i + 1].time
        return to - from > 2.6 ? from...to : nil
    }

    private func opened(_ g: ClosedRange<Double>) -> Double {
        Stage.smooth((time - g.lowerBound) / 0.6) * (1 - Stage.smooth((time - g.upperBound + 0.42) / 0.5))
    }

    private func arrival(_ k: Int, for row: Int) -> Double {
        let t = time - lines[k].time + 0.22
        if still { return t >= 0.2 ? 1 : 0 }
        let delay = Double(min(6, max(0, row - k + 1))) * 0.045
        return Stage.spring(t - delay, speed: 8.2, damping: 0.86)
    }

    private func active(_ i: Int) -> Double {
        let up = Stage.smooth((time - lines[i].time + 0.20) / 0.42)
        guard i + 1 < lines.count else { return up }
        var down = Stage.smooth((time - lines[i + 1].time + 0.20) / 0.42)
        if let g = gap(after: i) { down = max(down, Stage.smooth((time - g.lowerBound) / 0.6)) }
        return up * (1 - down)
    }

    private func layout(_ i: Int) -> Row {
        guard !lines[i].words.isEmpty else { return Row(index: i, line: nil, height: size * 0.6) }
        let line = cache.line(lines[i].words, size: size, room: area.width * 0.97)
        return Row(index: i, line: line, height: line.height)
    }

    func draw() {
        let current = lines.lastIndex { $0.time - 0.22 <= time } ?? -1
        let first = max(0, current - 5), last = min(lines.count - 1, current + 8)
        guard first <= last else { return }
        let rows = (first...last).map(layout)
        let spacing = size * 0.58
        let dots = size * 0.95

        var tops: [CGFloat] = []
        var holes: [(y: CGFloat, open: Double, range: ClosedRange<Double>)] = []
        var y: CGFloat = 0
        if first == 0, let g = gap(after: -1) {
            let open = time < g.upperBound ? max(opened(g), time < g.lowerBound + 0.6 ? 1 : 0) : opened(g)
            holes.append((y, open, g))
            y += dots * open
        }
        for row in rows {
            tops.append(y)
            y += row.height + spacing
            if let g = gap(after: row.index) {
                let open = opened(g)
                holes.append((y, open, g))
                y += dots * open
            }
        }

        func stop(_ k: Int) -> CGFloat {
            let top = tops[k - first]
            guard let g = gap(after: k) else { return top }
            return top + (rows[k - first].height + spacing) * Stage.smooth((time - g.lowerBound) / 0.6)
        }

        func focus(for row: Int) -> CGFloat {
            guard current >= first else { return 0 }
            let from = max(first, current - 3)
            var at = first == 0 && from == 0 ? stop(0) * arrival(0, for: row) : stop(from)
            if from < current {
                for k in (from + 1)...current { at += (stop(k) - stop(k - 1)) * arrival(k, for: row) }
            }
            return at
        }

        let anchorY = area.height * 0.32
        for (n, row) in rows.enumerated() {
            let top = anchorY + tops[n] - focus(for: row.index)
            let bottom = top + row.height
            guard bottom > -size, top < area.height + size else { continue }
            let middle = (top + bottom) / 2
            let edge = min(1, max(0, middle / (area.height * 0.15))) * min(1, max(0, (area.height - middle) / (area.height * 0.26)))
            let on = active(row.index)
            probe?(row.index, top, on)
            let far = abs(top - anchorY) / (size * 1.8)
            let base = top < anchorY ? max(0.14, 0.36 - far * 0.07) : max(0.18, 0.46 - far * 0.045)

            var layer = context
            let grow = 0.94 + 0.06 * on
            layer.translateBy(x: 0, y: middle)
            layer.scaleBy(x: grow, y: grow)
            layer.translateBy(x: 0, y: -row.height / 2)
            layer.opacity = edge
            let blur = min(3.2, max(0, far - 0.6) * 0.75) * (1 - on)
            if blur > 0.3 { layer.addFilter(.blur(radius: blur)) }

            guard let line = row.line else {
                drawDots(layer, y: row.height / 2, open: 1, light: base + (1 - base) * on, part: 1)
                continue
            }
            guard let picture = line.image else { continue }
            let image = layer.resolve(picture)
            let pad = LineImages.pad
            let frame = CGRect(x: -pad, y: -pad, width: line.size.width, height: line.size.height)
            if on < 0.01 {
                layer.opacity *= base
                for k in 0..<line.rows {
                    var strip = layer
                    strip.clip(to: Path(CGRect(x: -pad, y: CGFloat(k) * size * 1.20 - pad, width: line.size.width, height: size * 1.55)))
                    strip.draw(image, in: frame.offsetBy(dx: 0, dy: -CGFloat(k) * size * 0.50))
                }
                continue
            }
            let sung = LyricsClock.wordProgress(lines[row.index], time + 0.05)
            let bright = base + (1 - base) * on, dim = base + (0.40 - base) * on
            for (i, word) in line.words.enumerated() {
                let part = min(1, max(0, sung - Double(i)))
                let lift = still ? 0 : size * 0.045 * on * Stage.smooth(part * 1.4)
                let cell = CGRect(x: word.x - size * 0.10, y: word.y - pad, width: word.width + size * 0.20, height: size * 1.55)
                var piece = layer
                piece.translateBy(x: 0, y: -lift)
                guard part > 0, part < 1 else {
                    piece.clip(to: Path(cell))
                    piece.opacity *= part > 0 ? bright : dim
                    piece.draw(image, in: frame.offsetBy(dx: 0, dy: -word.shift))
                    continue
                }
                let head = word.x + word.width * (-0.25 + 1.5 * part)
                piece.clip(to: Path(cell))
                piece.drawLayer { glyphs in
                    glyphs.draw(image, in: frame.offsetBy(dx: 0, dy: -word.shift))
                    glyphs.blendMode = .destinationIn
                    glyphs.fill(Path(cell.insetBy(dx: -4, dy: -4)),
                                with: .linearGradient(Gradient(colors: [.white.opacity(bright), .white.opacity(dim)]),
                                                      startPoint: CGPoint(x: head - word.width * 0.25, y: 0),
                                                      endPoint: CGPoint(x: head + word.width * 0.25, y: 0)))
                }
            }
        }
        for hole in holes where hole.open > 0.01 {
            var layer = context
            let part = (time - hole.range.lowerBound) / (hole.range.upperBound - hole.range.lowerBound)
            layer.translateBy(x: 0, y: anchorY + hole.y - focus(for: current) + dots * 0.4)
            drawDots(layer, y: 0, open: hole.open, light: 1, part: part)
        }
    }

    private func drawDots(_ layer: GraphicsContext, y: CGFloat, open: Double, light: Double, part: Double) {
        let breath = still ? 1 : 1 + 0.08 * sin(time * 2.2)
        for i in 0..<3 {
            let lit = min(1, max(0, part * 3 - Double(i)))
            let r = size * 0.155 * open * breath
            let x = size * 0.18 + CGFloat(i) * size * 0.52
            layer.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                       with: .color(.white.opacity((0.28 + 0.72 * lit) * open * light)))
        }
    }
}
