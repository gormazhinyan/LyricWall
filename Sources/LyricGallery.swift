import MetalKit
import SwiftUI

@MainActor
final class GalleryActivity: ObservableObject {
    static let frameRate = 30.0
    @Published var isVisible = false
}

struct LyricGallery: View {
    let gpu: GPU
    @ObservedObject var nowPlaying: NowPlaying
    let clock: LyricsClock
    @ObservedObject var store: LyricsStore
    @ObservedObject var settings: Settings
    @ObservedObject var activity: GalleryActivity
    @State private var category: LyricsCategory = .featured
    @State private var demoStart = Date()

    private static var demoLines: [LyricLine] { [
        tr("Город ловит свет в окнах"),
        tr("Ночь рисует звёзды над морем")
    ].enumerated().map { index, text in
        let words = text.split(separator: " ").map(String.init)
        let start = Double(index) * 3.4
        return LyricLine(id: index, time: start, text: text, words: words,
                         wordStarts: words.indices.map { start + Double($0) * 0.52 }, end: start + 3.1)
    } }

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                GalleryWallpaper(gpu: gpu, framesPerSecond: min(settings.fps, Int(GalleryActivity.frameRate)),
                                 active: activity.isVisible)
                    .allowsHitTesting(false)
                if store.lines.isEmpty || nowPlaying.track == nil {
                    TimelineView(.animation(minimumInterval: 1.0 / GalleryActivity.frameRate,
                                            paused: !activity.isVisible)) { tick in
                        let elapsed = max(0, tick.date.timeIntervalSince(demoStart))
                        let lines = Self.demoLines
                        let time = elapsed.truncatingRemainder(dividingBy: 3.4 * Double(lines.count))
                        grid { style in
                            MotionLyricsScene(style: style, lines: lines, index: Int(time / 3.4), time: time,
                                              theme: settings.theme, fontScale: settings.fontScale * 0.78,
                                              isPreview: true)
                        }
                    }
                } else {
                    grid { style in
                        MotionLyricsView(clock: clock, store: store, settings: settings, style: style,
                                         scaleMultiplier: 0.78, isPreview: true, paused: !activity.isVisible)
                    }
                }
            }
        }
        .background(Color(hex: 0x141A21))
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        let label = nowPlaying.track.map { "\($0.artist) — \($0.title)" }
        let isDemo = nowPlaying.track == nil || store.lines.isEmpty
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 16) {
                Picker(tr("Категория"), selection: $category) {
                    ForEach(LyricsCategory.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                Spacer()
                Picker(tr("Обои"), selection: Binding(get: { settings.effectiveEffect },
                                                  set: { settings.selectWallpaper($0) })) {
                    ForEach(EffectKind.allCases, id: \.self) { effect in
                        Text(effect.title).tag(effect)
                    }
                }
            }
            Text(isDemo ? label.map { tr("Демо") + " · \($0)" } ?? tr("Демо") : label ?? "")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(hex: 0xB4C7D4))
                .lineLimit(1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    private func grid<Content: View>(@ViewBuilder content: @escaping (LyricsStyle) -> Content) -> some View {
        let styles = category.styles
        return VStack(spacing: 1) {
            ForEach(0..<((styles.count + 1) / 2), id: \.self) { row in
                HStack(spacing: 1) {
                    ForEach(styles.dropFirst(row * 2).prefix(2), id: \.self) { style in
                        let selected = style == settings.effectiveStyle
                        Button {
                            settings.moodStyle = false
                            settings.lyricsStyle = style
                        } label: {
                            ZStack(alignment: .topLeading) {
                                Color.black.opacity(0.25)
                                content(style)
                                Label(style.title, systemImage: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(.black.opacity(0.62), in: Capsule())
                                    .padding(12)
                            }
                            .clipShape(.rect)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(style.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(tr("Выбрать для рабочего стола:") + " " + style.title)
                    }
                    if row * 2 + 1 == styles.count {
                        Color.black.opacity(0.30)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .background(.white.opacity(0.17))
        .id(category)
    }
}

private struct GalleryWallpaper: NSViewRepresentable {
    let gpu: GPU
    let framesPerSecond: Int
    let active: Bool

    func makeCoordinator() -> WallRenderer { WallRenderer(gpu: gpu) }

    func makeNSView(context: Context) -> GalleryMetalView {
        let view = GalleryMetalView(frame: .zero, device: gpu.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.framebufferOnly = true
        view.autoResizeDrawable = false
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: GalleryMetalView, context: Context) {
        view.preferredFramesPerSecond = framesPerSecond
        view.isPaused = !active
    }

    static func dismantleNSView(_ view: GalleryMetalView, coordinator: WallRenderer) {
        view.isPaused = true
        view.delegate = nil
    }
}

private final class GalleryMetalView: MTKView {
    override func layout() {
        super.layout()
        updateDrawableSize()
    }

    func updateDrawableSize() {
        let newSize = CGSize(width: max(1, bounds.width), height: max(1, bounds.height))
        if drawableSize != newSize { drawableSize = newSize }
    }
}
