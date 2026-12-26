import AppKit
import Darwin
import QuartzCore
import IOKit.pwr_mgt

@MainActor
private enum DFR {
    static let handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)
    typealias PresenceFn = @convention(c) (CFString, Bool) -> Void
    typealias CloseBoxFn = @convention(c) (Bool) -> Void
    static let presence: PresenceFn? = sym("DFRElementSetControlStripPresenceForIdentifier")
    static let closeBox: CloseBoxFn? = sym("DFRSystemModalShowsCloseBoxWhenFrontMost")
    static func sym<T>(_ name: String) -> T? {
        guard let handle, let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    typealias PresentFn = @convention(c) (AnyObject, Selector, NSTouchBar, Int64, NSString?) -> Void
    static func present(_ bar: NSTouchBar, trayID: String, placement: Int64) {
        let cls: AnyClass = NSTouchBar.self
        for name in ["presentSystemModalTouchBar:placement:systemTrayItemIdentifier:",
                     "presentSystemModalFunctionBar:placement:systemTrayItemIdentifier:"] {
            let sel = NSSelectorFromString(name)
            if let m = class_getClassMethod(cls, sel) {
                unsafeBitCast(method_getImplementation(m), to: PresentFn.self)(cls, sel, bar, placement, trayID as NSString)
                return
            }
        }
    }
    static func classCall(_ cls: AnyClass, _ names: [String], _ arg: AnyObject) {
        let obj = cls as AnyObject
        for n in names {
            let sel = NSSelectorFromString(n)
            if obj.responds(to: sel) { _ = obj.perform(sel, with: arg); return }
        }
    }
    static var isAvailable: Bool {
        presence != nil && class_getClassMethod(NSTouchBar.self,
            NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")) != nil
    }
}

enum TBNames {
    static var styles: [String] { [tr("Караоке"), tr("Строка целиком"), tr("Одно слово"), tr("Строка и следующая")] }
    static var colors: [String] { [tr("Белый"), tr("Обложка"), tr("Розовый"), tr("Голубой"), tr("Жёлтый"), tr("Зелёный"), tr("Радуга")] }
    static var fonts: [String] { [tr("Обычный"), tr("Круглый"), tr("Моно"), tr("С засечками")] }
    static var widths: [String] { [tr("Компактно"), tr("Обычно"), tr("Вся панель")] }
    static var lineAnims: [String] { [tr("Нет"), tr("Сбоку"), tr("Затухание"), tr("Подпрыгивание"), tr("Печатная машинка"),
                            tr("Вверх, как в Apple Music"), tr("Приближение"), tr("Буквы сыплются"), tr("Буквы волной"), tr("Буквы собираются")] }
    static var wordFX: [String] { [tr("Нет"), tr("Прыжок"), tr("Увеличение"), tr("Волна по буквам"), tr("Искры")] }
    static var backgrounds: [String] { [tr("Чёрный"), tr("Цвета обложки"), tr("Пульс в такт"), tr("Звёзды"), tr("Аврора")] }
    static var equalizers: [String] { [tr("Нет"), tr("Столбики"), tr("Волна"), tr("Точки"), tr("Зеркало")] }
}

struct TBConfig: Equatable {
    var style = 0
    var accent: NSColor = .white
    var rainbow = false
    var size: CGFloat = 17
    var font = 0
    var alignLeft = false
    var cover = false
    var lineAnim = 5
    var wordFX = 0
    var glow = false
    var chorus = true
    var progress = true
    var equalizer = 0
    var background = 0
    var palette: [NSColor] = [.systemPurple, .systemPink, .systemBlue]
    var syncButtons = false
}

struct TBFrame: Equatable {
    var words: [String] = []
    var progress: Double = 0
    var dim = false
    var title = false
    var next: String?
    var lineID = Int.min
    var isChorus = false
    var instrumental = false
    var playing = false
    var position: Double = 0
    var duration: Double = 0
    var audio = false
    var bands: [Float] = []
    var offset: Double = 0
}

@MainActor
final class TouchBarLyrics: NSObject {
    static var isAvailable: Bool { DFR.isAvailable }
    private let trayID = "local.lyricwall.touchbar.tray"
    private let itemID = NSTouchBarItem.Identifier("local.lyricwall.touchbar.lyrics")
    private let np: NowPlaying
    private let store: LyricsStore
    private let clock: LyricsClock
    private let settings: Settings
    private let cover: CoverStore
    private var bar: NSTouchBar?
    private var trayItem: NSCustomTouchBarItem?
    private var lyricView: TouchBarLyricView?
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var litAt = 0.0
    private var litID: IOPMAssertionID = 0
    private(set) var enabled = false

    init(np: NowPlaying, store: LyricsStore, clock: LyricsClock, settings: Settings, cover: CoverStore) {
        self.np = np
        self.store = store
        self.clock = clock
        self.settings = settings
        self.cover = cover
        super.init()
    }

    private var width: CGFloat { [520, 660, 900][max(0, min(2, settings.tbWidth))] }
    private var placement: Int64 { settings.tbWidth == 2 ? 1 : 0 }

    func setEnabled(_ on: Bool) {
        guard DFR.isAvailable, on != enabled else { return }
        enabled = on
        on ? show() : hide()
    }

    func reload() {
        guard enabled else { return }
        hide()
        show()
    }

    private func show() {
        let w = width
        let v = TouchBarLyricView(width: w)
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: w).isActive = true
        v.onTap = { [weak self] in self?.np.togglePlay() }
        v.onSeek = { [weak self] s in self?.np.seek(by: s) }
        v.onNext = { [weak self] in self?.np.nextTrack() }
        v.onPrev = { [weak self] in self?.np.previousTrack() }
        v.onSeekTo = { [weak self] at in
            guard let self else { return }
            self.np.seek(by: at - self.np.position(at: Date()))
        }
        v.onOffset = { [weak self] step in
            guard let self, self.np.track != nil else { return }
            self.settings.setTrackOffset(((self.settings.trackOffset + step) * 100).rounded() / 100)
        }
        let item = NSCustomTouchBarItem(identifier: itemID)
        item.view = v
        let b = NSTouchBar()
        b.templateItems = [item]
        b.defaultItemIdentifiers = [itemID]
        bar = b
        lyricView = v

        let tray = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier(trayID))
        let img = NSImage(systemSymbolName: "music.note", accessibilityDescription: "LyricWall") ?? NSImage()
        tray.view = NSButton(image: img, target: self, action: #selector(presentBar))
        trayItem = tray
        DFR.classCall(NSTouchBarItem.self, ["addSystemTrayItem:"], tray)
        DFR.presence?(trayID as CFString, true)
        DFR.closeBox?(true)
        presentBar()

        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
        v.painter.start()
    }

    private func hide() {
        lyricView?.painter.stop()

        timer?.invalidate(); timer = nil
        keepAwake(false)
        if let bar { DFR.classCall(NSTouchBar.self, ["dismissSystemModalTouchBar:", "dismissSystemModalFunctionBar:"], bar) }
        DFR.presence?(trayID as CFString, false)
        if let trayItem { DFR.classCall(NSTouchBarItem.self, ["removeSystemTrayItem:"], trayItem) }
        bar = nil; trayItem = nil; lyricView = nil
    }

    private func keepAwake(_ on: Bool) {
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: tr("Текст песни на Touch Bar"))
        } else if !on, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    private func keepLit(_ on: Bool) {
        let t = CACurrentMediaTime()
        guard on, t - litAt > 20 else { return }
        litAt = t
        IOPMAssertionDeclareUserActivity(tr("Текст песни на Touch Bar") as CFString, kIOPMUserActiveLocal, &litID)
    }

    @objc private func presentBar() {
        guard let bar else { return }
        DFR.present(bar, trayID: trayID, placement: placement)
    }

    private func config() -> TBConfig {
        var rainbow = false
        let accent: NSColor
        switch settings.tbColor {
        case 1:
            accent = Self.themeAccent(settings.theme)
        case 2: accent = .systemPink
        case 3: accent = .systemCyan
        case 4: accent = .systemYellow
        case 5: accent = .systemGreen
        case 6:
            accent = .white
            rainbow = true
        default: accent = .white
        }
        return TBConfig(
            style: settings.tbStyle,
            accent: accent,
            rainbow: rainbow,
            size: CGFloat(settings.tbSize),
            font: settings.tbFont,
            alignLeft: settings.tbAlignLeft,
            cover: settings.tbCover,
            lineAnim: settings.tbLineAnim,
            wordFX: settings.tbWordFX,
            glow: settings.tbGlow,
            chorus: settings.tbChorus,
            progress: settings.tbProgress,
            equalizer: settings.tbEqualizer ? settings.tbEqStyle + 1 : 0,
            background: settings.tbBackground,
            palette: (0..<3).map { Self.nsColor(settings.theme.hex[$0]) },
            syncButtons: settings.tbSyncButtons
        )
    }

    private static func nsColor(_ h: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
    }

    private static func themeAccent(_ theme: Theme) -> NSColor {
        var best: (lum: Double, color: NSColor)?
        for h in theme.hex {
            let r = Double((h >> 16) & 0xFF) / 255.0
            let g = Double((h >> 8) & 0xFF) / 255.0
            let b = Double(h & 0xFF) / 255.0
            let lum = 0.299 * r + 0.587 * g + 0.114 * b
            if best == nil || lum > best!.lum {
                best = (lum, NSColor(srgbRed: r, green: g, blue: b, alpha: 1))
            }
        }
        guard let best else { return .white }
        if best.lum < 0.35 {
            return best.color.blended(withFraction: 0.5, of: .white) ?? best.color
        }
        return best.color
    }

    private func tick() {
        guard let v = lyricView else { return }
        keepAwake(np.isPlaying)
        keepLit(np.isPlaying && settings.tbKeepOn)
        var feed = TBFeed()
        feed.config = config()
        feed.image = cover.image
        feed.lines = store.lines
        feed.status = store.status
        feed.playing = np.isPlaying
        feed.offset = settings.trackOffset
        feed.showTitle = settings.tbTitle
        if let t = np.track {
            feed.hasTrack = true
            feed.trackKey = t.lyricsKey
            feed.title = t.title
            feed.artist = t.artist
            feed.duration = t.duration
            feed.at = CACurrentMediaTime()
            feed.position = np.position(at: Date())
            feed.shift = 0.1 + settings.totalOffset
        }
        v.painter.send(feed)
    }
}
