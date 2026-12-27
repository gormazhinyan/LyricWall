import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32) {
        let r: Double = Double((hex >> 16) & 0xFF) / 255.0
        let g: Double = Double((hex >> 8) & 0xFF) / 255.0
        let b: Double = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

extension Color {
    func blend(with other: Color, by amount: Double) -> Color {
        if #available(macOS 15.0, *) { return mix(with: other, by: amount) }
        let a = NSColor(self).usingColorSpace(.extendedSRGB), b = NSColor(other).usingColorSpace(.extendedSRGB)
        guard let a, let b else { return self }
        let k = min(1, max(0, amount))
        func part(_ x: CGFloat, _ y: CGFloat) -> Double { Double(x) + (Double(y) - Double(x)) * k }
        return Color(.sRGB, red: part(a.redComponent, b.redComponent), green: part(a.greenComponent, b.greenComponent),
                     blue: part(a.blueComponent, b.blueComponent), opacity: part(a.alphaComponent, b.alphaComponent))
    }
}

struct LWError: LocalizedError {
    let msg: String
    init(_ m: String) { msg = m }
    var errorDescription: String? { msg }
}

func idleSeconds() -> Double {
    guard let any = CGEventType(rawValue: UInt32.max) else { return 0 }
    return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
}

func hashD(_ n: Int) -> Double {
    let x: Double = sin(Double(n) * 12.9898) * 43758.5453
    return x - floor(x)
}

func stableHash(_ s: String) -> Int {
    var h: UInt64 = 5381
    for u in s.unicodeScalars {
        h = (h &* 33) &+ UInt64(u.value)
    }
    return Int(h % 1_000_000_007)
}

enum EffectKind: String, CaseIterable {
    case terrain, coverDots, particles, cube, coverLiquid, kaleido, spectrum, city
    case synthwave, starfield, tunnel, aurora, smoke, lava, plasma, hex, rings, lines, silk
    case livingCover, blend, bokeh, waves, beams

    var title: String {
        switch self {
        case .terrain: return tr("Волна из точек (как в рилсе)")
        case .coverDots: return tr("Обложка из точек (3D-рельеф)")
        case .particles: return tr("Частицы из обложки")
        case .cube: return tr("Обложка-портал (3D-куб)")
        case .coverLiquid: return tr("Жидкая обложка")
        case .kaleido: return tr("Калейдоскоп из обложки")
        case .spectrum: return tr("Спектр-круг с пластинкой")
        case .city: return tr("Эквалайзер-город")
        case .synthwave: return tr("Синтвейв-закат")
        case .starfield: return tr("Звёздный прыжок")
        case .tunnel: return tr("Тоннель")
        case .aurora: return tr("Аврора")
        case .smoke: return tr("Дым")
        case .lava: return tr("Лава-лампа")
        case .plasma: return tr("Плазма")
        case .hex: return tr("Соты")
        case .rings: return tr("Кольца-пульс")
        case .lines: return tr("Неоновые линии")
        case .silk: return tr("Световые ленты")
        case .livingCover: return tr("Живая обложка (как Canvas)")
        case .blend: return tr("Переливы обложки (как в Apple Music)")
        case .bokeh: return tr("Боке")
        case .waves: return tr("Спокойные волны")
        case .beams: return tr("Лучи прожекторов")
        }
    }

    var shaderMode: Int32 {
        switch self {
        case .terrain: return 0
        case .aurora: return 1
        case .tunnel: return 2
        case .lines: return 3
        case .coverLiquid: return 4
        case .coverDots: return 5
        case .particles: return 6
        case .cube: return 7
        case .city: return 8
        case .starfield: return 9
        case .synthwave: return 10
        case .lava: return 11
        case .spectrum: return 12
        case .kaleido: return 13
        case .plasma: return 14
        case .smoke: return 15
        case .hex: return 16
        case .rings: return 17
        case .silk: return 18
        case .blend: return 19
        case .bokeh: return 20
        case .waves: return 21
        case .beams: return 22
        case .livingCover: return 23
        }
    }
}

enum Palette: String, CaseIterable {
    case cover, voxel, sunset, ocean, neon, forest, mono
    var title: String {
        switch self {
        case .cover: return tr("Цвет обложки трека")
        case .voxel: return tr("Фиолетовый (как в рилсе)")
        case .sunset: return tr("Закат")
        case .ocean: return tr("Океан")
        case .neon: return tr("Неон")
        case .forest: return tr("Лес")
        case .mono: return tr("Монохром")
        }
    }
    var hex: [UInt32] {
        switch self {
        case .cover, .voxel: return [0x7B2FF7, 0xFF2BD6, 0x4DA3FF, 0x8CFF3A]
        case .sunset: return [0xFF5F6D, 0xFFC371, 0xC471ED, 0x12C2E9]
        case .ocean:  return [0x0072FF, 0x00C6FF, 0x43CEA2, 0xFFD166]
        case .neon:   return [0xFF00CC, 0x00F5FF, 0x7B2FF7, 0xF7FF00]
        case .forest: return [0x2E8B57, 0xA8E063, 0x56CCF2, 0xFF6B6B]
        case .mono:   return [0x6E6E73, 0xE5E5EA, 0xAEAEB2, 0x000000]
        }
    }
    var theme: Theme { Theme(hex: hex) }
}

struct Theme: Sendable, Equatable {
    var hex: [UInt32]
    func color(_ i: Int) -> Color { Color(hex: hex[i]) }
    func simd(_ i: Int) -> SIMD4<Float> {
        let h: UInt32 = hex[i]
        let r: Float = Float((h >> 16) & 0xFF) / 255.0
        let g: Float = Float((h >> 8) & 0xFF) / 255.0
        let b: Float = Float(h & 0xFF) / 255.0
        return SIMD4<Float>(r, g, b, 1.0)
    }
}

enum LyricsStyle: String, CaseIterable {
    case apple
    case words, flying, karaoke, single, stack, collage, lines, film
    case fisheye, fisheyeVisual, glide, iris, followFocus, constellation
    case ship, visual, scatter, reel, mosaic, slant
    case elastic, stomp, warp, recoil, flex
    case echo, prism, hinge, torque, rush
    case broadside, typeset, clippings, silverType, highlighter
    case portal, storyboard, script, cutscene
    case neon, liquid, dust, ripple, spotlight, gravity

    var isClassic: Bool {
        switch self {
        case .apple, .words, .flying, .karaoke, .single, .stack, .collage, .lines, .film: return true
        default: return false
        }
    }

    var showsWordProgress: Bool { self == .karaoke || self == .film }
    var title: String {
        switch self {
        case .apple: return tr("Как в Apple Music (обложка и строки)")
        case .neon: return tr("Неоновая вывеска")
        case .liquid: return tr("Жидкая заливка")
        case .dust: return tr("Искры")
        case .ripple: return tr("Круги на воде")
        case .spotlight: return tr("Прожектор")
        case .gravity: return tr("Гравитация")
        case .words: return tr("По одному слову (как в рилсе)")
        case .flying: return tr("Слова влетают и разлетаются")
        case .karaoke: return tr("Караоке-заливка")
        case .single: return tr("Одна строка крупно")
        case .stack: return tr("Стопка строк")
        case .collage: return tr("Коллаж из строк")
        case .lines: return tr("Список строк")
        case .film: return tr("Фотоплёнка")
        case .fisheye: return "Fisheye"
        case .fisheyeVisual: return "Fisheye Visual"
        case .glide: return "Glide"
        case .iris: return "Iris"
        case .followFocus: return "Follow Focus"
        case .constellation: return "Constellation"
        case .silverType: return "Silver Type"
        default: return rawValue.capitalized
        }
    }
}

enum LyricsCategory: String, CaseIterable, Identifiable {
    case featured, light, wordLayouts, stretch, camera, depth, paper, scenes

    var id: Self { self }

    var title: String {
        switch self {
        case .featured: return tr("Избранное")
        case .light: return tr("Свет и волны")
        case .wordLayouts: return tr("Композиции слов")
        case .stretch: return tr("Растяжение и удар")
        case .camera: return tr("Камера и объектив")
        case .depth: return tr("Слои и глубина")
        case .paper: return tr("Бумага и печать")
        case .scenes: return tr("Интерфейсы и сцены")
        }
    }

    var styles: [LyricsStyle] {
        switch self {
        case .featured: return [.apple, .liquid, .reel, .glide, .elastic, .ship, .cutscene, .portal]
        case .light: return [.neon, .liquid, .dust, .ripple, .spotlight, .gravity]
        case .wordLayouts: return [.ship, .visual, .scatter, .reel, .mosaic, .slant]
        case .stretch: return [.elastic, .stomp, .warp, .recoil, .flex]
        case .camera: return [.fisheye, .fisheyeVisual, .glide, .iris, .followFocus, .constellation]
        case .depth: return [.echo, .prism, .hinge, .torque, .rush]
        case .paper: return [.broadside, .typeset, .clippings, .silverType, .highlighter]
        case .scenes: return [.portal, .storyboard, .script, .cutscene]
        }
    }
}

enum WordAnim: String, CaseIterable {
    case random
    case pop, slam, flip, drop, swing, zoom, spin, blur, rise, slideL, slideR, squash, stamp, tumble, glitch
    case typewriter, wave, scatter, cascade, rain, shrink
    case soft, ribbon, vortex, breeze, bounce

    var title: String {
        switch self {
        case .random: return tr("Случайная (микс)")
        case .pop: return tr("Выпрыгивание")
        case .slam: return tr("Удар (из большого)")
        case .flip: return tr("Переворот 3D")
        case .drop: return tr("Падение сверху")
        case .swing: return tr("Дверца")
        case .zoom: return tr("Пролёт сквозь экран")
        case .spin: return tr("Вращение")
        case .blur: return tr("Из размытия")
        case .rise: return tr("Всплытие снизу")
        case .slideL: return tr("Выезд слева")
        case .slideR: return tr("Выезд справа")
        case .squash: return tr("Сплющивание (желе)")
        case .stamp: return tr("Печать")
        case .tumble: return tr("Кувырок")
        case .glitch: return tr("Глитч")
        case .typewriter: return tr("По буквам: печатная машинка")
        case .wave: return tr("По буквам: волна")
        case .scatter: return tr("По буквам: собираются из осколков")
        case .cascade: return tr("По буквам: каскад 3D")
        case .rain: return tr("По буквам: дождь")
        case .shrink: return tr("По буквам: из большого")
        case .soft: return tr("Мягкое появление")
        case .ribbon: return tr("Разворот ленты")
        case .vortex: return tr("По буквам: вихрь")
        case .breeze: return tr("По буквам: бриз")
        case .bounce: return tr("По буквам: мячики")
        }
    }

    static let concrete: [WordAnim] = WordAnim.allCases.filter { $0 != .random }

    var isLetter: Bool {
        switch self {
        case .typewriter, .wave, .scatter, .cascade, .rain, .shrink, .vortex, .breeze, .bounce: return true
        default: return false
        }
    }

    var spring: Animation {
        switch self {
        case .slam: return .spring(response: 0.22, dampingFraction: 0.5)
        case .stamp: return .spring(response: 0.18, dampingFraction: 0.45)
        case .drop, .tumble: return .spring(response: 0.45, dampingFraction: 0.55)
        case .flip, .swing, .cascade: return .spring(response: 0.4, dampingFraction: 0.72)
        case .zoom, .blur: return .spring(response: 0.35, dampingFraction: 0.8)
        case .squash, .wave: return .spring(response: 0.35, dampingFraction: 0.4)
        case .spin: return .spring(response: 0.5, dampingFraction: 0.7)
        case .slideL, .slideR: return .spring(response: 0.38, dampingFraction: 0.78)
        case .glitch, .typewriter: return .easeOut(duration: 0.12)
        case .soft, .ribbon: return .spring(response: 0.5, dampingFraction: 0.88)
        case .vortex, .breeze: return .spring(response: 0.55, dampingFraction: 0.8)
        case .bounce: return .spring(response: 0.42, dampingFraction: 0.42)
        default: return .spring(response: 0.28, dampingFraction: 0.62)
        }
    }

    var stagger: Double {
        switch self {
        case .typewriter: return 0.045
        case .wave: return 0.035
        case .scatter: return 0.02
        case .cascade: return 0.03
        case .rain: return 0.05
        case .shrink, .breeze: return 0.03
        case .vortex: return 0.02
        case .bounce: return 0.04
        default: return 0
        }
    }
}

enum Mood: String {
    case calm, groove, hype
    var title: String {
        switch self {
        case .calm: return tr("спокойная")
        case .groove: return tr("в ритме")
        case .hype: return tr("энергичная")
        }
    }
    var effects: [EffectKind] {
        switch self {
        case .calm: return [.aurora, .coverLiquid, .smoke, .lava, .kaleido]
        case .groove: return [.terrain, .coverDots, .cube, .hex, .rings, .synthwave]
        case .hype: return [.tunnel, .particles, .city, .starfield, .plasma, .spectrum]
        }
    }
    var anims: [WordAnim] {
        switch self {
        case .calm: return [.blur, .flip, .rise, .typewriter, .cascade]
        case .groove: return [.pop, .swing, .wave, .slideL, .squash, .tumble]
        case .hype: return [.slam, .zoom, .drop, .glitch, .stamp, .spin, .scatter]
        }
    }
    var styles: [LyricsStyle] {
        switch self {
        case .calm: return [.karaoke, .single, .stack]
        case .groove: return [.words, .flying, .collage]
        case .hype: return [.words, .flying, .single]
        }
    }
}

@MainActor
final class Settings: ObservableObject {
    private let d = UserDefaults.standard
    @Published var effect: EffectKind { didSet { d.set(effect.rawValue, forKey: "effect4"); pushShared() } }
    @Published var palette: Palette { didSet { d.set(palette.rawValue, forKey: "palette3"); pushShared() } }
    @Published var lyricsStyle: LyricsStyle { didSet { d.set(lyricsStyle.rawValue, forKey: "lyricsStyle4") } }
    @Published var wordAnim: WordAnim { didSet { d.set(wordAnim.rawValue, forKey: "wordAnim4") } }
    @Published var lineAnim: WordAnim { didSet { d.set(lineAnim.rawValue, forKey: "lineAnim4") } }
    @Published var autoMood: Bool { didSet { d.set(autoMood, forKey: "autoMood"); pushShared() } }
    @Published var moodStyle: Bool { didSet { d.set(moodStyle, forKey: "moodStyle") } }
    @Published var showLyrics: Bool { didSet { d.set(showLyrics, forKey: "showLyrics") } }
    @Published var lyricsOnTop: Bool { didSet { d.set(lyricsOnTop, forKey: "lyricsOnTop") } }
    @Published var fontScale: Double { didSet { d.set(fontScale, forKey: "fontScale") } }
    @Published var fps: Int { didSet { d.set(fps, forKey: "fps") } }
    @Published var language: Language { didSet { d.set(language.rawValue, forKey: Language.key) } }
    @Published var eco: Bool { didSet { d.set(eco, forKey: "eco") } }
    @Published var hiRes: Bool { didSet { d.set(hiRes, forKey: "hiRes") } }
    @Published var clipSeconds: Int { didSet { d.set(clipSeconds, forKey: "clipSeconds") } }
    @Published var listenWords: Bool { didSet { d.set(listenWords, forKey: "listenWords") } }
    @Published var audioReactive: Bool { didSet { d.set(audioReactive, forKey: "audioReactive") } }
    @Published var dropFlash: Bool { didSet { d.set(dropFlash, forKey: "dropFlash"); pushShared() } }
    @Published var showVinyl: Bool { didSet { d.set(showVinyl, forKey: "showVinyl") } }
    @Published var turntable: Int { didSet { d.set(turntable, forKey: "turntable") } }
    @Published var weatherOn: Bool { didSet { d.set(weatherOn, forKey: "weatherOn") } }
    @Published var weatherCity: String { didSet { d.set(weatherCity, forKey: "weatherCity") } }
    @Published var lockWallpaper: Bool { didSet { d.set(lockWallpaper, forKey: "lockWallpaper") } }
    @Published var videoMode: Int { didSet { d.set(videoMode, forKey: "videoMode") } }
    @Published var videoPath: String { didSet { d.set(videoPath, forKey: "videoPath") } }
    @Published var saverMinutes: Int { didSet { d.set(saverMinutes, forKey: "saverMinutes") } }
    @Published var globalOffset: Double { didSet { d.set(globalOffset, forKey: "globalOffset") } }
    @Published var trackOffsets: [String: Double] { didSet { d.set(trackOffsets, forKey: "trackOffsets") } }
    @Published var touchBar: Bool { didSet { d.set(touchBar, forKey: "touchBar") } }
    @Published var tbStyle: Int { didSet { d.set(tbStyle, forKey: "tbStyle") } }
    @Published var tbColor: Int { didSet { d.set(tbColor, forKey: "tbColor") } }
    @Published var tbSize: Int { didSet { d.set(tbSize, forKey: "tbSize") } }
    @Published var tbFont: Int { didSet { d.set(tbFont, forKey: "tbFont") } }
    @Published var tbWidth: Int { didSet { d.set(tbWidth, forKey: "tbWidth") } }
    @Published var tbAlignLeft: Bool { didSet { d.set(tbAlignLeft, forKey: "tbAlignLeft") } }
    @Published var tbCover: Bool { didSet { d.set(tbCover, forKey: "tbCover") } }
    @Published var tbLineAnim: Int { didSet { d.set(tbLineAnim, forKey: "tbLineAnim") } }
    @Published var tbGlow: Bool { didSet { d.set(tbGlow, forKey: "tbGlow") } }
    @Published var tbChorus: Bool { didSet { d.set(tbChorus, forKey: "tbChorus") } }
    @Published var tbProgress: Bool { didSet { d.set(tbProgress, forKey: "tbProgress") } }
    @Published var tbEqualizer: Bool { didSet { d.set(tbEqualizer, forKey: "tbEqualizer") } }

    @Published var tbEqStyle: Int { didSet { d.set(tbEqStyle, forKey: "tbEqStyle") } }
    @Published var tbWordFX: Int { didSet { d.set(tbWordFX, forKey: "tbWordFX") } }
    @Published var tbBackground: Int { didSet { d.set(tbBackground, forKey: "tbBackground") } }
    @Published var tbTitle: Bool { didSet { d.set(tbTitle, forKey: "tbTitle") } }
    @Published var tbKeepOn: Bool { didSet { d.set(tbKeepOn, forKey: "tbKeepOn") } }
    @Published var tbSyncButtons: Bool { didSet { d.set(tbSyncButtons, forKey: "tbSyncButtons") } }

    @Published var coverTheme: Theme? = nil { didSet { pushShared() } }
    @Published var mood: Mood? = nil { didSet { pushShared() } }
    @Published var moodSeed: Int = 0 { didSet { pushShared() } }
    @Published var trackKey: String = ""

    var videoURL: URL? {
        !videoPath.isEmpty && FileManager.default.fileExists(atPath: videoPath) ? URL(fileURLWithPath: videoPath) : nil
    }

    var theme: Theme {
        if palette == .cover, let c = coverTheme { return c }
        return palette.theme
    }

    var effectiveEffect: EffectKind {
        if autoMood, let m = mood {
            let list = m.effects
            return list[moodSeed % list.count]
        }
        return effect
    }

    var effectiveStyle: LyricsStyle {
        if autoMood && moodStyle, let m = mood {
            let list = m.styles
            return list[(moodSeed / 7) % list.count]
        }
        return lyricsStyle
    }

    func selectWallpaper(_ choice: EffectKind) {
        if autoMood && moodStyle {
            lyricsStyle = effectiveStyle
            moodStyle = false
        }
        autoMood = false
        effect = choice
    }

    func animFor(_ li: Int, _ wi: Int) -> WordAnim {
        let h: Int = abs(li * 7 + wi * 5 + moodSeed)
        if autoMood, let m = mood {
            let list = m.anims
            return list[h % list.count]
        }
        if wordAnim != .random { return wordAnim }
        let list = WordAnim.concrete.filter { !$0.isLetter }
        return list[h % list.count]
    }

    func lineAnimFor(_ li: Int) -> WordAnim {
        let h: Int = abs(li * 11 + moodSeed)
        if autoMood, let m = mood {
            let list = m.anims
            return list[h % list.count]
        }
        if lineAnim != .random { return lineAnim }
        let list = WordAnim.concrete
        return list[h % list.count]
    }

    var trackOffset: Double { trackOffsets[trackKey] ?? 0 }
    var totalOffset: Double { globalOffset + trackOffset }

    func setTrackOffset(_ v: Double) {
        guard !trackKey.isEmpty else { return }
        var dict = trackOffsets
        if abs(v) < 0.001 { dict.removeValue(forKey: trackKey) } else { dict[trackKey] = v }
        trackOffsets = dict
    }

    init() {
        effect = EffectKind(rawValue: d.string(forKey: "effect4") ?? d.string(forKey: "effect3") ?? "") ?? .terrain
        palette = Palette(rawValue: d.string(forKey: "palette3") ?? "") ?? .cover
        lyricsStyle = LyricsStyle(rawValue: d.string(forKey: "lyricsStyle4") ?? d.string(forKey: "lyricsStyle") ?? "") ?? .words
        wordAnim = WordAnim(rawValue: d.string(forKey: "wordAnim4") ?? d.string(forKey: "wordAnim") ?? "") ?? .random
        lineAnim = WordAnim(rawValue: d.string(forKey: "lineAnim4") ?? "") ?? .random
        autoMood = d.object(forKey: "autoMood") as? Bool ?? false
        moodStyle = d.object(forKey: "moodStyle") as? Bool ?? false
        showLyrics = d.object(forKey: "showLyrics") as? Bool ?? true
        lyricsOnTop = d.object(forKey: "lyricsOnTop") as? Bool ?? false
        fontScale = d.object(forKey: "fontScale") as? Double ?? 1.0
        fps = d.object(forKey: "fps") as? Int ?? 60
        language = Language.chosen
        eco = d.object(forKey: "eco") as? Bool ?? false
        hiRes = d.object(forKey: "hiRes") as? Bool ?? false
        let clip = d.integer(forKey: "clipSeconds")
        clipSeconds = Recorder.lengths.contains(clip) ? clip : 15
        listenWords = d.object(forKey: "listenWords") as? Bool ?? true
        audioReactive = d.object(forKey: "audioReactive") as? Bool ?? false
        dropFlash = d.object(forKey: "dropFlash") as? Bool ?? true
        showVinyl = d.object(forKey: "showVinyl") as? Bool ?? true
        turntable = d.object(forKey: "turntable") as? Int ?? 0
        weatherOn = d.object(forKey: "weatherOn") as? Bool ?? false
        weatherCity = d.string(forKey: "weatherCity") ?? ""
        lockWallpaper = d.object(forKey: "lockWallpaper") as? Bool ?? false
        videoMode = d.object(forKey: "videoMode") as? Int ?? 0
        videoPath = d.string(forKey: "videoPath") ?? ""
        saverMinutes = d.object(forKey: "saverMinutes") as? Int ?? 0
        globalOffset = d.object(forKey: "globalOffset") as? Double ?? 0
        trackOffsets = (d.dictionary(forKey: "trackOffsets") as? [String: Double]) ?? [:]
        touchBar = d.object(forKey: "touchBar") as? Bool ?? true
        tbStyle = d.object(forKey: "tbStyle") as? Int ?? 0
        tbColor = d.object(forKey: "tbColor") as? Int ?? 0
        tbSize = d.object(forKey: "tbSize") as? Int ?? 17
        tbFont = d.object(forKey: "tbFont") as? Int ?? 0
        tbWidth = d.object(forKey: "tbWidth") as? Int ?? 1
        tbAlignLeft = d.object(forKey: "tbAlignLeft") as? Bool ?? false
        tbCover = d.object(forKey: "tbCover") as? Bool ?? false
        tbLineAnim = d.object(forKey: "tbLineAnim") as? Int ?? 1
        tbGlow = d.object(forKey: "tbGlow") as? Bool ?? false
        tbChorus = d.object(forKey: "tbChorus") as? Bool ?? true
        tbProgress = d.object(forKey: "tbProgress") as? Bool ?? true
        tbEqualizer = d.object(forKey: "tbEqualizer") as? Bool ?? false
        tbEqStyle = d.object(forKey: "tbEqStyle") as? Int ?? 0
        tbWordFX = d.object(forKey: "tbWordFX") as? Int ?? ((d.object(forKey: "tbWordBounce") as? Bool ?? true) ? 1 : 0)
        tbBackground = d.object(forKey: "tbBackground") as? Int ?? 0
        tbTitle = d.object(forKey: "tbTitle") as? Bool ?? true
        tbKeepOn = d.object(forKey: "tbKeepOn") as? Bool ?? true
        tbSyncButtons = d.object(forKey: "tbSyncButtons") as? Bool ?? false
        pushShared()
    }

    static var touchBarPresets: [String] { [tr("Минимум"), tr("Караоке"), tr("Неон"), "Apple Music"] }

    func applyTouchBarPreset(_ n: Int) {
        tbStyle = 0; tbAlignLeft = false;
        switch n {
        case 0: tbColor = 0; tbSize = 17; tbFont = 0; tbLineAnim = 2; tbWordFX = 0; tbGlow = false; tbChorus = false
            tbProgress = false; tbEqualizer = false; tbBackground = 0; tbCover = false
        case 1: tbColor = 1; tbSize = 20; tbFont = 1; tbLineAnim = 3; tbWordFX = 1; tbGlow = false; tbChorus = true
            tbProgress = true; tbEqualizer = true; tbEqStyle = 0; tbBackground = 0; tbCover = true
        case 2: tbColor = 1; tbSize = 20; tbFont = 1; tbLineAnim = 8; tbWordFX = 4; tbGlow = true; tbChorus = true
            tbProgress = true; tbEqualizer = true; tbEqStyle = 1; tbBackground = 2; tbCover = false
        default: tbColor = 0; tbSize = 20; tbFont = 0; tbLineAnim = 5; tbWordFX = 0; tbGlow = false; tbChorus = false
            tbProgress = true; tbEqualizer = false; tbBackground = 1; tbCover = true; tbAlignLeft = true
        }
    }

    func pushShared() {
        let mode: Int32 = effectiveEffect.shaderMode
        let th = theme
        let c0 = th.simd(0)
        let c1 = th.simd(1)
        let c2 = th.simd(2)
        let flash = dropFlash
        SharedState.shared.update { s in
            s.mode = mode
            s.c0 = c0
            s.c1 = c1
            s.c2 = c2
            s.dropFlash = flash
        }
    }
}

@MainActor
final class CoverStore: ObservableObject {
    @Published var image: NSImage?
}

struct WallState {
    var mode: Int32 = 0
    var c0 = SIMD4<Float>(repeating: 1)
    var c1 = SIMD4<Float>(repeating: 1)
    var c2 = SIMD4<Float>(repeating: 1)
    var playing = false
    var audioActive = false
    var dropFlash = true
    var rawLevel: Float = 0
    var rawBass: Float = 0
    var rawBands0 = SIMD4<Float>(repeating: 0)
    var rawBands1 = SIMD4<Float>(repeating: 0)
    var weather: Int32 = 0
    var isDay: Int32 = 1
    var flashKick: Int = 0
}

final class SharedState: @unchecked Sendable {
    static let shared = SharedState()
    private let lock = NSLock()
    private var state = WallState()

    func snapshot() -> WallState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    func update(_ f: (inout WallState) -> Void) {
        lock.lock()
        f(&state)
        lock.unlock()
    }
}
