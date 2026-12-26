import SwiftUI

struct Stage {
    var context: GraphicsContext
    let size: CGSize
    let lines: [LyricLine]
    let index: Int
    let time: Double
    let theme: Theme
    let unit: CGFloat
    let isPreview: Bool

    struct Face: Hashable {
        var weight: Font.Weight = .heavy
        var design: Font.Design = .default
        var width: Font.Width = .standard
        var italic = false
    }

    struct Pose {
        var x = 0.0, y = 0.0
        var scale = 1.0, sx = 1.0, sy = 1.0
        var turn = 0.0, shear = 0.0
        var opacity = 1.0, blur = 0.0
    }

    struct Glyph { let char: String; let x: Double; let width: Double }

    init(context: GraphicsContext, size: CGSize, lines: [LyricLine], index: Int, time: Double,
         theme: Theme, fontScale: Double, isPreview: Bool) {
        self.context = context
        self.size = size
        self.lines = lines
        self.index = index
        self.time = time
        self.theme = theme
        self.isPreview = isPreview
        unit = max(12, min(122 * fontScale, size.width * 0.15, size.height * 0.23))
    }

    var words: [String] { lines[index].words }
    var starts: [Double] { lines[index].wordStarts }

    func age(_ i: Int) -> Double { time - starts[i] + 0.07 }

    static func smooth(_ v: Double) -> Double {
        let p = min(1, max(0, v))
        return p * p * p * (p * (p * 6 - 15) + 10)
    }

    static func spring(_ t: Double, speed: Double = 13, damping: Double = 0.62) -> Double {
        guard t > 0 else { return 0 }
        let wd = speed * sqrt(1 - damping * damping)
        return 1 - exp(-damping * speed * t) * (cos(wd * t) + damping * speed / wd * sin(wd * t))
    }

    func pop(_ i: Int, delay: Double = 0, damping: Double = 0.62) -> Double {
        Stage.spring(age(i) - delay, damping: damping)
    }

    func camera(at t: Double) -> Double {
        var out = 0.0
        for i in starts.indices.dropFirst() { out += Stage.smooth((t - starts[i] + 0.16) / 0.42) }
        return out
    }

    var cam: Double { camera(at: time) }
    var speed: Double { (camera(at: time + 0.012) - camera(at: time - 0.012)) / 0.024 }

    func lerp(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }

    func along(_ values: [Double], _ at: Double) -> Double {
        guard let last = values.indices.last else { return 0 }
        let p = min(Double(last), max(0, at))
        let i = min(last, Int(p))
        return lerp(values[i], values[min(last, i + 1)], p - Double(i))
    }

    var bright: Color { theme.color(1).blend(with: .white, by: 0.62) }
    var soft: Color { theme.color(2).blend(with: .white, by: 0.42) }
    var accent: Color { theme.color(1).blend(with: .white, by: 0.12) }
    var halfWidth: Double { size.width / unit / 2 }

    func place(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: size.width / 2 + x * unit, y: size.height / 2 + y * unit)
    }

    func resolve(_ string: String, _ face: Face, _ color: Color) -> GraphicsContext.ResolvedText {
        var font = Font.system(size: unit, weight: face.weight, design: face.design).width(face.width)
        if face.italic { font = font.italic() }
        return context.resolve(Text(string).font(font).foregroundColor(color))
    }

    func measure(_ string: String, _ face: Face = Face()) -> Double {
        let key = Key(text: string, face: face, unit: unit)
        if let known = Stage.widths[key] { return known }
        if Stage.widths.count > 4000 { Stage.widths.removeAll() }
        let w = Double(resolve(string, face, .white).measure(in: CGSize(width: 65_536, height: 65_536)).width) / Double(unit)
        Stage.widths[key] = w
        return w
    }

    private struct Key: Hashable { let text: String; let face: Face; let unit: CGFloat }
    nonisolated(unsafe) private static var widths: [Key: Double] = [:]

    func posed(_ p: Pose) -> GraphicsContext {
        var layer = context
        let at = place(p.x, p.y)
        layer.translateBy(x: at.x, y: at.y)
        layer.rotate(by: .radians(p.turn))
        layer.concatenate(CGAffineTransform(a: 1, b: p.shear, c: 0, d: 1, tx: 0, ty: 0))
        layer.scaleBy(x: p.scale * p.sx, y: p.scale * p.sy)
        layer.opacity *= min(1, max(0, p.opacity))
        if p.blur > 0.4 { layer.addFilter(.blur(radius: p.blur)) }
        return layer
    }

    func draw(_ string: String, _ face: Face = Face(), _ color: Color, _ pose: Pose, limit: Double? = nil) {
        guard pose.opacity > 0.01, !string.isEmpty, abs(pose.sx * pose.sy * pose.scale) > 0.002 else { return }
        let text = resolve(string, face, color)
        var p = pose
        let w = measure(string, face) * abs(p.scale)
        let room = limit ?? halfWidth * 1.86
        if w > room { p.scale *= room / w }
        posed(p).draw(text, at: .zero)
    }

    func glyphs(_ string: String, _ face: Face) -> (list: [Glyph], width: Double) {
        var x = 0.0
        var list: [Glyph] = []
        for ch in string {
            let w = measure(String(ch), face)
            list.append(Glyph(char: String(ch), x: x + w / 2, width: w))
            x += w
        }
        return (list.map { Glyph(char: $0.char, x: $0.x - x / 2, width: $0.width) }, x)
    }

    func letters(_ string: String, _ face: Face = Face(), _ color: Color, base: Pose,
                 room: Double? = nil, _ each: (Int, Double, Double) -> Pose) {
        guard base.opacity > 0.01 else { return }
        let (list, width) = glyphs(string, face)
        let fit = min(1, (room ?? halfWidth * 1.8) / max(0.01, width * base.scale))
        let scale = base.scale * fit
        for (i, g) in list.enumerated() {
            let p = each(i, width > 0 ? g.x / width * 2 : 0, width)
            guard p.opacity > 0.01 else { continue }
            let lx = (g.x + p.x) * scale * base.sx, ly = p.y * scale * base.sy
            var out = p
            out.x = base.x + lx * cos(base.turn) - ly * sin(base.turn)
            out.y = base.y + lx * sin(base.turn) + ly * cos(base.turn)
            out.scale = p.scale * scale
            out.sx = p.sx * base.sx
            out.sy = p.sy * base.sy
            out.turn = p.turn + base.turn
            out.opacity = p.opacity * base.opacity
            out.blur = p.blur + base.blur
            posed(out).draw(resolve(g.char, face, color), at: .zero)
        }
    }

    func rect(_ w: Double, _ h: Double) -> CGRect {
        let width = CGFloat(w) * unit, height = CGFloat(h) * unit
        return CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
    }

    func panel(_ pose: Pose, _ w: Double, _ h: Double, radius: Double, _ color: Color, stroke: Double? = nil) {
        guard pose.opacity > 0.01, w > 0.01, h > 0.01 else { return }
        let path = Path(roundedRect: rect(w, h), cornerRadius: min(radius, w / 2, h / 2) * unit)
        if let stroke { posed(pose).stroke(path, with: .color(color), lineWidth: stroke) }
        else { posed(pose).fill(path, with: .color(color)) }
    }

    func icon(_ word: String, _ pose: Pose, _ color: Color, fallback: String? = nil) {
        guard let name = LyricSymbols.name(for: word) ?? fallback, pose.opacity > 0.01 else { return }
        let image = Text(Image(systemName: name)).font(.system(size: unit, weight: .bold)).foregroundColor(color)
        posed(pose).draw(context.resolve(image), at: .zero)
    }

    func dot(_ x: Double, _ y: Double, _ radius: Double, _ color: Color) {
        let c = place(x, y)
        context.fill(Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)),
                     with: .color(color))
    }

    func flow(_ list: [String], _ face: Face, scale: Double, width: Double, row: Double)
        -> [(x: Double, y: Double, w: Double)] {
        let gap = 0.26 * scale
        var rows: [[(Int, Double)]] = [[]]
        var used = 0.0
        for (i, word) in list.enumerated() {
            let w = measure(word, face) * scale
            if used > 0 && used + gap + w > width { rows.append([]); used = 0 }
            rows[rows.count - 1].append((i, w))
            used += (used > 0 ? gap : 0) + w
        }
        var out = [(x: Double, y: Double, w: Double)](repeating: (0, 0, 0), count: list.count)
        for (r, items) in rows.enumerated() {
            let total = items.reduce(0) { $0 + $1.1 } + gap * Double(max(0, items.count - 1))
            var x = -total / 2
            for (i, w) in items {
                out[i] = (x + w / 2, (Double(r) - Double(rows.count - 1) / 2) * row, w)
                x += w + gap
            }
        }
        return out
    }

    func each(back: Double = 3.4, ahead: Double = 0.98, _ body: (Int, Double) -> Void) {
        let c = cam
        words.indices.map { ($0, Double($0) - c) }
            .filter { $0.1 > -back && $0.1 < ahead }
            .sorted { abs($0.1) > abs($1.1) }
            .forEach { body($0.0, $0.1) }
    }

    func near(_ d: Double) -> Double { max(0, 1 - abs(d)) }
}

enum LyricSymbols {
    static func name(for word: String) -> String? {
        switch word.lowercased().trimmingCharacters(in: .punctuationCharacters) {
        case "star", "stars", "звезда", "звёзды", "звезды", "звёзд": return "star.fill"
        case "light", "lights", "свет", "огни", "shine": return "sparkles"
        case "rain", "дождь", "дождём", "дождя": return "cloud.rain.fill"
        case "night", "moon", "tonight", "луна", "ночь", "ночью", "луной": return "moon.stars.fill"
        case "sun", "day", "daylight", "солнце", "день": return "sun.max.fill"
        case "fly", "bird", "лететь", "летать", "птица": return "bird.fill"
        case "eyes", "eye", "see", "глаза", "глаз", "вижу": return "eye.fill"
        case "city", "town", "город", "города", "городе": return "building.2.fill"
        case "heart", "love", "сердце", "любовь", "люблю": return "heart.fill"
        case "ocean", "sea", "water", "море", "морем", "океан", "вода": return "water.waves"
        case "fire", "burn", "огонь", "пламя", "горит": return "flame.fill"
        case "home", "house", "дом", "дома", "домой": return "house.fill"
        case "phone", "call", "телефон", "звони", "звонок": return "phone.fill"
        case "car", "drive", "машина", "тачка": return "car.fill"
        case "money", "деньги", "cash": return "banknote.fill"
        case "music", "song", "музыка", "песня": return "music.note"
        case "time", "время", "часы": return "clock.fill"
        case "world", "мир", "planet": return "globe"
        case "snow", "cold", "снег", "зима", "холод": return "snowflake"
        case "road", "way", "дорога", "путь": return "road.lanes"
        default: return nil
        }
    }
}

extension Stage {
    func render(_ style: LyricsStyle) {
        guard !words.isEmpty, starts.count == words.count else { return }
        switch style {
        case .ship, .visual, .scatter, .reel, .mosaic, .slant: layouts(style)
        case .elastic, .stomp, .warp, .recoil, .flex: impact(style)
        case .fisheye, .fisheyeVisual, .glide, .iris, .followFocus, .constellation: lens(style)
        case .echo, .prism, .hinge, .torque, .rush: depth(style)
        case .broadside, .typeset, .clippings, .silverType, .highlighter: paper(style)
        case .portal, .storyboard, .script, .cutscene: scenes(style)
        case .neon, .liquid, .dust, .ripple, .spotlight, .gravity: lights(style)
        case .apple: appleCard()
        default: break
        }
    }

    static func scrollsItself(_ style: LyricsStyle) -> Bool {
        switch style {
        case .highlighter, .storyboard, .script, .apple: return true
        default: return false
        }
    }

    private func layouts(_ style: LyricsStyle) {
        let sway = sin(time * 0.9) * 0.02
        switch style {
        case .ship:
            each(ahead: 1.9) { i, d in
                let n = near(d)
                draw(words[i], Face(weight: .black, italic: d > 0.5), d < -0.3 ? soft : bright,
                     Pose(y: d * 0.86 + (d < 0 ? -0.10 : 0.10) * (1 - n), scale: lerp(0.32, 1.0, n), sy: 1 + abs(speed) * 0.045 * n,
                          opacity: d > 0 ? lerp(0.0, 1, min(1, (1.9 - d) * 0.75)) * lerp(0.45, 1, n) : 1 + d * 0.3))
            }
        case .visual:
            each { i, d in
                let n = near(d), p = pop(i)
                let w = measure(words[i], Face(weight: .black)) * lerp(0.5, 0.95, n)
                draw(words[i], Face(weight: .black), d < -0.4 ? soft : bright,
                     Pose(y: d * 0.92, scale: lerp(0.5, 0.95, n), turn: sway * (i % 2 == 0 ? 1 : -1),
                          opacity: d > 0 ? n : 1 + d * 0.3))
                icon(words[i], Pose(x: -min(w, halfWidth * 1.5) / 2 - 0.42 * lerp(0.6, 1, n), y: d * 0.92, scale: 0.46 * lerp(0.6, 1, n) * p,
                                    turn: (1 - p) * -1.2, opacity: d > 0 ? n : 1 + d * 0.3), accent)
            }
        case .scatter:
            let px = words.indices.map { ($0 % 2 == 0 ? -0.62 : 0.62) + (hashD($0 * 7 + index) - 0.5) * 0.7 }
            let py = words.indices.map { Double($0) * 0.98 }
            let cx = along(px, cam), cy = along(py, cam)
            each { i, d in
                let n = near(d), p = pop(i, damping: 0.5)
                let turn = (hashD(i * 13 + index) - 0.5) * 0.30 + (1 - p) * 0.35
                let at = Pose(x: px[i] - cx, y: py[i] - cy, scale: lerp(0.55, 0.98, n) * lerp(0.6, 1, p), turn: turn,
                              opacity: d > 0 ? min(1, p * 1.4) : 1 + d * 0.27)
                let w = min(halfWidth * 1.7, measure(words[i], Face(weight: .black)))
                var frame = at
                frame.opacity = n * at.opacity
                panel(frame, w + 0.5, 1.28, radius: 0.10, accent.opacity(0.20))
                panel(frame, w + 0.5, 1.28, radius: 0.10, accent, stroke: 2.5)
                draw(words[i], Face(weight: .black), d < -0.4 ? soft : bright, at)
            }
        case .reel:
            each(back: 2.1, ahead: 2.1) { i, d in
                let a = d * 0.74
                let face = max(0, cos(a))
                draw(words[i], Face(weight: d > -0.5 && d < 0.5 ? .medium : .light), d < -0.4 ? soft : bright,
                     Pose(y: sin(a) * 1.55, scale: lerp(0.45, 1.12, face), sy: lerp(0.35, 1, face), turn: sway,
                          opacity: pow(face, 1.6)))
            }
        case .mosaic:
            let shift = cam * 0.9 + time * 0.05
            for row in -2...2 {
                for col in -5...5 {
                    let x = (Double(col) - shift.truncatingRemainder(dividingBy: 1)) * 1.12
                    let k = col + Int(shift.rounded(.down))
                    let lit = hashD(k * 31 + row * 7)
                    let glow = 0.05 + 0.13 * pow(0.5 + 0.5 * sin(time * 1.6 + lit * 40), 3)
                    panel(Pose(x: x, y: Double(row) * 1.12, opacity: max(0, 1 - abs(x) / 5.4)), 1.04, 1.04, radius: 0.12,
                          (lit > 0.5 ? theme.color(1) : theme.color(2)).opacity(glow))
                }
            }
            each(back: 0.98) { i, d in
                let drift = -min(0.35, max(0, age(i)) * 0.12)
                letters(words[i], Face(weight: .black, design: .rounded), bright,
                        base: Pose(x: d * halfWidth * 1.35 + drift, scale: 1.28, opacity: near(d))) { k, u, _ in
                    let p = pop(i, delay: Double(k) * 0.028)
                    return Pose(y: u * u * 0.26 - 0.10 + (1 - p) * 0.7, turn: u * 0.20 + (1 - p) * 0.5, opacity: min(1, p * 1.5))
                }
            }
        case .slant:
            each { i, d in
                let n = near(d)
                letters(words[i].uppercased(), Face(weight: .black, width: .condensed), d < -0.4 ? soft : bright,
                        base: Pose(x: d * 0.62, y: d * 0.98, scale: lerp(0.62, 1.22, n), turn: -0.17 + d * 0.02,
                                   opacity: d > 0 ? 1 : 1 + d * 0.28)) { k, _, _ in
                    let p = Stage.spring(age(i) - Double(k) * 0.032, speed: 15, damping: 0.72)
                    return Pose(x: (1 - p) * -0.9, y: (1 - p) * 0.8, opacity: min(1, p * 1.6))
                }
            }
        default: break
        }
    }

    private func impact(_ style: LyricsStyle) {
        switch style {
        case .elastic:
            let face = Face(weight: .black)
            let widths = words.map { min(halfWidth * 1.6, measure($0, face)) }
            let current = max(0, words.indices.last { age($0) > 0 } ?? 0)
            let before = current > 0 ? widths[current - 1] : 0
            let p = Stage.spring(age(current), speed: 15, damping: 0.38)
            let w = lerp(before, widths[current], p)
            let tilt = -0.09 + (p - 1) * 0.12
            panel(Pose(x: 0.03, y: 0.05, sy: 2 - lerp(0.75, 1, p), turn: tilt), max(0.3, w + 0.55), 1.22, radius: 0.16, accent.opacity(0.85))
            each { i, d in
                if i == current {
                    draw(words[i], face, Color(hex: 0x17121F), Pose(scale: 1, sx: lerp(0.35, 1, p), sy: 2 - lerp(0.65, 1, p),
                                                                    turn: tilt, opacity: min(1, age(i) * 14)))
                } else if d < 0 {
                    draw(words[i], face, soft, Pose(x: 0.1 * d, y: -0.62 + d * 0.52, scale: lerp(0.36, 0.7, near(d)), turn: tilt,
                                                    opacity: min(1, -d * 3) * (1.3 + d * 0.38)))
                }
            }
        case .stomp:
            each { i, d in
                let n = near(d), side = i % 2 == 0 ? -1.0 : 1.0
                letters(words[i], Face(weight: .black), d < -0.4 ? soft : bright,
                        base: Pose(x: side * 0.25 * (1 - n), y: d * 1.02, scale: lerp(0.45, 1.22, n), turn: side * 0.13 * lerp(0.5, 1, n),
                                   opacity: d > 0 ? 1 : 1 + d * 0.32)) { k, _, _ in
                    let p = Stage.spring(age(i) - Double(k) * 0.036, speed: 19, damping: 0.42)
                    return Pose(y: (1 - p) * -0.12, scale: lerp(2.1, 1, p), turn: (1 - p) * 0.3 * side, opacity: min(1, p * 2))
                }
            }
        case .warp:
            let groups = stride(from: 0, to: words.count, by: 2).map { Array($0..<min($0 + 2, words.count)) }
            for (g, items) in groups.enumerated() {
                let shown = Stage.smooth(age(items[0]) / 0.30)
                let gone = g + 1 < groups.count ? Stage.smooth(age(groups[g + 1][0]) / 0.26) : 0
                guard shown > 0, gone < 1 else { continue }
                let phrase = items.map { words[$0] }.joined(separator: " ")
                let first = words[items[0]].count
                let face = Face(weight: .black, width: .condensed)
                let fit = min(1.9, halfWidth * 1.75 / max(0.5, measure(phrase, face)))
                letters(phrase, face, bright, base: Pose(y: -gone * 0.6, scale: fit, opacity: 1 - gone, blur: gone * 8)) { k, u, _ in
                    let word = k <= first || items.count == 1 ? items[0] : items[1]
                    let p = Stage.spring(age(word) - abs(u) * 0.08, speed: 12, damping: 0.45)
                    let wave = sin(time * 3.2 - u * 3.4) * 0.09
                    return Pose(x: u * 0.35 * (1 - p), sx: lerp(0.5, 1, p), sy: lerp(0.15, 1.12, p) + wave, opacity: min(1, p * 1.6))
                }
            }
        case .recoil:
            each(back: 0.98) { i, d in
                let side = i % 2 == 0 ? 1.0 : -1.0
                let p = Stage.spring(age(i), speed: 14, damping: 0.45)
                let leave = max(0, -d)
                letters(words[i], Face(weight: .black, width: .expanded), bright,
                        base: Pose(x: side * (1 - p) * halfWidth * 1.3 - side * leave * leave * halfWidth * 1.9, scale: 1.12,
                                   turn: side * (1 - p) * -0.22, opacity: min(1, age(i) * 9) * (1 - leave), blur: leave * 7)) { _, u, _ in
                    Pose(y: u * u * 0.16 * p - 0.05, turn: u * 0.14 * p)
                }
                icon(words[i], Pose(x: 0, y: 1.02, scale: 0.5 * p, turn: (1 - p) * 2, opacity: near(d)), accent)
            }
        case .flex:
            let face = Face(weight: .black, width: .condensed)
            let per = max(1, min(4, Int((Double(words.count) / 3).rounded(.up))))
            let rows = stride(from: 0, to: words.count, by: per).map { Array($0..<min($0 + per, words.count)) }
            let row = min(1.15, size.height / unit * 0.84 / Double(rows.count))
            for (r, items) in rows.enumerated() {
                let weights = items.map { 1 + 0.75 * near(Double($0) - cam) }
                let natural = items.map { measure(words[$0], face) }
                let gap = 0.22
                let total = zip(natural, weights).reduce(0) { $0 + $1.0 * $1.1 } + gap * Double(items.count - 1)
                let fit = min(row * 0.88, halfWidth * 1.7 / total)
                var x = -total * fit / 2
                for (k, i) in items.enumerated() {
                    let w = natural[k] * weights[k] * fit
                    let p = pop(i), n = near(Double(i) - cam)
                    draw(words[i], face, n > 0.5 ? bright : soft,
                         Pose(x: x + w / 2, y: (Double(r) - Double(rows.count - 1) / 2) * row, scale: fit, sx: weights[k],
                              sy: 1 + 0.10 * n, opacity: lerp(0.22, lerp(0.72, 1, n), min(1, p))), limit: 99)
                    x += w + gap * fit
                }
            }
        default: break
        }
    }

    private func lens(_ style: LyricsStyle) {
        switch style {
        case .fisheye, .fisheyeVisual:
            each(back: 1.9, ahead: 1.9) { i, d in
                let a = d * 0.82
                let face = max(0, cos(a))
                let bend = sin(a) * 0.42 - speed * 0.02
                letters(words[i], Face(weight: .black, design: .rounded), d < -0.4 ? soft : bright,
                        base: Pose(y: sin(a) * 1.42, scale: lerp(0.42, 1.2, face), sy: lerp(0.4, 1, face),
                                   opacity: pow(face, 1.4) * (d > 0.5 ? 0.6 : 1), blur: min(6, abs(speed) * 0.45 * (1 - face)))) { _, u, w in
                    let edge = u * u
                    return Pose(x: -u * edge * w * 0.03, y: -bend * edge * 0.9, scale: 1.10 - 0.24 * edge, turn: -bend * u * 0.55)
                }
                if style == .fisheyeVisual {
                    let w = min(halfWidth * 1.5, measure(words[i], Face(weight: .black, design: .rounded)) * lerp(0.42, 1.2, face))
                    icon(words[i], Pose(x: -w / 2 - 0.42 * face, y: sin(a) * 1.42 - bend * 0.5, scale: 0.5 * face, turn: -bend,
                                        opacity: face), accent)
                }
            }
        case .glide:
            let px = words.indices.map { sin(Double($0) * 1.7 + Double(index)) * 0.55 }
            let turns = words.indices.map { sin(Double($0) * 2.3 + Double(index)) * 0.07 }
            let cx = along(px, cam), roll = along(turns, cam)
            var world = self
            world.context.translateBy(x: size.width / 2, y: size.height / 2)
            world.context.rotate(by: .radians(-roll))
            let zoom = 1 + 0.03 * sin(time * 0.8) - min(0.16, abs(speed) * 0.035)
            world.context.scaleBy(x: zoom, y: zoom)
            world.context.translateBy(x: -size.width / 2, y: -size.height / 2)
            each(back: 2) { i, d in
                let light = i % 2 == 0
                world.draw(words[i], Face(weight: light ? .light : .black), d < -0.4 ? soft : bright,
                           Pose(x: px[i] - cx, y: d * 1.24, scale: 1.18, turn: turns[i],
                                opacity: d > 0 ? min(1, pop(i)) : 1 + d * 0.55, blur: d > 0 ? (1 - min(1, pop(i))) * 9 : 0))
            }
        case .iris, .constellation:
            let stars = style == .constellation
            let rx = min(halfWidth * 0.8, stars ? 3.3 : 2.9), ry = stars ? 1.6 : 1.5
            let spin = time * (stars ? 0.16 : 0.22) + cam * 0.5
            func orbit(_ a: Double) -> (Double, Double) {
                let x = cos(a) * rx, y = sin(a) * ry
                return (x * cos(0.16) + y * sin(0.16), -x * sin(0.16) + y * cos(0.16))
            }
            if stars {
                var chain = Path()
                for i in 0..<(isPreview ? 22 : 46) {
                    let a = hashD(i + 40) * 2 * .pi + time * 0.02 * (1 + hashD(i))
                    let r = sqrt(hashD(i + 80))
                    let x = cos(a) * r * halfWidth * 0.95, y = sin(a) * r * 2.1
                    let twinkle = 0.35 + 0.65 * pow(0.5 + 0.5 * sin(time * (1 + 2 * hashD(i + 9)) + Double(i)), 2)
                    dot(x, y, 0.8 + 1.8 * hashD(i + 4), bright.opacity(0.75 * twinkle))
                    if i < 9 { i == 0 ? chain.move(to: place(x, y)) : chain.addLine(to: place(x, y)) }
                }
                context.stroke(chain, with: .color(soft.opacity(0.20)), lineWidth: 1)
            }
            var ring = Path()
            let drawn = Stage.smooth(age(0) / 1.1)
            for k in 0...72 where Double(k) / 72 <= drawn {
                let (x, y) = orbit(spin + Double(k) / 72 * 2 * .pi)
                k == 0 ? ring.move(to: place(x, y)) : ring.addLine(to: place(x, y))
            }
            context.stroke(ring, with: .color(accent.opacity(0.55)),
                           style: StrokeStyle(lineWidth: stars ? 1.2 : 2, lineCap: .round, dash: stars ? [2, 8] : []))
            each(back: 6) { i, d in
                let out = min(1, max(0, -d))
                let (ox, oy) = orbit(-1.2 + Double(i) * 0.95 + time * 0.10)
                let p = pop(i, damping: 0.55)
                if stars && d > -0.6 {
                    letters(words[i], Face(weight: .black, design: .rounded), bright,
                            base: Pose(x: ox * out, y: oy * out, scale: lerp(1.05, 0.36, out))) { k, _, _ in
                        let q = pop(i, delay: hashD(k * 5 + i) * 0.10)
                        return Pose(y: (1 - q) * -0.25, scale: lerp(0.2, 1, q), opacity: min(1, q), blur: (1 - min(1, q)) * 10)
                    }
                } else {
                    draw(words[i], Face(weight: .black, design: stars ? .rounded : .serif), out > 0.5 ? soft : bright,
                         Pose(x: ox * out, y: oy * out, scale: lerp(lerp(0.5, 1.08, p), 0.36, out), turn: (1 - p) * -0.3 + out * 0.10 * sin(Double(i)),
                              opacity: min(1, p * 1.5) * (1.1 + min(0, d + 1) * 0.2), blur: (1 - min(1, p)) * 5))
                }
            }
        case .followFocus:
            let face = Face(weight: .bold)
            var centers: [Double] = []
            var x = 0.0
            for word in words { let w = measure(word, face); centers.append(x + w / 2); x += w + 0.30 }
            let focus = along(centers, cam)
            var world = self
            world.context.translateBy(x: size.width / 2, y: size.height / 2)
            world.context.rotate(by: .radians(-0.035 + sin(time * 0.6) * 0.012))
            world.context.translateBy(x: -size.width / 2, y: -size.height / 2)
            for i in words.indices where abs(centers[i] - focus) < halfWidth * 1.7 {
                let d = Double(i) - cam, n = near(d)
                world.draw(words[i], face, d < -0.4 ? soft : bright,
                           Pose(x: (centers[i] - focus) * 1.12, scale: lerp(1, 1.12, n), opacity: d > 0 ? lerp(0.22, 1, n) : lerp(0.6, 1, n),
                                blur: min(9, abs(d) * (d > 0 ? 6 : 2.6))), limit: 99)
            }
        default: break
        }
    }

    private func depth(_ style: LyricsStyle) {
        switch style {
        case .echo:
            each { i, d in
                let n = near(d)
                if d > -0.8 {
                    for k in (1...6).reversed() {
                        let late = Double(k)
                        let p = Stage.spring(age(i) - late * 0.05, speed: 11, damping: 0.5)
                        let ring = Stage.smooth(1 - age(i) / 1.6)
                        draw(words[i], Face(weight: .black), k % 2 == 0 ? accent : soft,
                             Pose(y: d * 0.95 + (1 - p) * 0.9 - late * (0.05 + 0.055 * ring), scale: lerp(0.5, 1.08, n) * (1 - late * 0.012),
                                  opacity: min(1, p) * n * 0.42 / sqrt(late)))
                    }
                }
                let p = Stage.spring(age(i), speed: 11, damping: 0.5)
                draw(words[i], Face(weight: .black), d < -0.4 ? soft : bright,
                     Pose(y: d * 0.95 + (1 - p) * 0.9, scale: lerp(0.45, 1.08, n), opacity: d > 0 ? min(1, p * 1.5) : 1 + d * 0.3))
            }
        case .prism:
            let light = time * 0.7
            each { i, d in
                let n = near(d), p = pop(i, damping: 0.5)
                let base = Pose(y: d * 1.02, scale: lerp(0.45, 1.1, n), turn: -0.05 + (1 - p) * 0.25, opacity: d > 0 ? min(1, p * 1.5) : 1 + d * 0.3)
                if n > 0.05 {
                    for k in (1...9).reversed() {
                        var layer = base
                        layer.x += cos(light) * 0.018 * Double(k) * p
                        layer.y += (0.6 + 0.4 * abs(sin(light))) * 0.020 * Double(k) * p
                        layer.opacity *= n
                        draw(words[i], Face(weight: .black), theme.color(k % 3 == 0 ? 0 : (k > 4 ? 2 : 1)).blend(with: .black, by: 0.12 + Double(k) * 0.035), layer)
                    }
                }
                draw(words[i], Face(weight: .black), d < -0.4 ? soft : bright, base)
            }
        case .hinge:
            each { i, d in
                let side = i % 2 == 0 ? 1.0 : -1.0
                let p = Stage.spring(age(i), speed: 11, damping: 0.6)
                let far = max(0, -d)
                draw(words[i].uppercased(), Face(weight: .black, width: .expanded), d < -0.4 ? soft : bright,
                     Pose(y: d * 0.82 + (1 - p) * 0.35, scale: lerp(1.05, 0.72, min(1, far)), sx: 1 - 0.10 * min(1, far), sy: max(0.02, p),
                          shear: side * (0.20 * min(1, far) + (1 - p) * 0.5), opacity: d > 0 ? min(1, p * 2) : 1 + d * 0.3))
            }
        case .torque:
            each { i, d in
                let side = i % 2 == 0 ? 1.0 : -1.0
                let p = Stage.spring(age(i), speed: 10, damping: 0.55)
                let n = near(d)
                draw(words[i], Face(weight: .black), d < -0.4 ? soft : bright,
                     Pose(x: side * 0.32 * (1 - n), y: d * 0.95, scale: lerp(0.6, 1.12, n), sx: max(0.04, abs(cos((1 - p) * .pi * 0.9))),
                          turn: side * (-0.10 - 0.10 * (1 - n)) + (1 - p) * 1.1 * side, shear: side * 0.16 * (1 - n),
                          opacity: d > 0 ? min(1, p * 1.5) : 1 + d * 0.3, blur: (1 - min(1, p)) * 6))
            }
        case .rush:
            for i in 0..<(isPreview ? 16 : 34) {
                let z = (hashD(i + 3) + time * 0.22 + cam * 0.35).truncatingRemainder(dividingBy: 1)
                let a = hashD(i + 60) * 2 * .pi
                let r = 0.4 + z * z * halfWidth * 1.2
                var streak = Path()
                streak.move(to: place(cos(a) * r, sin(a) * r * 0.7))
                let tail = r + (0.05 + abs(speed) * 0.09) * (0.5 + z)
                streak.addLine(to: place(cos(a) * tail, sin(a) * tail * 0.7))
                context.stroke(streak, with: .color(soft.opacity(0.5 * z * (1 - z) * 4 * 0.6)), style: StrokeStyle(lineWidth: 1 + z * 1.6, lineCap: .round))
            }
            each(back: 0.98, ahead: 2.9) { i, d in
                let scale = d > 0 ? 1.15 / (1 + d * 1.5) : 1.15 + pow(-d, 2) * 6
                draw(words[i], Face(weight: .black), d > 0.5 ? soft : bright,
                     Pose(y: d > 0 ? -(1 - 1 / (1 + d * 1.1)) * 1.9 : d * d * 2.4, scale: scale,
                          opacity: d > 0 ? max(0, 1 - d * 0.34) : pow(1 + d, 3), blur: d > 0 ? 0 : -d * 12), limit: d < -0.02 ? 99 : nil)
            }
        default: break
        }
    }

    private func paper(_ style: LyricsStyle) {
        let sheet = Color(hex: 0xF5ECD7), ink = Color(hex: 0x231C28)
        let marker = theme.color(1).blend(with: Color(hex: 0xFFD25A), by: 0.6)
        switch style {
        case .broadside:
            let face = Face(weight: .black, design: .serif)
            each(back: 3) { i, d in
                let side = i % 2 == 0 ? 1.0 : -1.0
                let p = Stage.spring(age(i), speed: 12, damping: 0.58), far = max(0, -d)
                let w = min(halfWidth * 1.5, measure(words[i], face))
                let at = Pose(x: side * (1 - p) * halfWidth * 1.5 + side * far * 0.38, y: d * 0.92, scale: 1 - far * 0.14,
                              turn: side * (0.07 + (1 - p) * 0.35 + far * 0.03), opacity: min(1, age(i) * 9) * (far < 1.4 ? 1 : max(0, 2.4 - far)))
                var shade = at
                shade.x += 0.05; shade.y += 0.08; shade.opacity *= 0.35; shade.blur = 8
                panel(shade, w + 0.8, 1.22, radius: 0.05, .black)
                panel(at, w + 0.8, 1.22, radius: 0.05, i % 2 == 0 ? sheet : marker)
                for edge in [-1.0, 1.0] {
                    var hole = at
                    let reach = edge * (w + 0.8) / 2 * at.scale
                    hole.x += cos(at.turn) * reach; hole.y += sin(at.turn) * reach
                    panel(hole, 0.24, 0.24, radius: 0.12, .black.opacity(0.55))
                }
                draw(words[i], face, ink, at, limit: w * at.scale)
            }
        case .typeset:
            let face = Face(weight: .bold, design: .serif)
            each(back: 0.99, ahead: 1.0) { i, d in
                let flip = max(0, -d)
                let page = Pose(x: -flip * 1.9, sx: max(0.02, cos(flip * .pi / 2)), shear: -flip * 0.35, opacity: d > 0 ? 1 : min(1, (1 - flip) * 4))
                panel(page, 4.4, 2.9, radius: 0.05, sheet.blend(with: .black, by: flip * 0.25))
                for row in 0..<7 where row != 3 {
                    var line = page
                    line.y = (Double(row) - 3) * 0.36
                    line.opacity *= 0.16
                    panel(line, 2.6 + 1.1 * hashD(i * 9 + row), 0.09, radius: 0.04, ink)
                }
                let p = min(1, max(0, Stage.smooth(age(i) / 0.35)))
                let w = min(3.8, measure(words[i], face) * 0.92)
                var mark = page
                mark.x -= w * (1 - p) / 2 * page.sx
                panel(mark, (w + 0.24) * p, 0.70, radius: 0.04, marker)
                var word = page
                word.scale = 0.92
                draw(words[i], face, ink, word, limit: 3.8)
            }
        case .clippings:
            let body = Face(weight: .bold, design: .serif)
            let spots = flow(words, body, scale: 0.72, width: min(5.6, halfWidth * 1.7), row: 0.98)
            let cx = along(spots.map(\.x), cam) * 0.42, cy = along(spots.map(\.y), cam) * 0.7
            var world = self
            world.context.translateBy(x: size.width / 2, y: size.height / 2)
            world.context.rotate(by: .radians(-0.045 + sin(time * 0.5) * 0.008))
            world.context.scaleBy(x: 1.08, y: 1.08)
            world.context.translateBy(x: -size.width / 2 - cx * unit, y: -size.height / 2 - cy * unit)
            let rows = (spots.map(\.y).max() ?? 0) - (spots.map(\.y).min() ?? 0)
            let pw = min(6.6, halfWidth * 1.95), ph = rows + 2.7
            world.panel(Pose(x: 0.06, y: 0.12, opacity: 0.45, blur: 14), pw, ph, radius: 0.03, .black)
            world.panel(Pose(), pw, ph, radius: 0.03, sheet)
            for edge in [-1.0, 1.0] {
                for k in 0..<3 {
                    world.panel(Pose(y: edge * (rows / 2 + 0.72 + Double(k) * 0.20), opacity: 0.15, blur: 1.2),
                                pw * (0.72 + 0.18 * hashD(k + Int(edge) + 5)), 0.08, radius: 0.03, ink)
                }
            }
            for i in words.indices {
                let p = Stage.smooth(age(i) / 0.30), n = near(Double(i) - cam)
                world.panel(Pose(x: spots[i].x - spots[i].w * (1 - p) / 2, y: spots[i].y + 0.02, turn: 0.012,
                                 opacity: lerp(0.30, 1, n)), (spots[i].w + 0.16) * p, 0.78, radius: 0.05, marker)
                world.draw(words[i], body, ink, Pose(x: spots[i].x, y: spots[i].y, scale: 0.72 * (1 + 0.05 * n), opacity: lerp(0.45, 1, p)), limit: 99)
            }
        case .silverType:
            let face = Face(weight: .black, design: .serif, width: .condensed)
            each(back: 0.98) { i, d in
                let p = Stage.smooth(age(i) / 0.28), leave = max(0, -d)
                let text = resolve(words[i].uppercased(), face, .white)
                let w = text.measure(in: CGSize(width: 65_536, height: 65_536)).width
                let shine = (time * 0.42 + Double(i) * 0.3).truncatingRemainder(dividingBy: 1) * 2.4 - 0.7
                func stop(_ v: Double) -> Double { min(1, max(0, v)) }
                let metal = Color(hex: 0x9AA3B4)
                let gradient = Gradient(stops: [.init(color: metal, location: 0), .init(color: metal, location: stop(shine - 0.22)),
                                                .init(color: .white, location: stop(shine)), .init(color: metal, location: stop(shine + 0.22)),
                                                .init(color: metal.blend(with: soft, by: 0.4), location: 1)])
                let sheen = GraphicsContext.Shading.linearGradient(gradient, startPoint: CGPoint(x: -w / 2, y: -unit * 0.3), endPoint: CGPoint(x: w / 2, y: unit * 0.3))
                let fit = min(1.75, size.width * 0.84 / max(1, w))
                let pose = Pose(x: leave * -0.9 + (1 - p) * 0.7, scale: fit, sx: lerp(1.25, 1, p) + min(0.06, max(0, age(i)) * 0.02),
                                opacity: p * (1 - leave), blur: (1 - p) * 9 + leave * 9)
                var glow = pose
                glow.blur += 14; glow.opacity *= 0.5
                draw(words[i].uppercased(), face, soft, glow, limit: 99)
                posed(pose).drawLayer { type in
                    type.draw(text, at: .zero)
                    type.blendMode = .sourceAtop
                    type.fill(Path(CGRect(x: -w, y: -unit, width: w * 2, height: unit * 2)), with: sheen)
                }
            }
        case .highlighter:
            let face = Face(weight: .semibold, design: .serif)
            let row = 0.86
            let scroll = Double(index) - 1 + Stage.smooth((time - lines[index].time + 0.12) / 0.5)
            let pw = min(8.4, halfWidth * 1.96), ph = size.height / unit * 0.94
            let longest = Double(lines.map(\.text.count).max() ?? 30)
            let common = min(0.58, max(0.34, (pw - 0.9) / (longest * 0.55)))
            panel(Pose(), pw, ph, radius: 0.06, sheet)
            var page = self
            page.context.clip(to: Path(roundedRect: CGRect(x: size.width / 2 - pw * unit / 2, y: size.height / 2 - ph * unit / 2,
                                                          width: pw * unit, height: ph * unit), cornerRadius: 0.06 * unit))
            for l in max(0, index - 4)...min(lines.count - 1, index + 4) {
                let line = lines[l], y = (Double(l) - scroll) * row
                guard !line.words.isEmpty, abs(y) < ph / 2 + 0.6 else { continue }
                let natural = measure(line.words.joined(separator: " "), face)
                let scale = min(common, (pw - 0.9) / natural)
                let left = -pw / 2 + 0.45
                let focus = max(0, 1 - abs(Double(l) - scroll))
                if l == index || l == index - 1 {
                    let part = min(1, LyricsClock.wordProgress(line, time) / Double(line.words.count))
                    let head = line.words.prefix(Int(part * Double(line.words.count))).joined(separator: " ")
                    let k = Int(part * Double(line.words.count))
                    let frac = part * Double(line.words.count) - Double(k)
                    let done = head.isEmpty ? 0 : measure(head + " ", face) * scale
                    let next = k < line.words.count ? measure(line.words[k], face) * scale * frac : 0
                    let w = min(natural * scale, done + next) + 0.1
                    page.panel(Pose(x: left + w / 2 - 0.05, y: y + 0.02, turn: 0.004, opacity: 0.95 * focus), w, 0.64, radius: 0.07, marker)
                }
                page.draw(line.words.joined(separator: " "), face, ink,
                          Pose(x: left + natural * scale / 2, y: y, scale: scale, opacity: lerp(0.34, 1, focus)), limit: 99)
            }
        default: break
        }
    }

    private func scenes(_ style: LyricsStyle) {
        let ink = Color(hex: 0x15131F)
        switch style {
        case .portal:
            each { i, d in
                let p = Stage.spring(age(i), speed: 11, damping: 0.52), far = max(0, -d), n = near(d)
                let scale = lerp(0.5, 1, n)
                let w = min(halfWidth * 1.5, measure(words[i], Face(weight: .black)))
                let at = Pose(y: d * 1.18, scale: scale, sx: lerp(0.45, 1, p), turn: (1 - p) * -0.35, opacity: (d > 0 ? min(1, p * 1.8) : 1.05 + d * 0.32))
                for k in [2.0, 1.0] where n > 0.1 {
                    var ghost = at
                    ghost.turn += (1 - min(1, p)) * 0.3 * k + 0.02 * k * sin(time * 1.1 + k)
                    ghost.opacity *= n * 0.5 / k
                    panel(ghost, w + 0.95 + 0.22 * k, 1.28 + 0.16 * k, radius: lerp(0.12, 0.72, min(1, p)), accent, stroke: 1.6)
                }
                panel(at, w + 0.95, 1.28, radius: lerp(0.08, 0.64, min(1, p)), far > 0.5 ? soft.opacity(0.35) : bright)
                draw(words[i], Face(weight: .black), far > 0.5 ? .white : ink, at, limit: w * scale)
                var badge = at
                badge.x = -(w / 2 + 0.82) * scale
                badge.scale *= 0.42 * p; badge.sx = 1; badge.turn = (1 - p) * -2
                icon(words[i], badge, accent, fallback: "arrow.up.right.circle.fill")
            }
        case .storyboard:
            let face = Face(weight: .semibold)
            let scroll = Stage.smooth((time - lines[index].time + 0.10) / 0.45)
            let w = min(7.6, halfWidth * 1.7)
            for back in (0...4).reversed() where index - back >= 0 {
                let line = lines[index - back]
                guard !line.words.isEmpty else { continue }
                let mine = (index - back) % 2 == 0
                let y = 1.45 - (Double(back) - 1 + scroll) * 1.12
                let text: String
                if back == 0 {
                    let at = LyricsClock.wordProgress(line, time + 0.07)
                    let k = min(line.words.count - 1, Int(at))
                    let count = Int((Double(line.words[k].count) * min(1, (at - Double(k)) * 1.7)).rounded(.up))
                    text = (line.words.prefix(k) + [String(line.words[k].prefix(count))]).joined(separator: " ")
                } else { text = line.words.joined(separator: " ") }
                let natural = measure(text, face)
                let scale = min(0.52, (w - 1.0) / max(0.1, measure(line.words.joined(separator: " "), face)))
                let bw = natural * scale + 0.62
                let x = (mine ? 1 : -1) * (w / 2 - bw / 2)
                let p = back == 0 ? Stage.spring(time - line.time + 0.1, speed: 12, damping: 0.6) : 1
                let fade = max(0, 1.12 - max(0, Double(back) - 1 + scroll) * 0.27)
                let pose = Pose(x: x, y: y, scale: lerp(0.7, 1, p), opacity: min(1, p * 1.4) * fade)
                panel(pose, bw, 0.92, radius: 0.40, mine ? accent : Color.white.opacity(0.92))
                draw(text, face, ink, Pose(x: x, y: y, scale: scale * lerp(0.7, 1, p), opacity: pose.opacity), limit: 99)
                if back == 0 {
                    let on = sin(time * 9) > -0.3 ? 1.0 : 0
                    panel(Pose(x: x + bw / 2 - 0.22, y: y, opacity: on * p), 0.045, 0.50, radius: 0.02, ink)
                }
            }
        case .script:
            let face = Face(weight: .semibold, design: .monospaced)
            let w = min(8.4, halfWidth * 1.9), h = min(4.3, size.height / unit * 0.92)
            panel(Pose(x: 0, y: 0.12, opacity: 0.45, blur: 18), w, h, radius: 0.18, .black)
            panel(Pose(), w, h, radius: 0.18, Color(hex: 0x12141C).opacity(0.94))
            for (k, color) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
                dot(-w / 2 + 0.3 + Double(k) * 0.22, -h / 2 + 0.28, 0.065 * unit, Color(hex: UInt32(color)))
            }
            let longest = Double(lines.map(\.text.count).max() ?? 30)
            let common = min(0.40, max(0.26, (w - 1.5) / ((longest + 3) * 0.62)))
            let scroll = Stage.smooth((time - lines[index].time + 0.10) / 0.4)
            var page = self
            page.context.clip(to: Path(CGRect(x: 0, y: size.height / 2 - (h / 2 - 0.5) * unit, width: size.width, height: (h - 0.6) * unit)))
            for back in 0...5 where index - back >= 0 {
                let line = lines[index - back]
                guard !line.words.isEmpty else { continue }
                let y = h / 2 - 0.62 - (Double(back) - 1 + scroll) * 0.66
                let left = -w / 2 + 0.95
                var text = line.words.joined(separator: " ")
                let full = measure((back == 0 ? "" : "// ") + text, face)
                let scale = min(common, (w - 1.5) / full)
                if back == 0 {
                    let at = LyricsClock.wordProgress(line, time + 0.07)
                    let k = min(line.words.count - 1, Int(at))
                    let count = Int((Double(line.words[k].count) * min(1, (at - Double(k)) * 1.8)).rounded(.up))
                    text = (line.words.prefix(k) + [String(line.words[k].prefix(count))]).joined(separator: " ")
                } else { text = "// " + text }
                let tw = measure(text, face) * scale
                page.draw("\(index - back + 1)", face, .white.opacity(0.28), Pose(x: -w / 2 + 0.46, y: y, scale: 0.28))
                page.draw(text, face, back == 0 ? bright : soft, Pose(x: left + tw / 2, y: y, scale: scale, opacity: back == 0 ? 1 : 0.55), limit: 99)
                if back == 0 {
                    page.panel(Pose(x: left + tw + 0.16, y: y, opacity: sin(time * 8) > -0.2 ? 1 : 0.15), 0.20, 0.44, radius: 0.02, accent)
                }
            }
        case .cutscene:
            let groups = stride(from: 0, to: words.count, by: 3).map { Array($0..<min($0 + 3, words.count)) }
            for (g, items) in groups.enumerated() {
                let open = Stage.smooth(age(items[0]) / 0.22)
                let close = g + 1 < groups.count ? Stage.smooth(age(groups[g + 1][0]) / 0.22) : 0
                guard open > 0, close < 1 else { continue }
                let dark = (g + index) % 2 == 0
                let live = max(0, age(items[0]))
                let side = g % 2 == 0 ? 1.0 : -1.0
                let w = min(6.8, halfWidth * 1.8), h = min(3.3, size.height / unit * 0.86)
                var shot = self
                let zoom = 1 + min(0.10, live * 0.022) + (1 - open) * 0.14
                shot.context.translateBy(x: size.width / 2 + side * (1 - open) * unit * 1.4, y: size.height / 2)
                shot.context.scaleBy(x: zoom, y: zoom)
                shot.context.rotate(by: .radians(side * 0.012 * live.truncatingRemainder(dividingBy: 6)))
                shot.context.translateBy(x: -size.width / 2, y: -size.height / 2)
                shot.context.opacity *= open * (1 - close)
                shot.panel(Pose(), w, h, radius: 0.10, dark ? Color(hex: 0x101018) : Color(hex: 0xEDEBF0))
                let list = items.map { words[$0] }
                var scale = 0.98
                var spots = shot.flow(list, Face(weight: .black), scale: scale, width: w - 0.8, row: 1.02)
                let rows = Double(Set(spots.map(\.y)).count)
                if rows * 1.02 > h - 0.72 {
                    scale *= (h - 0.72) / (rows * 1.02)
                    spots = shot.flow(list, Face(weight: .black), scale: scale, width: (w - 0.8) * scale / 0.98, row: 1.02 * scale / 0.98)
                }
                for (k, i) in items.enumerated() {
                    let p = pop(i, damping: 0.6), n = near(Double(i) - cam)
                    shot.panel(Pose(x: spots[k].x - spots[k].w * (1 - min(1, p)) / 2, y: spots[k].y, opacity: 0.55 * n), (spots[k].w + 0.14) * min(1, p), 0.96 * scale, radius: 0.03, accent)
                    shot.draw(words[i], Face(weight: .black), dark ? bright : ink,
                              Pose(x: spots[k].x, y: spots[k].y + (1 - p) * 0.3, scale: scale, opacity: min(1, p * 1.6)), limit: w - 0.5)
                }
                for edge in [-1.0, 1.0] { shot.panel(Pose(y: edge * (h / 2 - 0.13)), w, 0.26, radius: 0.0, .black.opacity(dark ? 0.6 : 0.85)) }
            }
        default: break
        }
    }

    private func lights(_ style: LyricsStyle) {
        let hot = theme.color(1)
        switch style {
        case .neon:
            each(back: 0.98) { i, d in
                let a = age(i), leave = max(0, -d)
                let flicker = a < 0.05 ? 0.2 : (a < 0.09 ? 0.9 : (a < 0.14 ? 0.3 : 0.94 + 0.06 * sin(time * 31)))
                let face = Face(weight: .semibold, design: .rounded)
                let w = min(halfWidth * 1.5, measure(words[i], face))
                let power = flicker * pow(1 - leave, 3)
                let tube = Path(roundedRect: rect(w + 0.8, 1.6), cornerRadius: 0.34 * unit).trimmedPath(from: 0, to: 0.05 + 0.95 * Stage.smooth(a / 0.5))
                let layer = posed(Pose(y: -leave * 1.2))
                for (width, alpha) in [(14.0, 0.12), (7.0, 0.22), (2.6, 1.0)] {
                    layer.stroke(tube, with: .color(theme.color(2).blend(with: .white, by: width < 3 ? 0.5 : 0).opacity(alpha * power)),
                                 style: StrokeStyle(lineWidth: width, lineCap: .round))
                }
                draw(words[i], face, hot, Pose(y: -leave * 1.2, opacity: 0.8 * power, blur: 20), limit: w)
                draw(words[i], face, hot, Pose(y: -leave * 1.2, opacity: 0.9 * power, blur: 6), limit: w)
                draw(words[i], face, .white.blend(with: hot, by: 0.10), Pose(y: -leave * 1.2, opacity: power), limit: w)
            }
        case .liquid:
            each { i, d in
                let n = near(d), face = Face(weight: .black)
                let next = i + 1 < starts.count ? starts[i + 1] : lines[index].end
                let fill = Stage.smooth(age(i) / max(0.25, (next - starts[i]) * 0.85))
                let pose = Pose(y: d * 1.05, scale: lerp(0.45, 1.25, n) * min(1, halfWidth * 1.45 / measure(words[i], face)), opacity: d > 0 ? n : 1 + d * 0.32)
                draw(words[i], face, .white.opacity(0.26), pose)
                let w = measure(words[i], face) * unit * 1.1
                var surface = Path()
                surface.move(to: CGPoint(x: -w / 2, y: unit))
                for k in 0...48 {
                    let x = Double(k) / 48
                    let wave = (sin(x * 10 + time * 5) * 0.050 + sin(x * 21 - time * 3.4) * 0.022) * (fill < 1 ? 1 : 0)
                    surface.addLine(to: CGPoint(x: -w / 2 + w * x, y: unit * (0.44 - 0.98 * fill + wave)))
                }
                surface.addLine(to: CGPoint(x: w / 2, y: unit))
                surface.closeSubpath()
                var layer = posed(pose)
                layer.clip(to: surface)
                layer.draw(resolve(words[i], face, d < -0.4 ? soft : bright), at: .zero)
            }
        case .dust:
            each(back: 0.98) { i, d in
                let face = Face(weight: .black)
                let gather = Stage.smooth(age(i) / 0.42), leave = Stage.smooth(-d)
                let w = min(halfWidth * 1.7, measure(words[i], face) * 1.12)
                let spread = (1 - gather) + leave * 0.8
                for k in 0..<(isPreview ? 45 : 120) {
                    let seed = i * 311 + k * 7
                    let a = hashD(seed + 2) * 2 * .pi + spread * 1.8
                    let far = (0.4 + 2.6 * hashD(seed + 3)) * spread
                    dot((hashD(seed) - 0.5) * w + cos(a) * far, (hashD(seed + 1) - 0.5) * 0.7 + sin(a) * far * 0.7 - leave * 0.4,
                        0.8 + 1.9 * hashD(seed + 4), (k % 3 == 0 ? hot : bright).opacity(min(1, age(i) * 8) * (1 - leave) * min(0.95, spread * 1.6)))
                }
                draw(words[i], face, bright, Pose(scale: 1.12, opacity: Stage.smooth(age(i) / 0.40 - 0.25) * (1 - leave),
                                                  blur: (1 - gather) * 8 + leave * 8))
            }
        case .ripple:
            for ring in 0..<4 {
                let grow = (time * 0.33 + Double(ring) / 4).truncatingRemainder(dividingBy: 1)
                let rx = 0.4 + 3.2 * grow
                context.stroke(Path(ellipseIn: CGRect(origin: place(-rx, 0.78 - rx * 0.22), size: CGSize(width: rx * 2 * unit, height: rx * 0.44 * unit))),
                               with: .color(soft.opacity(0.55 * (1 - grow) * min(1, grow * 6))), lineWidth: 1.8)
            }
            each { i, d in
                let n = near(d)
                letters(words[i], Face(weight: .black, design: .rounded), d < -0.4 ? soft : bright,
                        base: Pose(y: d * 0.92, scale: lerp(0.42, 1.15, n), opacity: d > 0 ? 1 : 1 + d * 0.32)) { k, _, _ in
                    let p = pop(i, delay: Double(k) * 0.03, damping: 0.5)
                    let swing = time * 3.0 - Double(k) * 0.6
                    return Pose(y: sin(swing) * 0.10 * n + (1 - p) * 0.6, turn: cos(swing) * 0.09 * n, opacity: min(1, p * 1.5))
                }
            }
        case .spotlight:
            let face = Face(weight: .black)
            let spots = flow(words, face, scale: 0.86, width: halfWidth * 1.7, row: 1.05)
            let bx = along(spots.map(\.x), cam), by = along(spots.map(\.y), cam), half = along(spots.map(\.w), cam) / 2 + 0.34
            let lamp = CGPoint(x: size.width / 2 + sin(time * 0.4) * unit * 0.4, y: -unit * 0.2)
            var cone = Path()
            cone.move(to: CGPoint(x: lamp.x - unit * 0.12, y: lamp.y))
            cone.addLine(to: CGPoint(x: lamp.x + unit * 0.12, y: lamp.y))
            cone.addLine(to: place(bx + half, by + 0.55))
            cone.addLine(to: place(bx - half, by + 0.55))
            cone.closeSubpath()
            var beam = context
            beam.addFilter(.blur(radius: 5))
            beam.fill(cone, with: .linearGradient(Gradient(colors: [soft.opacity(0.50), soft.opacity(0.12)]), startPoint: lamp, endPoint: place(bx, by + 0.55)))
            beam.fill(Path(ellipseIn: CGRect(origin: place(bx - half, by + 0.42), size: CGSize(width: half * 2 * unit, height: 0.26 * unit))),
                      with: .color(hot.opacity(0.5)))
            for i in words.indices {
                let n = near(Double(i) - cam)
                draw(words[i], face, .white, Pose(x: spots[i].x, y: spots[i].y, scale: 0.86 * (1 + 0.05 * n),
                                                  opacity: lerp(Double(i) < cam ? 0.42 : 0.16, 1, n)), limit: 99)
            }
        case .gravity:
            each(ahead: 1.0) { i, d in
                let p = Stage.spring(age(i), speed: 12, damping: 0.42)
                let far = max(0, -d)
                let hit = exp(-pow((age(i) - 0.16) * 14, 2)) * 0.22
                draw(words[i], Face(weight: .black), far > 0.4 ? soft : bright,
                     Pose(x: (hashD(i * 41 + index) - 0.5) * 0.6, y: far * 0.84 - min(1, max(-0.2, 1 - p)) * 3.0 - 0.35, scale: lerp(1.12, 0.66, min(1, far)),
                          sx: 1 + hit, sy: 1 - hit, turn: (hashD(i * 19 + 3) - 0.5) * 0.20, opacity: min(1, age(i) * 10) * (1.05 - far * 0.32)))
            }
        default: break
        }
    }

    private func appleCard() {
        let side = min(size.height * 0.46, size.width * 0.26)
        let cover = CGRect(x: size.width * 0.08, y: size.height / 2 - side / 2, width: side, height: side)
        context.fill(Path(roundedRect: cover, cornerRadius: side * 0.08),
                     with: .linearGradient(Gradient(colors: [theme.color(0), theme.color(1), theme.color(2)]),
                                           startPoint: cover.origin, endPoint: CGPoint(x: cover.maxX, y: cover.maxY)))
        let x = cover.maxX + size.width * 0.05, font = max(11, size.width * 0.045)
        let scroll = Double(index) - 1 + Stage.smooth((time - lines[index].time + 0.1) / 0.55)
        var column = context
        column.clip(to: Path(CGRect(x: x, y: size.height * 0.12, width: size.width * 0.94 - x, height: size.height * 0.76)))
        for l in max(0, index - 2)...min(lines.count - 1, index + 3) where !lines[l].words.isEmpty {
            let at = LyricsClock.wordProgress(lines[l], time)
            var text = Text("")
            for (i, word) in lines[l].words.enumerated() {
                let fill = l == index ? min(1, max(0, (at - Double(i)) * 1.6)) : 0
                text = text + Text(i == 0 ? word : " " + word).foregroundColor(.white.opacity(0.36 + 0.64 * fill))
            }
            let item = column.resolve(text.font(.system(size: font, weight: .bold)))
            let w = item.measure(in: CGSize(width: 65_536, height: 65_536)).width
            var row = column
            row.translateBy(x: x, y: size.height * 0.42 + (Double(l) - scroll) * font * 1.75)
            let fit = min(1, (size.width * 0.93 - x) / w)
            row.scaleBy(x: fit, y: fit)
            row.draw(item, at: .zero, anchor: .leading)
        }
    }
}
