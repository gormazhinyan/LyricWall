import SwiftUI

struct MotionLyricsView: View {
    let clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings
    let style: LyricsStyle
    var scaleMultiplier: Double = 1
    var isPreview = false
    var paused = false

    var body: some View {
        TimelineView(.animation(minimumInterval: isPreview ? 1.0 / 30 : nil, paused: paused)) { _ in
            let time = clock.position
            MotionLyricsScene(style: style, lines: store.lines, index: store.index(at: time), time: time,
                              theme: settings.theme, fontScale: settings.fontScale * scaleMultiplier, isPreview: isPreview)
        }
    }
}

struct MotionLyricsScene: View {
    let style: LyricsStyle
    let lines: [LyricLine]
    let index: Int?
    let time: Double
    let theme: Theme
    let fontScale: Double
    var isPreview = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let index, lines.indices.contains(index) {
                if reduceMotion {
                    Text(lines[index].text)
                        .font(.system(size: 42 * fontScale, weight: .bold))
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.4)
                        .foregroundStyle(.white)
                        .shadow(color: .black, radius: 8)
                } else {
                    Canvas { context, size in paint(context, size, index) }
                        .shadow(color: .black.opacity(0.6), radius: isPreview ? 1 : 6, y: isPreview ? 1 : 2)
                        .accessibilityLabel(lines[index].text)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private func paint(_ context: GraphicsContext, _ size: CGSize, _ index: Int) {
        let range = Stage.scrollsItself(style) ? index...index : max(0, index - 1)...min(lines.count - 1, index + 1)
        for i in range {
            let line = lines[i]
            let next = i + 1 < lines.count ? lines[i + 1].time : .infinity
            var shown = 1.0, gone = 0.0
            if Stage.scrollsItself(style) {
                shown = i == 0 ? Stage.smooth((time - line.time + 0.1) / 0.3) : 1
            } else {
                guard time > line.time - 0.09 else { continue }
                shown = Stage.smooth((time - line.time + 0.09) / 0.16)
                gone = Stage.smooth((time - next + 0.22) / 0.28)
            }
            if next - line.end > 3 { gone = max(gone, Stage.smooth((time - line.end - 1.0) / 0.6)) }
            guard gone < 1, shown > 0 else { continue }
            var layer = context
            layer.opacity = shown * (1 - gone)
            if gone > 0 {
                layer.translateBy(x: size.width / 2, y: size.height / 2 - 130 * fontScale * gone)
                layer.scaleBy(x: 1 - 0.12 * gone, y: 1 - 0.12 * gone)
                layer.translateBy(x: -size.width / 2, y: -size.height / 2)
            }
            Stage(context: layer, size: size, lines: lines, index: i, time: time, theme: theme,
                  fontScale: fontScale, isPreview: isPreview).render(style)
        }
    }
}
