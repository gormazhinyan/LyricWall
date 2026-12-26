import SwiftUI
import AppKit

enum TextKit {
    static let fire: [Color] = [Color(hex: 0xFFF3A0), Color(hex: 0xFF9A1F), Color(hex: 0xFF2D2D)]
    static let styleMap: [Int] = [0, 1, 2, 4, 5]

    static func styleFor(_ li: Int, _ wi: Int, chorus: Bool) -> Int {
        if chorus { return 3 }
        return styleMap[abs(li * 7 + wi * 3) % styleMap.count]
    }

    static func font(_ size: CGFloat) -> Font {
        .system(size: size, weight: .black)
    }

    static var fireGradient: LinearGradient {
        LinearGradient(colors: fire, startPoint: .top, endPoint: .bottom)
    }
}

extension WordAnim {
    var wholeLine: WordAnim {
        switch self {
        case .typewriter: return .blur
        case .wave: return .rise
        case .scatter: return .zoom
        case .cascade: return .flip
        case .rain: return .drop
        case .shrink: return .slam
        case .vortex: return .spin
        case .breeze: return .soft
        case .bounce: return .drop
        default: return self
        }
    }
}

struct Jitter: ViewModifier {
    static let dx: [CGFloat] = [0, 2, -2, 1]
    static let dy: [CGFloat] = [0, -1, 1, 2]

    func body(content: Content) -> some View {
        content.phaseAnimator([0, 1, 2, 3]) { c, ph in
            c.offset(x: Jitter.dx[ph], y: Jitter.dy[ph])
                .scaleEffect(ph % 2 == 0 ? 1.0 : 1.03)
        } animation: { _ in
            .easeInOut(duration: 0.09)
        }
    }
}

struct StyledWord: View {
    let text: String
    let style: Int
    let size: CGFloat
    let theme: Theme
    var letters: WordAnim? = nil
    var stagger: Double? = nil
    var lineLimit: Int = 1

    var body: some View {
        decorated(core)
    }

    @ViewBuilder
    private var core: some View {
        if let k = letters {
            LetterRow(text: text.lowercased(), kind: k, size: size, stagger: stagger)
        } else {
            Text(text.lowercased())
                .font(TextKit.font(size))
                .fontWidth(.expanded)
                .lineLimit(lineLimit)
                .minimumScaleFactor(0.25)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private func decorated<V: View>(_ v: V) -> some View {
        switch style {
        case 0:
            v.foregroundStyle(theme.color(3))
                .padding(.horizontal, size * 0.18)
                .padding(.vertical, size * 0.04)
                .background(theme.color(1))
                .rotationEffect(.degrees(-3))
        case 1:
            v.foregroundStyle(theme.color(1))
                .shadow(color: theme.color(1).opacity(0.7), radius: 28)
        case 3:
            v.foregroundStyle(TextKit.fireGradient)
                .shadow(color: Color(hex: 0xFF8A00).opacity(0.9), radius: 22)
                .shadow(color: Color(hex: 0xFF2D2D).opacity(0.6), radius: 50)
                .modifier(Jitter())
        case 4:
            v.foregroundStyle(LinearGradient(colors: [theme.color(0), theme.color(1), theme.color(2)],
                                             startPoint: .leading, endPoint: .trailing))
                .shadow(color: theme.color(1).opacity(0.6), radius: 20)
        case 5:
            v.foregroundStyle(Color.white)
                .padding(.horizontal, size * 0.16)
                .padding(.vertical, size * 0.04)
                .background(Color.black.opacity(0.85))
                .overlay(Rectangle().stroke(theme.color(1), lineWidth: max(2, size * 0.03)))
                .rotationEffect(.degrees(1.5))
        default:
            v.foregroundStyle(Color.white)
                .shadow(color: theme.color(2).opacity(0.9), radius: 22)
                .rotationEffect(.degrees(2))
        }
    }
}

struct FXParams {
    var sx: Double = 1
    var sy: Double = 1
    var rx: Double = 0
    var ry: Double = 0
    var rz: Double = 0
    var dx: Double = 0
    var dy: Double = 0
    var blur: Double = 0
    var fade: Double = 1
    var anchor: UnitPoint = .center

    static func scale(_ s: Double) -> FXParams {
        var p = FXParams()
        p.sx = s
        p.sy = s
        return p
    }

    static func word(_ k: WordAnim, out: Bool) -> FXParams {
        var p = FXParams()
        if !out {
            switch k {
            case .pop: p = .scale(0.3)
            case .slam: p = .scale(4); p.blur = 10
            case .flip: p.rx = -90
            case .drop: p.dy = -500; p.rz = -12; p.fade = 0.5
            case .swing: p.ry = 80; p.anchor = .leading
            case .zoom: p = .scale(0.15)
            case .spin: p = .scale(0.4); p.rz = -360
            case .blur: p = .scale(1.15); p.blur = 30
            case .rise: p.dy = 160; p.blur = 4
            case .slideL: p.dx = -900; p.ry = 30
            case .slideR: p.dx = 900; p.ry = -30
            case .squash: p.sx = 1.8; p.sy = 0.1
            case .stamp: p = .scale(2.6); p.rz = -20
            case .tumble: p = .scale(0.5); p.rz = 180; p.dy = -200
            case .glitch: p.dx = 40; p.sx = 1.3; p.sy = 0.6
            case .soft: p = .scale(0.92); p.dy = 26; p.blur = 9
            case .ribbon: p.sx = 0.02; p.anchor = .leading
            case .typewriter, .wave, .scatter, .cascade, .rain, .shrink, .vortex, .breeze, .bounce, .random: p.fade = 0
            }
        } else {
            switch k {
            case .zoom, .slam: p = .scale(3.5); p.blur = 12
            case .drop, .rain: p.dy = 300; p.blur = 3
            case .flip, .cascade: p.rx = 90
            case .slideL: p.dx = 900
            case .slideR: p.dx = -900
            case .spin: p = .scale(0.5); p.rz = 180
            case .rise, .wave: p.dy = -160
            case .tumble: p.dy = 400; p.rz = 90
            case .glitch: p.dx = -40; p.sy = 0.2
            case .stamp: p = .scale(0.6)
            case .squash: p.sx = 0.2; p.sy = 1.5
            case .scatter: p = .scale(1.6); p.blur = 14
            case .soft, .breeze: p = .scale(0.96); p.dy = -22; p.blur = 8
            case .ribbon: p.sx = 0.02
            case .vortex: p = .scale(0.3); p.rz = 160
            default: p = .scale(0.85); p.blur = 6
            }
        }
        return p
    }

    static func letter(_ k: WordAnim, seed: Int) -> FXParams {
        var p = FXParams()
        switch k {
        case .typewriter: p = .scale(0.6)
        case .wave: p.dy = 40
        case .scatter:
            p.dx = (hashD(seed) * 2 - 1) * 300
            p.dy = (hashD(seed + 99) * 2 - 1) * 220
            p.rz = (hashD(seed + 7) * 2 - 1) * 180
            p.blur = 6
        case .cascade: p.rx = -90; p.anchor = .top
        case .rain: p.dy = -300
        case .shrink: p = .scale(3); p.blur = 8
        case .vortex:
            p = .scale(0.3)
            p.dx = cos(Double(seed) * 0.9) * 170
            p.dy = sin(Double(seed) * 0.9) * 170
            p.rz = 240
        case .breeze: p.dx = -70; p.dy = (hashD(seed) - 0.5) * 50; p.blur = 7
        case .bounce: p.dy = -150; p.sy = 1.25
        default: p = .scale(0.5)
        }
        return p
    }
}

struct FXModifier: ViewModifier {
    let p: FXParams
    let a: Double

    func body(content: Content) -> some View {
        let sx: CGFloat = CGFloat(1 + (p.sx - 1) * a)
        let sy: CGFloat = CGFloat(1 + (p.sy - 1) * a)
        return content
            .scaleEffect(x: sx, y: sy)
            .rotation3DEffect(.degrees(p.rx * a), axis: (x: 1, y: 0, z: 0), anchor: p.anchor, perspective: 0.6)
            .rotation3DEffect(.degrees(p.ry * a), axis: (x: 0, y: 1, z: 0), anchor: p.anchor, perspective: 0.5)
            .rotationEffect(.degrees(p.rz * a))
            .offset(x: CGFloat(p.dx * a), y: CGFloat(p.dy * a))
            .blur(radius: CGFloat(p.blur * a))
            .opacity(1 - p.fade * a)
    }
}

extension AnyTransition {
    static func wordFX(_ k: WordAnim) -> AnyTransition {
        let pin = FXParams.word(k, out: false)
        let pout = FXParams.word(k, out: true)
        return .asymmetric(
            insertion: .modifier(active: FXModifier(p: pin, a: 1), identity: FXModifier(p: pin, a: 0)),
            removal: .modifier(active: FXModifier(p: pout, a: 1), identity: FXModifier(p: pout, a: 0)))
    }
}

struct LetterRow: View {
    let text: String
    let kind: WordAnim
    let size: CGFloat
    var stagger: Double? = nil
    var startIndex: Int = 0
    @State private var shown = false

    static func delay(_ k: WordAnim, _ i: Int, _ st: Double, _ count: Int) -> Double {
        if k == .rain { return hashD(i * 13 + 1) * st * Double(count) }
        return Double(i) * st
    }

    var body: some View {
        let chars: [String] = text.map { String($0) }
        let st: Double = stagger ?? min(kind.stagger, 0.6 / Double(max(1, chars.count)))
        let anim: Animation = kind.spring
        HStack(spacing: 0) {
            ForEach(chars.indices, id: \.self) { i in
                Text(chars[i])
                    .font(TextKit.font(size))
                    .fontWidth(.expanded)
                    .modifier(FXModifier(p: FXParams.letter(kind, seed: startIndex + i), a: shown ? 0 : 1))
                    .animation(anim.delay(LetterRow.delay(kind, startIndex + i, st, chars.count)), value: shown)
            }
        }
        .fixedSize()
        .onAppear {
            Task { @MainActor in shown = true }
        }
    }
}

struct GlitchShift: ViewModifier {
    let sign: CGFloat
    static let dx: [CGFloat] = [0, 6, -3, 0, 9, 2]
    static let dy: [CGFloat] = [0, -2, 1, 0, 2, -1]

    func body(content: Content) -> some View {
        content.phaseAnimator([0, 1, 2, 3, 4, 5]) { c, ph in
            c.offset(x: sign * GlitchShift.dx[ph], y: sign * GlitchShift.dy[ph])
        } animation: { _ in
            .linear(duration: 0.07)
        }
    }
}

struct GlitchWrap<C: View>: View {
    let content: C
    var body: some View {
        ZStack {
            content
                .colorMultiply(Color(red: 1, green: 0.15, blue: 0.25))
                .opacity(0.75)
                .modifier(GlitchShift(sign: 1))
            content
                .colorMultiply(Color(red: 0.1, green: 0.95, blue: 1))
                .opacity(0.75)
                .modifier(GlitchShift(sign: -1))
            content
        }
    }
}

struct AnimatedWord: View {
    let text: String
    let style: Int
    let size: CGFloat
    let theme: Theme
    let kind: WordAnim

    var body: some View {
        if kind.isLetter {
            StyledWord(text: text, style: style, size: size, theme: theme, letters: kind)
        } else if kind == .glitch {
            GlitchWrap(content: StyledWord(text: text, style: style, size: size, theme: theme))
        } else {
            StyledWord(text: text, style: style, size: size, theme: theme)
        }
    }
}

struct WordModeView: View {
    @ObservedObject var clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings

    var body: some View {
        let li: Int = clock.line ?? -1
        let key: Int = li * 1000 + clock.word
        let k: WordAnim = settings.animFor(max(li, 0), clock.word)
        ZStack {
            content(li: li, key: key, kind: k)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(k.spring, value: key)
    }

    @ViewBuilder
    private func content(li: Int, key: Int, kind: WordAnim) -> some View {
        if li >= 0 && li < store.lines.count {
            let line: LyricLine = store.lines[li]
            let size: CGFloat = CGFloat(120.0 * settings.fontScale)
            if line.words.isEmpty {
                StyledWord(text: "♪", style: 1, size: size, theme: settings.theme)
                    .id(key)
                    .transition(.wordFX(kind))
            } else {
                let wi: Int = min(clock.word, line.words.count - 1)
                let style: Int = TextKit.styleFor(li, wi, chorus: line.isChorus)
                VStack(spacing: 6) {
                    if wi > 0 {
                        Text(line.words[wi - 1].lowercased())
                            .font(TextKit.font(CGFloat(34.0 * settings.fontScale)))
                            .fontWidth(.expanded)
                            .foregroundStyle(settings.theme.color(1).opacity(0.8))
                            .lineLimit(1)
                    }
                    AnimatedWord(text: line.words[wi], style: style, size: size, theme: settings.theme, kind: kind)
                }
                .id(key)
                .transition(.wordFX(kind))
            }
        }
    }
}

struct FlyModifier: ViewModifier {
    let amount: Double
    let seed: Int

    func body(content: Content) -> some View {
        let angle: Double = Double((seed * 73) % 360) * Double.pi / 180.0
        let dist: Double = 700.0 * amount
        let dx: CGFloat = CGFloat(cos(angle) * dist)
        let dy: CGFloat = CGFloat(sin(angle) * dist)
        let rot: Double = Double((seed * 37) % 60 - 30) * amount
        return content
            .scaleEffect(CGFloat(1.0 + 2.2 * amount))
            .rotationEffect(.degrees(rot))
            .offset(x: dx, y: dy)
            .blur(radius: CGFloat(14.0 * amount))
            .opacity(1.0 - amount)
    }
}

struct LineAwayModifier: ViewModifier {
    let amount: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(CGFloat(1.0 + 0.9 * amount))
            .offset(y: CGFloat(-160.0 * amount))
            .blur(radius: CGFloat(20.0 * amount))
            .opacity(1.0 - amount)
    }
}

extension AnyTransition {
    static func fly(_ seed: Int) -> AnyTransition {
        .modifier(active: FlyModifier(amount: 1, seed: seed), identity: FlyModifier(amount: 0, seed: seed))
    }
    static var lineAway: AnyTransition {
        .modifier(active: LineAwayModifier(amount: 1), identity: LineAwayModifier(amount: 0))
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 18
    var lineSpacing: CGFloat = 6

    private func rows(_ maxWidth: CGFloat, _ subviews: Subviews) -> [[Int]] {
        var result: [[Int]] = [[]]
        var x: CGFloat = 0
        for (i, sv) in subviews.enumerated() {
            let w: CGFloat = sv.sizeThatFits(.unspecified).width
            if x > 0 && x + w > maxWidth {
                result.append([])
                x = 0
            }
            result[result.count - 1].append(i)
            x += w + spacing
        }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW: CGFloat = proposal.width ?? 1400
        var width: CGFloat = 0
        var height: CGFloat = 0
        for row in rows(maxW, subviews) {
            var rw: CGFloat = 0
            var rh: CGFloat = 0
            for i in row {
                let sz = subviews[i].sizeThatFits(.unspecified)
                rw += sz.width + spacing
                rh = max(rh, sz.height)
            }
            width = max(width, rw - spacing)
            height += rh + lineSpacing
        }
        return CGSize(width: min(width, maxW), height: max(0, height - lineSpacing))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y: CGFloat = bounds.minY
        for row in rows(bounds.width, subviews) {
            var rw: CGFloat = 0
            var rh: CGFloat = 0
            for i in row {
                let sz = subviews[i].sizeThatFits(.unspecified)
                rw += sz.width + spacing
                rh = max(rh, sz.height)
            }
            rw -= spacing
            var x: CGFloat = bounds.minX + (bounds.width - rw) / 2
            for i in row {
                let sz = subviews[i].sizeThatFits(.unspecified)
                let pt = CGPoint(x: x, y: y + (rh - sz.height) / 2)
                subviews[i].place(at: pt, proposal: ProposedViewSize(sz))
                x += sz.width + spacing
            }
            y += rh + lineSpacing
        }
    }
}

struct FlyingWord: View {
    let text: String
    let isLast: Bool
    let hot: Bool
    let scale: Double
    let theme: Theme

    var body: some View {
        let size: CGFloat = CGFloat(68.0 * scale)
        let t: Text = Text(text.lowercased()).font(TextKit.font(size)).fontWidth(.expanded)
        if hot {
            t.foregroundStyle(TextKit.fireGradient)
                .shadow(color: Color(hex: 0xFF8A00).opacity(isLast ? 0.9 : 0.5), radius: isLast ? 26 : 12)
                .fixedSize()
        } else {
            let color: Color = isLast ? theme.color(1) : Color.white
            let glow: Color = isLast ? theme.color(1).opacity(0.8) : theme.color(2).opacity(0.5)
            t.foregroundStyle(color)
                .shadow(color: glow, radius: isLast ? 26 : 12)
                .fixedSize()
        }
    }
}

struct FlyingModeView: View {
    @ObservedObject var clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings

    var body: some View {
        let li: Int = clock.line ?? -1
        let key: Int = li * 1000 + clock.word
        ZStack {
            if li >= 0 && li < store.lines.count {
                line(li)
                    .id(li)
                    .transition(.asymmetric(insertion: .fly(li * 13 + 5), removal: .lineAway))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.5, dampingFraction: 0.72), value: key)
    }

    @ViewBuilder
    private func line(_ li: Int) -> some View {
        let l: LyricLine = store.lines[li]
        if l.words.isEmpty {
            FlyingWord(text: "♪", isLast: true, hot: false, scale: settings.fontScale, theme: settings.theme)
        } else {
            let wi: Int = min(clock.word, l.words.count - 1)
            FlowLayout(spacing: CGFloat(20.0 * settings.fontScale), lineSpacing: 4) {
                ForEach(0...wi, id: \.self) { i in
                    FlyingWord(text: l.words[i], isLast: i == wi, hot: l.isChorus,
                               scale: settings.fontScale, theme: settings.theme)
                        .transition(.asymmetric(insertion: .fly(li * 31 + i * 17 + 3), removal: .opacity))
                }
            }
        }
    }
}

struct KaraokeWord: View {
    let text: String
    let fill: Double
    let size: CGFloat
    let theme: Theme
    let hot: Bool

    var body: some View {
        let base: Text = Text(text.lowercased()).font(TextKit.font(size)).fontWidth(.expanded)
        let active: Bool = fill > 0 && fill < 1
        ZStack {
            base.foregroundStyle(Color.white.opacity(0.28))
            filled(base)
                .mask {
                    Rectangle().scaleEffect(x: CGFloat(max(fill, 0.0001)), y: 1, anchor: .leading)
                }
        }
        .fixedSize()
        .scaleEffect(active ? 1.07 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.6), value: active)
    }

    @ViewBuilder
    private func filled(_ t: Text) -> some View {
        if hot {
            t.foregroundStyle(TextKit.fireGradient)
                .shadow(color: Color(hex: 0xFF8A00).opacity(0.8), radius: 16)
        } else {
            t.foregroundStyle(theme.color(1))
                .shadow(color: theme.color(1).opacity(0.8), radius: 16)
        }
    }
}

struct KaraokeLine: View {
    let line: LyricLine
    @ObservedObject var progress: LyricsProgress
    let size: CGFloat
    let theme: Theme

    static func fill(_ p: Double, _ i: Int) -> Double {
        min(1, max(0, p - Double(i)))
    }

    var body: some View {
        let p: Double = progress.value
        FlowLayout(spacing: size * 0.28, lineSpacing: size * 0.12) {
            ForEach(line.words.indices, id: \.self) { i in
                KaraokeWord(text: line.words[i], fill: KaraokeLine.fill(p, i), size: size,
                            theme: theme, hot: line.isChorus)
            }
        }
    }
}

struct KaraokeView: View {
    @ObservedObject var clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings

    var body: some View {
        let li: Int = clock.line ?? -1
        let k: WordAnim = settings.lineAnimFor(max(li, 0)).wholeLine
        let s: Double = settings.fontScale
        VStack(spacing: CGFloat(26.0 * s)) {
            ZStack {
                if li >= 0 && li < store.lines.count && !store.lines[li].words.isEmpty {
                    KaraokeLine(line: store.lines[li], progress: clock.progress,
                                size: CGFloat(64.0 * s), theme: settings.theme)
                        .id(li)
                        .transition(.wordFX(k))
                }
            }
            ZStack {
                if li >= 0 && li + 1 < store.lines.count {
                    Text(store.lines[li + 1].text.lowercased())
                        .font(TextKit.font(CGFloat(30.0 * s)))
                        .fontWidth(.expanded)
                        .foregroundStyle(Color.white.opacity(0.35))
                        .multilineTextAlignment(.center)
                        .id(li + 1)
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(k.spring, value: li)
    }
}

struct SingleWord: View {
    let text: String
    let state: Int
    let size: CGFloat
    let theme: Theme
    let hot: Bool
    let letters: WordAnim?
    let stagger: Double
    let startIndex: Int

    var body: some View {
        core
            .foregroundStyle(color)
            .shadow(color: glow, radius: state == 1 ? 24 : 8)
            .scaleEffect(state == 1 ? 1.1 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: state)
    }

    private var color: AnyShapeStyle {
        if state == 2 { return AnyShapeStyle(Color.white.opacity(0.45)) }
        if hot { return AnyShapeStyle(TextKit.fireGradient) }
        if state == 1 { return AnyShapeStyle(theme.color(1)) }
        return AnyShapeStyle(Color.white)
    }

    private var glow: Color {
        if state == 1 { return (hot ? Color(hex: 0xFF8A00) : theme.color(1)).opacity(0.85) }
        return theme.color(2).opacity(0.35)
    }

    @ViewBuilder
    private var core: some View {
        if let k = letters {
            LetterRow(text: text.lowercased(), kind: k, size: size, stagger: stagger, startIndex: startIndex)
        } else {
            Text(text.lowercased()).font(TextKit.font(size)).fontWidth(.expanded).fixedSize()
        }
    }
}

struct SingleLine: View {
    let line: LyricLine
    let word: Int
    let kind: WordAnim
    let size: CGFloat
    let theme: Theme

    var body: some View {
        let letters: WordAnim? = kind.isLetter ? kind : nil
        let starts: [Int] = SingleLine.letterStarts(line.words)
        let total: Int = max(1, starts.last ?? 1)
        let budget: Double = max(0.3, (line.end - line.time) * 0.5)
        let st: Double = min(kind.stagger, budget / Double(total))
        FlowLayout(spacing: size * 0.3, lineSpacing: size * 0.12) {
            ForEach(line.words.indices, id: \.self) { i in
                SingleWord(text: line.words[i], state: SingleLine.state(i, word), size: size, theme: theme,
                           hot: line.isChorus, letters: letters, stagger: st, startIndex: starts[i])
            }
        }
    }

    static func state(_ i: Int, _ word: Int) -> Int {
        if i < word { return 0 }
        if i == word { return 1 }
        return 2
    }

    static func letterStarts(_ words: [String]) -> [Int] {
        var out: [Int] = []
        var acc = 0
        for w in words {
            out.append(acc)
            acc += w.count
        }
        out.append(acc)
        return out
    }
}

struct SingleLineView: View {
    @ObservedObject var clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings

    var body: some View {
        let li: Int = clock.line ?? -1
        let k: WordAnim = settings.lineAnimFor(max(li, 0))
        ZStack {
            if li >= 0 && li < store.lines.count && !store.lines[li].words.isEmpty {
                SingleLine(line: store.lines[li], word: clock.word, kind: k,
                           size: CGFloat(72.0 * settings.fontScale), theme: settings.theme)
                    .id(li)
                    .transition(.wordFX(k))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(k.spring, value: li)
    }
}

struct StackLine: View {
    let line: LyricLine
    let dist: Int
    let scale: Double
    let theme: Theme

    var body: some View {
        let d: Double = Double(dist)
        let size: CGFloat = CGFloat((dist == 0 ? 70.0 : max(22.0, 40.0 - d * 6.0)) * scale)
        let style: Int = dist == 0 ? (line.isChorus ? 3 : TextKit.styleMap[line.id % TextKit.styleMap.count]) : 2
        StyledWord(text: line.text.isEmpty ? "♪" : line.text, style: style, size: size, theme: theme, lineLimit: 2)
            .opacity(dist == 0 ? 1.0 : max(0.2, 0.7 - d * 0.15))
            .blur(radius: CGFloat(d * 0.6))
    }
}

struct StackView: View {
    @ObservedObject var clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings

    var body: some View {
        let a: Int = clock.anchor ?? -1
        let count: Int = store.lines.count
        let valid: Bool = a >= 0 && a < count
        let lo: Int = max(0, a - 3)
        VStack(spacing: CGFloat(14.0 * settings.fontScale)) {
            if valid {
                ForEach(store.lines[lo...a].reversed()) { l in
                    StackLine(line: l, dist: a - l.id, scale: settings.fontScale, theme: settings.theme)
                        .transition(.asymmetric(insertion: .wordFX(settings.lineAnimFor(l.id).wholeLine),
                                                removal: .opacity.combined(with: .move(edge: .bottom))))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: a)
    }
}

struct CollageItem: View {
    let line: LyricLine
    let dist: Int
    let scale: Double
    let theme: Theme
    let area: CGSize

    var body: some View {
        let d: Double = Double(dist)
        let style: Int = line.isChorus ? 3 : TextKit.styleMap[(line.id * 3) % TextKit.styleMap.count]
        let size: CGFloat = CGFloat(52.0 * scale * (dist == 0 ? 1.15 : 0.8))
        let angle: Double = hashD(line.id * 17) * 16.0 - 8.0
        let x: CGFloat = area.width * CGFloat(0.28 + 0.44 * hashD(line.id * 31 + 5))
        let y: CGFloat = area.height * CGFloat(0.18 + 0.6 * hashD(line.id * 53 + 11))
        StyledWord(text: line.text.isEmpty ? "♪" : line.text, style: style, size: size, theme: theme, lineLimit: 2)
            .frame(maxWidth: area.width * 0.6)
            .rotationEffect(.degrees(angle))
            .opacity(dist == 0 ? 1.0 : max(0.15, 0.75 - d * 0.15))
            .blur(radius: dist == 0 ? 0 : CGFloat(d * 0.8))
            .position(x: x, y: y)
    }
}

struct CollageView: View {
    @ObservedObject var clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings

    var body: some View {
        let a: Int = clock.anchor ?? -1
        let valid: Bool = a >= 0 && a < store.lines.count
        let lo: Int = max(0, a - 4)
        GeometryReader { geo in
            ZStack {
                if valid {
                    ForEach(store.lines[lo...a]) { l in
                        CollageItem(line: l, dist: a - l.id, scale: settings.fontScale,
                                    theme: settings.theme, area: geo.size)
                            .zIndex(Double(l.id))
                            .transition(.wordFX(settings.lineAnimFor(l.id).wholeLine))
                    }
                }
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: a)
    }
}

struct LyricLineView: View {
    let text: String
    let distance: Int
    let scale: Double
    let glow: Color
    let hot: Bool

    var body: some View {
        let isCurrent: Bool = distance == 0
        let far: Double = Double(abs(distance))
        let size: CGFloat = CGFloat((isCurrent ? 54.0 : 30.0) * scale)
        let alpha: Double = isCurrent ? 1.0 : max(0.15, 0.5 - 0.12 * far)
        let blur: CGFloat = isCurrent ? 0 : CGFloat(far * 1.5)
        let glowColor: Color = isCurrent ? (hot ? Color(hex: 0xFF8A00) : glow).opacity(0.9) : Color.clear
        let weight: Font.Weight = isCurrent ? .heavy : .semibold
        let style: AnyShapeStyle = isCurrent && hot ? AnyShapeStyle(TextKit.fireGradient) : AnyShapeStyle(Color.white.opacity(alpha))
        return Text(text.isEmpty ? "♪" : text)
            .font(.system(size: size, weight: weight, design: .rounded))
            .foregroundStyle(style)
            .blur(radius: blur)
            .shadow(color: glowColor, radius: 24)
            .scaleEffect(isCurrent ? 1.0 : 0.94)
            .multilineTextAlignment(.center)
    }
}

struct LineModeView: View {
    @ObservedObject var clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings

    var body: some View {
        let cur: Int = clock.anchor ?? -1
        let count: Int = store.lines.count
        let lo: Int = max(0, min(cur - 2, count - 1))
        let hi: Int = max(lo, min(count - 1, cur + 2))
        let glow: Color = settings.theme.color(1)
        let spacing: CGFloat = CGFloat(18.0 * settings.fontScale)
        VStack(spacing: spacing) {
            if count > 0 {
                ForEach(store.lines[lo...hi]) { line in
                    LyricLineView(text: line.text, distance: line.id - cur, scale: settings.fontScale,
                                  glow: glow, hot: line.isChorus)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .bottom)),
                            removal: .opacity.combined(with: .move(edge: .top))))
                }
            }
        }
        .animation(.spring(response: 0.55, dampingFraction: 0.85), value: cur)
    }
}
