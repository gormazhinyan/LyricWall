import SwiftUI
import AppKit
import Metal
import MetalKit

struct PanelActions {
    var setAutoMood: (Bool) -> Void = { _ in }
    var setWordAnim: (WordAnim) -> Void = { _ in }
    var setLineAnim: (WordAnim) -> Void = { _ in }
    var setTurntable: (Int) -> Void = { _ in }
    var setFPS: (Int) -> Void = { _ in }
    var setHiRes: (Bool) -> Void = { _ in }
    var setOnTop: (Bool) -> Void = { _ in }
    var setLogin: (Bool) -> Void = { _ in }
    var loginEnabled: () -> Bool = { false }
    var setWeather: (Bool) -> Void = { _ in }
    var setAudio: (Bool) -> Void = { _ in }
    var testFlash: () -> Void = {}
    var setVideoMode: (Int) -> Void = { _ in }
    var chooseVideo: () -> Void = {}
    var chooseLyrics: () -> Void = {}
    var removeLyrics: () -> Void = {}
    var reloadLyrics: () -> Void = {}
    var setLockCover: (Bool) -> Void = { _ in }
    var startSaver: () -> Void = {}
    var setTouchBar: (Bool) -> Void = { _ in }
    var setTouchBarWidth: (Int) -> Void = { _ in }
    var record: (Bool) -> Void = { _ in }
    var stopRecording: () -> Void = {}
    var isRecording: () -> Bool = { false }
    var openClips: () -> Void = {}
    var openGallery: () -> Void = {}
    var openYandex: () -> Void = {}
    var installExtension: () -> Void = {}
    var openAutomation: () -> Void = {}
    var quit: () -> Void = {}
}

@MainActor
final class WallThumbs: ObservableObject {
    @Published private(set) var images: [EffectKind: NSImage] = [:]
    private var key = ""

    func refresh(gpu: GPU?, theme: Theme, track: String) {
        let now = "\(theme.hex)|\(track)"
        guard let gpu, now != key || images.isEmpty else { return }
        key = now
        Task {
            for effect in EffectKind.allCases {
                let shot = await Task.detached(priority: .userInitiated) {
                    WallRenderer.snapshot(gpu: gpu, mode: effect.shaderMode, theme: theme, width: 272, height: 170)
                }.value
                guard now == key else { return }
                if let shot { images[effect] = NSImage(cgImage: shot, size: NSSize(width: 136, height: 85)) }
            }
        }
    }
}

struct ControlPanel: View {
    enum Tab: String, CaseIterable {
        case text = "Текст", walls = "Обои", bar = "Touch Bar", saver = "Заставка", more = "Ещё"
        var icon: String {
            switch self {
            case .text: return "quote.bubble.fill"
            case .walls: return "photo.fill"
            case .bar: return "rectangle.and.hand.point.up.left.fill"
            case .saver: return "moon.stars.fill"
            case .more: return "slider.horizontal.3"
            }
        }
    }

    @ObservedObject var np: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    @ObservedObject var settings: Settings
    @ObservedObject var cover: CoverStore
    @ObservedObject var thumbs: WallThumbs
    let actions: PanelActions
    @State var tab: Tab = .text
    var height = ControlPanel.size.height
    @State private var category: LyricsCategory? = nil
    @State private var recording = false
    @Namespace private var ns
    static let size = CGSize(width: 432, height: 640)

    private var tint: Color { settings.theme.color(1).blend(with: .white, by: 0.18) }
    private var tabs: [Tab] { Tab.allCases.filter { $0 != .bar || TouchBarLyrics.isAvailable } }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch tab {
                    case .text: textTab
                    case .walls: wallsTab
                    case .bar: barTab
                    case .saver: saverTab
                    case .more: moreTab
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 22)
            }
            .scrollIndicators(.never)
            .id(tab)
        }
        .frame(width: Self.size.width, height: height)
        .background { backdrop }
        .environment(\.colorScheme, .dark)
        .tint(tint)
        .onAppear { recording = actions.isRecording() }
    }

    private var backdrop: some View {
        ZStack {
            Color(hex: 0x100F16)
            LinearGradient(colors: [settings.theme.color(0).opacity(0.42), settings.theme.color(2).opacity(0.12), .clear],
                           startPoint: .topLeading, endPoint: .init(x: 0.7, y: 0.6))
        }
        .animation(.easeInOut(duration: 0.6), value: settings.theme)
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 14) {
            Group {
                if let image = cover.image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
                else { ZStack { tint.opacity(0.25); Image(systemName: "music.note").font(.system(size: 24, weight: .semibold)).foregroundStyle(tint) } }
            }
            .frame(width: 62, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .shadow(color: .black.opacity(0.4), radius: 9, y: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(np.track?.title ?? tr("Ничего не играет")).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                Text(np.track?.artist ?? tr("Включи песню в Spotify или Music")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.62))
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if np.track != nil {
                HStack(spacing: 2) {
                    playerButton("backward.fill", 14, tr("Предыдущий трек")) { np.previousTrack() }
                    playerButton(np.isPlaying ? "pause.fill" : "play.fill", 20, np.isPlaying ? tr("Пауза") : tr("Играть")) { np.togglePlay() }
                    playerButton("forward.fill", 14, tr("Следующий трек")) { np.nextTrack() }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private func playerButton(_ icon: String, _ size: CGFloat, _ name: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: size, weight: .semibold)).foregroundStyle(.white).frame(width: 34, height: 34).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .help(name).accessibilityLabel(name)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { item in
                Button { withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { tab = item } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 14, weight: .semibold)).frame(height: 16)
                        Text(tr(item.rawValue)).font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(tab == item ? .white : .white.opacity(0.52))
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background {
                        if tab == item {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.14)).matchedGeometryEffect(id: "tab", in: ns)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .padding(.horizontal, 15)
    }

    @ViewBuilder private var textTab: some View {
        Card {
            SwitchRow(tr("Показывать текст песни"), isOn: $settings.showLyrics)
            SwitchRow(tr("Поверх всех окон"), isOn: Binding(get: { settings.lyricsOnTop }, set: actions.setOnTop))
            SliderRow(tr("Размер"), value: $settings.fontScale, range: 0.6...1.8) { "\(Int(($0 * 100).rounded())) %" }
        }
        Group {
            HStack {
                Heading(tr("Стиль"))
                Spacer()
                LinkButton(tr("Все стили на большом экране"), actions.openGallery)
            }
            Chips(items: [(nil as LyricsCategory?, tr("Простые"))] + LyricsCategory.allCases.map { ($0, $0.title) }, selected: category) { category = $0 }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                ForEach(category?.styles ?? LyricsStyle.allCases.filter(\.isClassic), id: \.self) { style in
                    StyleTile(style: style, theme: settings.theme, tint: tint, selected: settings.effectiveStyle == style) {
                        settings.moodStyle = false
                        settings.lyricsStyle = style
                    }
                }
            }
        }
        Card {
            MenuRow(tr("Анимация слов"), WordAnim.allCases.map { ($0, $0.title) }, selected: settings.wordAnim, pick: actions.setWordAnim)
            MenuRow(tr("Анимация строк"), WordAnim.allCases.map { ($0, $0.title) }, selected: settings.lineAnim, pick: actions.setLineAnim)
            Hint(tr("Анимации работают в простых стилях: выбор переключит на подходящий."))
        }
        if np.track != nil {
            Heading(tr("Текст этой песни"))
            Card {
                Hint(lyricsNote)
                if lyrics.listening == .hearing { Hint(tr("Слушаю песню. Доиграет до конца, и слова встанут за голосом.")) }
                if lyrics.listening == .working { Hint(tr("Расставляю слова, это займёт около минуты.")) }
                HStack(spacing: 16) {
                    LinkButton(tr("Свой файл…"), actions.chooseLyrics)
                    if lyrics.source == .mine {
                        LinkButton(tr("Убрать свой файл"), actions.removeLyrics)
                    } else {
                        LinkButton(tr("Искать заново"), actions.reloadLyrics)
                    }
                }
            }
        }
        if WordAligner.isInstalled {
            Card {
                SwitchRow(tr("Подгонять слова под голос"), isOn: $settings.listenWords)
                if settings.listenWords && !settings.audioReactive { Hint(tr("Чтобы слушать музыку, включи «Реакция на звук» во вкладке «Обои».")) }
            }
        }
        Heading(tr("Текст спешит или отстаёт"))
        Card {
            StepRow(tr("Эта песня"), value: settings.trackOffset, enabled: np.track != nil) { settings.setTrackOffset($0) }
            StepRow(tr("Все песни"), value: settings.globalOffset, enabled: true) { settings.globalOffset = $0 }
            Hint(tr("Спешит — жми минус, отстаёт — плюс."))
        }
    }

    private var lyricsNote: String {
        guard let source = lyrics.source else { return lyrics.status }
        if lyrics.lines.isEmpty { return "\(lyrics.status) · \(source.title)" }
        let kind = lyrics.approximate ? tr("Без тайминга: строки идут примерно") : (lyrics.heardWords ? tr("Слова расставлены по звуку песни") : lyrics.exactWords ? tr("Слова идут точно за голосом") : tr("Точное время только у строк, слова примерно"))
        return "\(kind) · \(source.title)"
    }

    @ViewBuilder private var wallsTab: some View {
        if settings.videoMode == 2 && settings.videoURL != nil {
            Card {
                Hint(tr("Сейчас на рабочем столе видео. Обои отсюда появятся, когда его выключишь."))
                LinkButton(tr("Выключить видео на рабочем столе")) { actions.setVideoMode(1) }
            }
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
            ForEach(EffectKind.allCases, id: \.self) { effect in
                WallTile(title: effect.short, image: thumbs.images[effect], tint: tint, selected: settings.effectiveEffect == effect) { settings.selectWallpaper(effect) }
                    .help(effect.title)
            }
        }
        Heading(tr("Цвета"))
        HStack(spacing: 8) {
            ForEach(Palette.allCases, id: \.self) { p in
                let theme = p == .cover ? settings.coverTheme ?? p.theme : p.theme
                Button { settings.palette = p } label: {
                    VStack(spacing: 6) {
                        Circle()
                            .fill(AngularGradient(colors: [theme.color(0), theme.color(1), theme.color(2), theme.color(0)], center: .center))
                            .frame(width: 34, height: 34)
                            .padding(3)
                            .overlay(Circle().strokeBorder(.white, lineWidth: settings.palette == p ? 2 : 0))
                        Text(p.short).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(settings.palette == p ? 1 : 0.6)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).contentShape(.rect)
                }
                .buttonStyle(PressStyle())
            }
        }
        Card {
            SwitchRow(tr("Подбирать по настроению песни"), isOn: Binding(get: { settings.autoMood }, set: actions.setAutoMood))
            if settings.autoMood { SwitchRow(tr("И стиль текста тоже"), isOn: $settings.moodStyle) }
            SwitchRow(tr("Реакция на звук"), isOn: Binding(get: { settings.audioReactive }, set: actions.setAudio))
            if settings.audioReactive {
                SwitchRow(tr("Вспышка и тряска на дроп"), isOn: $settings.dropFlash)
                LinkButton(tr("Проверить вспышку"), actions.testFlash)
            }
        }
        Card {
            SwitchRow(tr("Погода в обоях"), isOn: Binding(get: { settings.weatherOn }, set: actions.setWeather))
            if settings.weatherOn { CityField(settings: settings) { actions.setWeather(true) } }
        }
    }

    @ViewBuilder private var barTab: some View {
        Card { SwitchRow(tr("Текст на Touch Bar"), isOn: Binding(get: { settings.touchBar }, set: actions.setTouchBar)) }
        if settings.touchBar {
            Heading(tr("Готовые наборы"))
            HStack(spacing: 8) {
                ForEach(Array(Settings.touchBarPresets.enumerated()), id: \.offset) { n, name in
                    Button { settings.applyTouchBarPreset(n) } label: {
                        Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            .frame(maxWidth: .infinity).frame(height: 34)
                            .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            Card {
                MenuRow(tr("Что показывать"), named(TBNames.styles), selected: settings.tbStyle) { settings.tbStyle = $0 }
                MenuRow(tr("Смена строк"), named(TBNames.lineAnims), selected: settings.tbLineAnim) { settings.tbLineAnim = $0 }
                MenuRow(tr("Поющееся слово"), named(TBNames.wordFX), selected: settings.tbWordFX) { settings.tbWordFX = $0 }
                MenuRow(tr("Фон"), named(TBNames.backgrounds), selected: settings.tbBackground) { settings.tbBackground = $0 }
                MenuRow(tr("Эквалайзер"), named(TBNames.equalizers), selected: settings.tbEqualizer ? settings.tbEqStyle + 1 : 0) {
                    settings.tbEqualizer = $0 > 0
                    if $0 > 0 { settings.tbEqStyle = $0 - 1 }
                }
                if settings.tbEqualizer && !settings.audioReactive { Hint(tr("Чтобы эквалайзер слушал музыку, включи «Реакция на звук» во вкладке «Обои».")) }
            }
            Card {
                MenuRow(tr("Цвет"), named(TBNames.colors), selected: settings.tbColor) { settings.tbColor = $0 }
                MenuRow(tr("Шрифт"), named(TBNames.fonts), selected: settings.tbFont) { settings.tbFont = $0 }
                SegmentRow(tr("Размер"), [(14, "S"), (17, "M"), (20, "L")], selected: settings.tbSize) { settings.tbSize = $0 }
                MenuRow(tr("Ширина"), named(TBNames.widths), selected: settings.tbWidth, pick: actions.setTouchBarWidth)
            }
            Card {
                SwitchRow(tr("Обложка слева"), isOn: $settings.tbCover)
                SwitchRow(tr("Текст по левому краю"), isOn: $settings.tbAlignLeft)
                SwitchRow(tr("Свечение"), isOn: $settings.tbGlow)
                SwitchRow(tr("Блеск на припеве"), isOn: $settings.tbChorus)
                SwitchRow(tr("Полоска времени"), isOn: $settings.tbProgress)
                SwitchRow(tr("Название при смене песни"), isOn: $settings.tbTitle)
                SwitchRow(tr("Не гасить, пока играет музыка"), isOn: $settings.tbKeepOn)
                SwitchRow(tr("Кнопки сдвига текста всегда"), isOn: $settings.tbSyncButtons)
            }
            Heading(tr("Жесты"))
            Card {
                Gesture(tr("Тап"), tr("пауза и продолжить"))
                Gesture(tr("Двойной тап"), tr("10 секунд назад или вперёд"))
                Gesture(tr("Свайп"), tr("следующий или предыдущий трек"))
                Gesture(tr("Зажать и вести"), tr("перемотка под пальцем"))
                Gesture(tr("Два пальца вести"), tr("громкость"))
                Gesture(tr("Два пальца, тап"), tr("сдвиг текста на 0,1 с"))
            }
        }
    }

    private func named(_ list: [String]) -> [(Int, String)] { Array(list.enumerated()).map { ($0.offset, $0.element) } }

    @ViewBuilder private var saverTab: some View {
        Card {
            MenuRow(tr("Включать через"), [(0, tr("Никогда")), (1, tr("1 минуту")), (3, tr("3 минуты")), (5, tr("5 минут")), (10, tr("10 минут"))], selected: settings.saverMinutes) { settings.saverMinutes = $0 }
            Hint(tr("Пока включена эта заставка, системная заставка Mac может не появиться."))
        }
        BigButton(tr("Запустить сейчас"), "play.fill", .white, actions.startSaver)
        Heading(tr("Видео"))
        Card {
            SegmentRow(tr("Показывать"), [(0, tr("Нет")), (1, tr("Заставка")), (2, tr("И обои"))], selected: settings.videoMode, pick: actions.setVideoMode)
            HStack {
                Text(settings.videoURL?.deletingPathExtension().lastPathComponent ?? tr("Файл не выбран")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.62)).lineLimit(1).truncationMode(.middle)
                Spacer()
                LinkButton(tr("Выбрать файл…"), actions.chooseVideo)
            }
        }
        Card {
            SwitchRow(tr("Обложка на экране блокировки"), isOn: Binding(get: { settings.lockWallpaper }, set: actions.setLockCover))
            Hint(tr("При выходе из LyricWall вернутся твои обои."))
        }
    }

    @ViewBuilder private var moreTab: some View {
        Heading(tr("Записать клип"))
        Card {
            SegmentRow(tr("Длина, секунд"), Recorder.lengths.map { ($0, "\($0)") }, selected: settings.clipSeconds) { settings.clipSeconds = $0 }
        }
        if recording {
            BigButton(tr("Остановить и сохранить"), "stop.fill", .red) { actions.stopRecording(); recording = false }
        } else {
            HStack(spacing: 10) {
                BigButton(tr("Вертикальный"), "rectangle.portrait.fill", .white) { actions.record(true); recording = true }
                BigButton(tr("Горизонтальный"), "rectangle.fill", .white) { actions.record(false); recording = true }
            }
        }
        LinkButton(tr("Открыть папку с клипами"), actions.openClips)
        Heading(tr("На рабочем столе"))
        Card {
            SegmentRow(tr("Пластинка"), [(0, tr("Нет")), (2, tr("Слева")), (1, tr("Справа"))], selected: settings.turntable, pick: actions.setTurntable)
            SwitchRow(tr("Карточка песни внизу"), isOn: $settings.showVinyl)
        }
        Heading(tr("Качество"))
        Card {
            SegmentRow(tr("Кадров в секунду"), [(30, "30"), (60, "60"), (120, "120")], selected: settings.fps, pick: actions.setFPS)
            SwitchRow(tr("Высокая чёткость"), isOn: Binding(get: { settings.hiRes }, set: actions.setHiRes))
            if GPU.hasTwo {
                SwitchRow(tr("Экономный режим"), isOn: $settings.eco)
                Hint(tr("Экономный режим меньше греет Mac. Сработает после перезапуска LyricWall."))
            }
        }
        Card {
            MenuRow(tr("Язык"), Language.allCases.map { ($0, $0.title) }, selected: settings.language) { settings.language = $0 }
            SwitchRow(tr("Запускать при входе в систему"), isOn: Binding(get: actions.loginEnabled, set: actions.setLogin))
            LinkButton(tr("Доступ к Spotify и Music"), actions.openAutomation)
            LinkButton(tr("Расширение для YouTube в браузере"), actions.installExtension)
            LinkButton(tr("Подключить Яндекс Музыку"), actions.openYandex)
            Hint(np.status)
        }
        Button(action: actions.quit) {
            Text(tr("Выйти из LyricWall")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.75)).frame(maxWidth: .infinity).frame(height: 36)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .keyboardShortcut("q")
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1).opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct PanelSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) { configuration.isOn.toggle() } } label: {
            Capsule()
                .fill(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.17)))
                .frame(width: 36, height: 21)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).padding(2.5).shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

private struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 15, weight: .bold)).foregroundStyle(.white) }
}

private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true) }
}

private struct Card<C: View>: View {
    @ViewBuilder let content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 11) { content }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

private struct Row<C: View>: View {
    let title: String
    @ViewBuilder let control: C
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.92))
            Spacer(minLength: 8)
            control
        }
        .frame(minHeight: 24)
    }
}

private struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; _isOn = isOn }
    var body: some View { Row(title: title) { Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(PanelSwitch()) } }
}

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: (Double) -> String
    init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, label: @escaping (Double) -> String) {
        self.title = title; _value = value; self.range = range; self.label = label
    }
    var body: some View {
        Row(title: title) {
            Slider(value: $value, in: range).controlSize(.small).frame(width: 190)
            Text(label(value)).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.62)).frame(width: 46, alignment: .trailing)
        }
    }
}

private struct MenuRow<V: Hashable>: View {
    let title: String
    let items: [(V, String)]
    let selected: V
    let pick: (V) -> Void
    init(_ title: String, _ items: [(V, String)], selected: V, pick: @escaping (V) -> Void) {
        self.title = title; self.items = items; self.selected = selected; self.pick = pick
    }
    var body: some View {
        Row(title: title) {
            Menu {
                ForEach(items, id: \.0) { item in
                    Button { pick(item.0) } label: { if item.0 == selected { Label(item.1, systemImage: "checkmark") } else { Text(item.1) } }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(items.first { $0.0 == selected }?.1 ?? "").lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.6)
                }
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.78))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(title)
        }
    }
}

private struct SegmentRow: View {
    let title: String
    let items: [(Int, String)]
    let selected: Int
    let pick: (Int) -> Void
    init(_ title: String, _ items: [(Int, String)], selected: Int, pick: @escaping (Int) -> Void) {
        self.title = title; self.items = items; self.selected = selected; self.pick = pick
    }
    var body: some View {
        Row(title: title) {
            HStack(spacing: 2) {
                ForEach(items, id: \.0) { item in
                    Button { pick(item.0) } label: {
                        Text(item.1).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(item.0 == selected ? 1 : 0.55))
                            .padding(.horizontal, 11).frame(height: 24)
                            .background(.white.opacity(item.0 == selected ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item.0 == selected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

private struct StepRow: View {
    let title: String
    let value: Double
    let enabled: Bool
    let set: (Double) -> Void
    init(_ title: String, value: Double, enabled: Bool, set: @escaping (Double) -> Void) {
        self.title = title; self.value = value; self.enabled = enabled; self.set = set
    }
    private func step(_ icon: String, _ by: Double, _ name: String) -> some View {
        Button { set(((value + by) * 100).rounded() / 100) } label: {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 30, height: 24)
                .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(PressStyle()).accessibilityLabel(name)
    }
    var body: some View {
        Row(title: title) {
            if abs(value) > 0.001 { LinkButton(tr("Сбросить")) { set(0) } }
            step("minus", -0.1, tr("Раньше на 0,1 секунды"))
            Text(abs(value) < 0.001 ? tr("0 с") : decimal("%+.2f с", value))
                .font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(.white).frame(width: 60)
            step("plus", 0.1, tr("Позже на 0,1 секунды"))
        }
        .disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }
}

private struct LinkButton: View {
    let title: String
    let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) { self.title = title; self.run = run }
    var body: some View {
        Button(action: run) { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.tint).contentShape(.rect) }.buttonStyle(PressStyle())
    }
}

private struct BigButton: View {
    let title: String, icon: String, color: Color
    let run: () -> Void
    init(_ title: String, _ icon: String, _ color: Color, _ run: @escaping () -> Void) { self.title = title; self.icon = icon; self.color = color; self.run = run }
    var body: some View {
        Button(action: run) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(color == .red ? .white : .black)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(color, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

private struct Gesture: View {
    let what: String, does: String
    init(_ what: String, _ does: String) { self.what = what; self.does = does }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(what).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(width: 136, alignment: .leading)
            Text(does).font(.system(size: 13)).foregroundStyle(.white.opacity(0.62))
        }
    }
}

private struct Chips<V: Hashable>: View {
    let items: [(V, String)]
    let selected: V
    let pick: (V) -> Void
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                ForEach(items, id: \.0) { item in
                    Button { pick(item.0) } label: {
                        Text(item.1).font(.system(size: 12, weight: .semibold)).foregroundStyle(item.0 == selected ? .black : .white.opacity(0.8))
                            .padding(.horizontal, 12).frame(height: 27)
                            .background(item.0 == selected ? .white : .white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .scrollIndicators(.never)
    }
}

private struct CityField: View {
    @ObservedObject var settings: Settings
    let done: () -> Void
    @State private var city = ""
    var body: some View {
        Row(title: tr("Город")) {
            TextField(tr("Например, Ереван"), text: $city)
                .textFieldStyle(.plain).font(.system(size: 13)).multilineTextAlignment(.trailing)
                .padding(.horizontal, 10).frame(width: 190, height: 26)
                .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .onSubmit { settings.weatherCity = city.trimmingCharacters(in: .whitespacesAndNewlines); done() }
        }
        .onAppear { city = settings.weatherCity }
    }
}

private struct TileFrame<C: View>: View {
    let title: String
    let tint: Color
    let selected: Bool
    let pick: () -> Void
    @ViewBuilder let picture: C
    var body: some View {
        Button(action: pick) {
            VStack(spacing: 6) {
                picture
                    .frame(maxWidth: .infinity).frame(height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? .white : .white.opacity(0.08), lineWidth: selected ? 2.5 : 1))
                Text(title).font(.system(size: 11, weight: selected ? .bold : .medium)).foregroundStyle(.white.opacity(selected ? 1 : 0.68)).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct WallTile: View {
    let title: String
    let image: NSImage?
    let tint: Color
    let selected: Bool
    let pick: () -> Void
    var body: some View {
        TileFrame(title: title, tint: tint, selected: selected, pick: pick) {
            ZStack {
                Color.black.opacity(0.35)
                if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).transition(.opacity) }
            }
            .animation(.easeOut(duration: 0.25), value: image)
        }
    }
}

private struct StyleTile: View {
    let style: LyricsStyle
    let theme: Theme
    let tint: Color
    let selected: Bool
    let pick: () -> Void
    @State private var hover = false
    @State private var began = Date()

    private static var demo: [LyricLine] { [tr("Город ловит свет"), tr("Ночь над морем"), tr("Мы идём домой")].enumerated().map { i, text in
        let words = text.split(separator: " ").map(String.init), start = Double(i) * 2.2
        return LyricLine(id: i, time: start, text: text, words: words, wordStarts: words.indices.map { start + Double($0) * 0.55 }, end: start + 1.9)
    } }

    var body: some View {
        TileFrame(title: style.short, tint: tint, selected: selected, pick: pick) {
            ZStack {
                LinearGradient(colors: [theme.color(0).blend(with: .black, by: 0.72), theme.color(2).blend(with: .black, by: 0.84)], startPoint: .topLeading, endPoint: .bottomTrailing)
                if style.isClassic && style != .apple { ClassicSketch(style: style, theme: theme, hover: hover) }
                else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !hover)) { tick in
                        let t = hover ? 2.2 + max(0, tick.date.timeIntervalSince(began)).truncatingRemainder(dividingBy: 4.4) : 3.55
                        MotionLyricsScene(style: style, lines: Self.demo, index: min(2, Int(t / 2.2)), time: t, theme: theme, fontScale: 0.62, isPreview: true)
                    }
                }
            }
        }
        .onHover { hover = $0; if $0 { began = Date() } }
        .help(style.title)
    }
}

private struct ClassicSketch: View {
    let style: LyricsStyle
    let theme: Theme
    let hover: Bool

    var body: some View {
        Group {
            switch style {
            case .words: word(tr("слово"), 19)
            case .flying: word(tr("слово"), 17).rotationEffect(.degrees(hover ? 0 : -14)).offset(x: hover ? 0 : 12, y: hover ? 0 : -8)
            case .karaoke:
                (Text(tr("поём ")).foregroundColor(theme.color(1).blend(with: .white, by: 0.3)) + Text(hover ? tr("вместе") : tr("вместе")).foregroundColor(hover ? theme.color(1).blend(with: .white, by: 0.3) : .white.opacity(0.4)))
                    .font(.system(size: 14, weight: .black))
            case .single: Text(tr("одна строка")).font(.system(size: 14, weight: .black)).foregroundStyle(.white).scaleEffect(hover ? 1.12 : 1)
            case .stack: VStack(spacing: 1) { line(tr("новая"), 16, 1); line(tr("прошлая"), 11, 0.55); line(tr("давняя"), 9, 0.3) }.offset(y: hover ? 4 : 0)
            case .collage: ZStack { line(tr("строки"), 13, 1).rotationEffect(.degrees(-8)).offset(x: -14, y: -12); line(tr("вразброс"), 12, 0.7).rotationEffect(.degrees(hover ? -4 : 7)).offset(x: 12, y: 12) }
            case .lines: VStack(spacing: 3) { line(tr("до этого"), 10, 0.4); line(tr("сейчас"), 15, 1); line(tr("потом"), 10, 0.4) }
            default:
                VStack(alignment: .leading, spacing: 3) { line(tr("прошлый кадр"), 8, 0.45); Text(tr("кадр")).font(.system(size: 17, weight: .heavy, design: .serif)).foregroundStyle(.white); line(tr("следующий"), 8, 0.45) }
                    .padding(6).background(.black.opacity(0.45))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: hover)
    }
    private func word(_ s: String, _ size: CGFloat) -> some View {
        Text(s).font(.system(size: size, weight: .black)).fontWidth(.expanded).foregroundStyle(.black).padding(.horizontal, 7).padding(.vertical, 1)
            .background(theme.color(1).blend(with: .white, by: 0.2)).scaleEffect(hover ? 1.15 : 1)
    }
    private func line(_ s: String, _ size: CGFloat, _ a: Double) -> some View { Text(s).font(.system(size: size, weight: .bold)).foregroundStyle(.white.opacity(a)) }
}

extension EffectKind {
    var short: String {
        switch self {
        case .terrain: return tr("Волна из точек")
        case .coverDots: return tr("Рельеф обложки")
        case .particles: return tr("Частицы")
        case .cube: return tr("Куб")
        case .coverLiquid: return tr("Жидкая обложка")
        case .kaleido: return tr("Калейдоскоп")
        case .spectrum: return tr("Спектр")
        case .city: return tr("Город")
        case .synthwave: return tr("Синтвейв")
        case .starfield: return tr("Звёзды")
        case .tunnel: return tr("Тоннель")
        case .aurora: return tr("Аврора")
        case .smoke: return tr("Дым")
        case .lava: return tr("Лава")
        case .plasma: return tr("Плазма")
        case .hex: return tr("Соты")
        case .rings: return tr("Кольца")
        case .lines: return tr("Неон")
        case .silk: return tr("Ленты")
        case .livingCover: return tr("Живая обложка")
        case .blend: return tr("Переливы")
        case .bokeh: return tr("Боке")
        case .waves: return tr("Волны")
        case .beams: return tr("Прожекторы")
        }
    }
}

extension Palette {
    var short: String {
        switch self {
        case .cover: return tr("Песня")
        case .voxel: return tr("Фиолет")
        case .sunset: return tr("Закат")
        case .ocean: return tr("Океан")
        case .neon: return tr("Неон")
        case .forest: return tr("Лес")
        case .mono: return tr("Моно")
        }
    }
}

extension LyricsStyle {
    var short: String {
        switch self {
        case .apple: return "Apple Music"
        case .words: return tr("По слову")
        case .flying: return tr("Влетают")
        case .karaoke: return tr("Караоке")
        case .single: return tr("Одна строка")
        case .stack: return tr("Стопка")
        case .collage: return tr("Коллаж")
        case .lines: return tr("Список")
        default: return title
        }
    }
}
