import SwiftUI

struct FilmLyricsView: View {
    @ObservedObject var clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let current = clock.line, store.lines.indices.contains(current),
               !store.lines[current].words.isEmpty {
                FilmLyricsFrame(
                    previous: neighbor(current, step: -1),
                    line: store.lines[current],
                    next: neighbor(current, step: 1),
                    progress: clock.progress,
                    theme: settings.theme,
                    scale: settings.fontScale
                )
                .id(current)
                .transition(reduceMotion ? .opacity : .filmSlide)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: reduceMotion ? 0.18 : 0.42), value: clock.line)
        .allowsHitTesting(false)
    }

    private func neighbor(_ current: Int, step: Int) -> String? {
        let index = current + step
        guard store.lines.indices.contains(index), !store.lines[index].text.isEmpty else { return nil }
        return store.lines[index].text
    }
}

struct FilmLyricsFrame: View {
    let previous: String?
    let line: LyricLine
    let next: String?
    let progress: LyricsProgress
    let theme: Theme
    let scale: Double

    private var light: Color {
        line.isChorus ? Color(hex: 0xFFD58C) : theme.color(1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(previous ?? "")
                .foregroundStyle(.white.opacity(0.48))
                .padding(.leading, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            FilmWords(line: line, progress: progress, accent: light, size: 60 * scale)
            Text(next ?? "")
                .foregroundStyle(.white.opacity(0.73))
                .padding(.trailing, 6)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 18 * scale, weight: .medium, design: .monospaced))
        .lineLimit(1)
        .shadow(color: .black.opacity(0.85), radius: 4, y: 2)
        .frame(maxWidth: 850)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.text)
    }
}

private struct FilmWords: View {
    let line: LyricLine
    @ObservedObject var progress: LyricsProgress
    let accent: Color
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(.white.opacity(0.18))
                .frame(height: 1)
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        let fraction = min(1, max(0, progress.value / Double(line.words.count)))
                        Rectangle()
                            .fill(accent)
                            .frame(width: geometry.size.width * fraction)
                    }
                }
            Text(styledText)
                .font(.system(size: size, weight: .heavy, design: .serif))
                .lineLimit(3)
                .minimumScaleFactor(0.35)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 18)
                .padding(.horizontal, 20)
                .background(.black.opacity(0.52))
            Rectangle()
                .fill(.white.opacity(0.18))
                .frame(height: 1)
        }
    }

    private var styledText: AttributedString {
        var text = AttributedString()
        for (index, word) in line.words.enumerated() {
            let fill = min(1, max(0, progress.value - Double(index)))
            var run = AttributedString(index == 0 ? word : " " + word)
            run.foregroundColor = Color.white.opacity(0.70).blend(with: accent, by: fill)
            text.append(run)
        }
        return text
    }
}

private extension AnyTransition {
    static var filmSlide: AnyTransition {
        .asymmetric(
            insertion: .offset(y: 38).combined(with: .opacity),
            removal: .offset(y: -38).combined(with: .opacity)
        )
    }
}
