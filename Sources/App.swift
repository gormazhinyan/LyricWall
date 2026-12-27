import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ApplicationServices
import OSLog
import Metal
import MetalKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let settings = Settings()
    let np = NowPlaying()
    let lyrics = LyricsStore()
    let coverStore = CoverStore()
    lazy var clock = LyricsClock(np: np, store: lyrics, settings: settings)
    let audioTap = AudioTap()
    private var wordListener: WordListener?
    let weather = WeatherService()
    let recorder = Recorder()

    private var gpu: GPU?
    private var coverCG: CGImage?
    private var wallpaperWindows: [NSWindow] = []
    private var metalViews: [WallView] = []
    private var lyricsWindows: [NSWindow] = []
    private var turntableWindow: NSWindow?
    private var turntableView: TurntableView?
    private var statusItem: NSStatusItem!
    private var panel: NSPopover?
    private let thumbs = WallThumbs()
    private var touchBarLyrics: TouchBarLyrics?
    private var galleryWindow: NSWindow?
    private let galleryActivity = GalleryActivity()
    private var housekeeping: Timer?
    private var systemAsleep = false
    private var recordTask: Task<Void, Never>?
    private var recordStarted = Date()

    private var saverWindows: [NSWindow] = []
    private var saverViews: [WallView] = []
    private var saverTimer: Timer?
    private var wallVideos: [(window: NSWindow, view: LoopingVideoView)] = []
    private var saverVideos: [LoopingVideoView] = []
    private var saverShownAt = Date()
    private var saverActivity: NSObjectProtocol?
    private var previousApp: NSRunningApplication?

    private var desktopLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
    }

    private var lyricsLevel: NSWindow.Level {
        settings.lyricsOnTop ? .floating : NSWindow.Level(rawValue: desktopLevel.rawValue + 1)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            gpu = try GPU()
        } catch {
            let a = NSAlert()
            a.messageText = tr("Не удалось запустить графику (Metal)")
            a.informativeText = tr("Пришли этот текст разработчику:") + "\n\n\(error.localizedDescription)"
            a.runModal()
        }

        buildWindows()
        buildTurntable()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let wc = NSWorkspace.shared.notificationCenter
        wc.addObserver(self, selector: #selector(goSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wc.addObserver(self, selector: #selector(goSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        wc.addObserver(self, selector: #selector(wakeUp), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wc.addObserver(self, selector: #selector(wakeUp), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setStatusIcon(recording: false)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        clock.wantsProgress = { [weak self] in
            guard let self else { return false }
            return self.settings.showLyrics && !self.systemAsleep && self.settings.effectiveStyle.showsWordProgress
        }
        clock.wantsPreviewProgress = { [weak self] in self?.galleryActivity.isVisible == true }
        np.onTrackChange = { [weak self] t in
            guard let self else { return }
            self.settings.trackKey = t.lyricsKey
            Task { @MainActor in
                await self.lyrics.load(for: t)
                self.applyMood(for: t)
            }
            Task { @MainActor in await self.updateCover(for: t) }
        }
        np.start()
        clock.start()
        touchBarLyrics = TouchBarLyrics(np: np, store: lyrics, clock: clock, settings: settings, cover: coverStore)
        touchBarLyrics?.setEnabled(settings.touchBar)

        if settings.audioReactive { startAudio() }
        wordListener = WordListener(np: np, store: lyrics, settings: settings, ear: audioTap.listener)
        wordListener?.hold = { [weak self] in self?.recorder.isRecording == true }
        if settings.lockWallpaper { saveOriginalWallpapers() }
        showVideoStill()
        weather.configure(enabled: settings.weatherOn, city: settings.weatherCity)

        housekeeping = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickHousekeeping() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        touchBarLyrics?.setEnabled(false)
        if settings.lockWallpaper { restoreWallpapers() }
        if !saverWindows.isEmpty { NSCursor.unhide() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if panel?.isShown != true { statusClicked() }
        return false
    }

    private func setStatusIcon(recording: Bool) {
        guard let button = statusItem?.button else { return }
        if recording {
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: tr("Запись"))
            button.contentTintColor = .systemRed
        } else {
            button.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "LyricWall")
            button.contentTintColor = nil
        }
    }

    private func tickHousekeeping() {
        let playing = np.isPlaying
        SharedState.shared.update { $0.playing = playing }
        let target: Int = playing ? settings.fps : min(settings.fps, 30)
        for v in metalViews + saverViews where v.preferredFramesPerSecond != target {
            v.preferredFramesPerSecond = target
        }
        updateWallpaperPause()
        turntableView?.set(image: coverStore.image, spinning: playing)
        if settings.saverMinutes > 0 && saverWindows.isEmpty && !systemAsleep {
            if idleSeconds() >= Double(settings.saverMinutes * 60) { showSaver() }
        }
    }

    private func applyMood(for t: TrackInfo) {
        guard np.track == t else { return }
        let wps: Double = lyrics.wordsPerSecond
        let m: Mood
        if wps <= 0 {
            m = .groove
        } else if wps < 1.3 {
            m = .calm
        } else if wps < 2.3 {
            m = .groove
        } else {
            m = .hype
        }
        settings.moodSeed = stableHash(t.artist + "|" + t.title)
        settings.mood = m
    }

    @objc private func screensChanged() {
        if !saverWindows.isEmpty { hideSaver() }
        buildWindows()
        buildTurntable()
    }
    @objc private func goSleep() {
        systemAsleep = true
        updateGalleryVisibility()
        updateWallpaperPause()
    }
    @objc private func wakeUp() {
        systemAsleep = false
        updateGalleryVisibility()
        updateWallpaperPause()
    }

    private func updateWallpaperPause() {
        for (w, v) in zip(wallpaperWindows, metalViews) {
            let paused = systemAsleep || !saverWindows.isEmpty || !w.occlusionState.contains(.visible)
            if v.isPaused != paused { v.isPaused = paused }
        }
        for (w, v) in wallVideos {
            v.isPaused = systemAsleep || !saverWindows.isEmpty || !w.occlusionState.contains(.visible)
        }
        for v in saverViews where v.isPaused != systemAsleep { v.isPaused = systemAsleep }
        saverVideos.forEach { $0.isPaused = systemAsleep }
    }

    private func configure(_ w: NSWindow, screen: NSScreen, level: NSWindow.Level) {
        w.setFrame(screen.frame, display: true)
        w.isReleasedWhenClosed = false
        w.level = level
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        w.ignoresMouseEvents = true
        w.hasShadow = false
    }

    private func makeWall(screen: NSScreen, gpu: GPU) -> WallView {
        WallView(screen: screen, gpu: gpu, scale: settings.hiRes ? screen.backingScaleFactor : 1, fps: settings.fps)
    }

    private func buildWindows() {
        metalViews.forEach { $0.stop() }
        wallVideos.forEach { $0.view.stop(); $0.window.close() }
        wallVideos = []
        (wallpaperWindows + lyricsWindows).forEach { $0.close() }
        wallpaperWindows = []
        metalViews = []
        lyricsWindows = []

        if settings.videoMode == 2, let url = settings.videoURL {
            for screen in NSScreen.screens {
                let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                configure(w, screen: screen, level: desktopLevel)
                w.isOpaque = true
                w.backgroundColor = .black
                w.delegate = self
                let v = LoopingVideoView(frame: NSRect(origin: .zero, size: screen.frame.size), url: url)
                w.contentView = v
                w.orderFrontRegardless()
                v.isPaused = systemAsleep
                wallVideos.append((w, v))
            }
        } else if let gpu {
            for screen in NSScreen.screens {
                let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                configure(w, screen: screen, level: desktopLevel)
                w.isOpaque = true
                w.backgroundColor = .black
                let v = makeWall(screen: screen, gpu: gpu)
                v.isPaused = systemAsleep
                w.delegate = self
                w.contentView = v
                w.orderFrontRegardless()
                wallpaperWindows.append(w)
                metalViews.append(v)
            }
        }
        if let main = NSScreen.main ?? NSScreen.screens.first {
            let w = NSWindow(contentRect: main.frame, styleMask: .borderless, backing: .buffered, defer: false)
            configure(w, screen: main, level: lyricsLevel)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.orderFrontRegardless()
            lyricsWindows = [w]
            showDesktopLyrics(saverWindows.isEmpty)
        }
    }

    private func showDesktopLyrics(_ on: Bool) {
        for w in lyricsWindows {
            if on, !(w.contentView is NSHostingView<LyricsView>) {
                w.contentView = NSHostingView(rootView: LyricsView(np: np, store: lyrics, settings: settings, cover: coverStore, clock: clock))
            } else if !on {
                w.contentView = NSView()
            }
        }
    }

    private func buildTurntable() {
        turntableView?.stop()
        turntableWindow?.close()
        turntableView = nil
        turntableWindow = nil
        guard settings.turntable > 0, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let side: CGFloat = 250
        let vf = screen.visibleFrame
        let x: CGFloat = settings.turntable == 1 ? vf.maxX - side - 20 : vf.minX + 20
        let y: CGFloat = vf.minY + 20
        let rect = NSRect(x: x, y: y, width: side, height: side)
        let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = false
        let v = TurntableView(frame: NSRect(origin: .zero, size: rect.size))
        v.onSeek = { [weak self] s in self?.np.seek(by: s) }
        v.onToggle = { [weak self] in self?.np.togglePlay() }
        v.set(image: coverStore.image, spinning: np.isPlaying)
        w.contentView = v
        w.orderFrontRegardless()
        turntableWindow = w
        turntableView = v
    }

    private func showSaver() {
        guard saverWindows.isEmpty, let gpu else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        saverShownAt = Date()
        let mainScreen = NSScreen.main ?? NSScreen.screens.first
        for screen in NSScreen.screens {
            let w = SaverWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.setFrame(screen.frame, display: true)
            w.level = .screenSaver
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.backgroundColor = .black
            w.isOpaque = true
            w.onUserAction = { [weak self] in self?.hideSaver() }

            let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            let film = settings.videoMode > 0 ? settings.videoURL : nil
            if let film {
                let v = LoopingVideoView(frame: container.bounds, url: film)
                v.autoresizingMask = [.width, .height]
                container.addSubview(v)
                saverVideos.append(v)
            } else {
                let v = makeWall(screen: screen, gpu: gpu)
                v.isPaused = false
                v.autoresizingMask = [.width, .height]
                container.addSubview(v)
                saverViews.append(v)
            }
            if screen == mainScreen {
                let root = film != nil ? AnyView(VideoClock())
                    : AnyView(SaverView(np: np, store: lyrics, settings: settings, cover: coverStore, clock: clock))
                let host = NSHostingView(rootView: root)
                host.frame = container.bounds
                host.autoresizingMask = [.width, .height]
                container.addSubview(host)
            }
            w.contentView = container
            w.makeKeyAndOrderFront(nil)
            saverWindows.append(w)
        }
        showDesktopLyrics(false)
        updateWallpaperPause()
        NSApp.activate()
        NSCursor.hide()
        saverActivity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled],
                                                              reason: "LyricWall screensaver")
        saverTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date().timeIntervalSince(self.saverShownAt) > 1.5 && idleSeconds() < 0.5 {
                    self.hideSaver()
                }
            }
        }
    }

    private func hideSaver() {
        guard !saverWindows.isEmpty else { return }
        saverTimer?.invalidate()
        saverTimer = nil
        saverViews.forEach { $0.stop() }
        saverVideos.forEach { $0.stop() }
        saverVideos = []
        saverWindows.forEach { $0.close() }
        saverWindows = []
        saverViews = []
        NSCursor.unhide()
        if let act = saverActivity { ProcessInfo.processInfo.endActivity(act) }
        saverActivity = nil
        showDesktopLyrics(true)
        updateWallpaperPause()
        previousApp?.activate(options: [])
        previousApp = nil
    }

    private func updateCover(for t: TrackInfo) async {
        var data = await np.artworkData()
        if data == nil {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard np.track == t else { return }
            data = await np.artworkData()
        }
        guard np.track == t else { return }
        let gpu = self.gpu
        let ready: (cover: CGImage, theme: Theme?)? = await Task.detached(priority: .userInitiated) {
            guard let data, let full = CoverColors.image(from: data) else { return nil }
            let small = CoverColors.scaled(full, side: 512) ?? full
            return (small, CoverColors.theme(from: small))
        }.value
        guard np.track == t else { return }
        guard let ready else {
            settings.coverTheme = nil
            coverStore.image = nil
            coverCG = nil
            gpu?.setCover(nil)
            turntableView?.set(image: nil, spinning: np.isPlaying)
            return
        }
        let small = ready.cover, theme = ready.theme
        await Task.detached(priority: .userInitiated) { gpu?.setCover(small) }.value
        guard np.track == t else { return }
        settings.coverTheme = theme
        if let key = t.sourceKey, let source = key.split(separator: "|").first {
            Logger(subsystem: "local.lyricwall.preview", category: "Playback")
                .notice("Artwork: \(String(source), privacy: .public); palette: \(theme != nil)")
        }
        let img = NSImage(cgImage: small, size: NSSize(width: 512, height: 512))
        coverStore.image = img
        coverCG = small
        if panel?.isShown == true { thumbs.refresh(gpu: gpu, theme: settings.theme, track: t.lyricsKey) }
        turntableView?.set(image: img, spinning: np.isPlaying)
        if settings.lockWallpaper { updateLockWallpaper(t) }
    }

    private func updateLockWallpaper(_ t: TrackInfo) {
        if settings.videoMode == 2 && settings.videoURL != nil { return }
        guard let cg = coverCG, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let px = CGSize(width: screen.frame.width * screen.backingScaleFactor,
                        height: screen.frame.height * screen.backingScaleFactor)
        let title = t.title
        let artist = t.artist
        Task {
            let url: URL? = await Task.detached(priority: .utility) {
                LockWallpaper.make(cover: cg, title: title, artist: artist, size: px)
            }.value
            guard let url, self.settings.lockWallpaper else { return }
            for s in NSScreen.screens {
                try? NSWorkspace.shared.setDesktopImageURL(url, for: s, options: [:])
            }
            LockWallpaper.cleanup(keeping: url)
        }
    }

    private func showVideoStill() {
        guard settings.videoMode == 2, let url = settings.videoURL, settings.lockWallpaper else { return }
        Task { @MainActor in
            guard let still = await VideoStill.make(from: url), settings.lockWallpaper else { return }
            for s in NSScreen.screens { try? NSWorkspace.shared.setDesktopImageURL(still, for: s, options: [:]) }
            LockWallpaper.cleanup(keeping: still)
        }
    }

    private func saveOriginalWallpapers() {
        let d = UserDefaults.standard
        if d.stringArray(forKey: "origWallpapers") != nil { return }
        let list: [String] = NSScreen.screens.map { s in
            let u = NSWorkspace.shared.desktopImageURL(for: s)?.absoluteString ?? ""
            return u.contains("LyricWall") ? "" : u
        }
        d.set(list, forKey: "origWallpapers")
    }

    private func restoreWallpapers() {
        let d = UserDefaults.standard
        guard let list = d.stringArray(forKey: "origWallpapers") else { return }
        for (i, s) in NSScreen.screens.enumerated() where i < list.count {
            if !list[i].isEmpty, let u = URL(string: list[i]) {
                try? NSWorkspace.shared.setDesktopImageURL(u, for: s, options: [:])
            }
        }
        if let first = list.first(where: { !$0.isEmpty }), let u = URL(string: first) {
            SystemWallpaper.restoreEverywhere(u)
        }
        d.removeObject(forKey: "origWallpapers")
    }

    private func permissionAlert(_ title: String, _ error: Error) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = tr("Открой Настройки → Конфиденциальность и безопасность → «Запись экрана и системного звука», включи LyricWall и перезапусти приложение.") + "\n\n(\(error.localizedDescription))"
        a.addButton(withTitle: tr("Открыть Настройки"))
        a.addButton(withTitle: tr("Позже"))
        NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startAudio() {
        let tap = audioTap
        Task { @MainActor in
            do {
                try await tap.start()
                SharedState.shared.update { $0.audioActive = true }
            } catch {
                self.settings.audioReactive = false
                SharedState.shared.update { $0.audioActive = false }
                self.permissionAlert(tr("Нужно разрешение на запись звука"), error)
            }
        }
    }

    private func startRecording(vertical: Bool) {
        guard !recorder.isRecording else { return }
        let rec = recorder
        Task { @MainActor in
            do {
                try await rec.start(vertical: vertical)
                self.recordStarted = Date()
                self.setStatusIcon(recording: true)
                self.recordTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(self.settings.clipSeconds))
                    if Task.isCancelled { return }
                    await self.finishRecording()
                }
            } catch {
                self.permissionAlert(tr("Не получилось начать запись"), error)
            }
        }
    }

    private func finishRecording() async {
        recordTask?.cancel()
        recordTask = nil
        let (url, err) = await recorder.stop()
        setStatusIcon(recording: false)
        if let url {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let a = NSAlert()
            a.messageText = tr("Клип не сохранился")
            a.informativeText = err ?? ""
            NSApp.activate()
            a.runModal()
        }
    }

    private func makePanel() -> NSPopover {
        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.contentSize = NSSize(width: ControlPanel.size.width, height: ControlPanel.size.height)
        p.contentViewController = NSHostingController(rootView: ControlPanel(np: np, lyrics: lyrics, settings: settings, cover: coverStore, thumbs: thumbs, actions: panelActions()))
        return p
    }

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { return showQuickMenu() }
        guard let button = statusItem.button else { return }
        if let panel, panel.isShown { return panel.performClose(nil) }
        let p = makePanel()
        panel = p
        thumbs.refresh(gpu: gpu, theme: settings.theme, track: np.track?.lyricsKey ?? "")
        NSApp.activate()
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        p.contentViewController?.view.window?.makeKey()
    }

    private func showQuickMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ sel: Selector, on: Bool = false) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            i.target = self
            i.state = on ? .on : .off
            menu.addItem(i)
        }
        add(tr("Показывать текст"), #selector(quickLyrics), on: settings.showLyrics)
        add(tr("Запустить заставку"), #selector(quickSaver))
        add(tr("Галерея стилей…"), #selector(showStyleGallery))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: tr("Выйти"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }
    @objc private func quickLyrics() { settings.showLyrics.toggle() }
    @objc private func quickSaver() { showSaver() }

    private func closing(_ run: @escaping () -> Void) -> () -> Void {
        { [weak self] in
            self?.panel?.performClose(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: run)
        }
    }

    private func panelActions() -> PanelActions {
        var a = PanelActions()
        a.setAutoMood = { [weak self] on in
            guard let self else { return }
            settings.autoMood = on
            if on, settings.mood == nil, let t = np.track { applyMood(for: t) }
        }
        a.setWordAnim = { [weak self] v in
            guard let self else { return }
            settings.wordAnim = v
            settings.autoMood = false
            settings.moodStyle = false
            if settings.lyricsStyle != .words { settings.lyricsStyle = .words }
        }
        a.setLineAnim = { [weak self] v in
            guard let self else { return }
            settings.lineAnim = v
            settings.autoMood = false
            settings.moodStyle = false
            if ![LyricsStyle.single, .karaoke, .stack, .collage].contains(settings.lyricsStyle) { settings.lyricsStyle = .single }
        }
        a.setTurntable = { [weak self] v in self?.settings.turntable = v; self?.buildTurntable() }
        a.setFPS = { [weak self] v in self?.settings.fps = v; self?.tickHousekeeping() }
        a.setHiRes = { [weak self] v in self?.settings.hiRes = v; self?.buildWindows() }
        a.setOnTop = { [weak self] v in
            guard let self else { return }
            settings.lyricsOnTop = v
            lyricsWindows.forEach { $0.level = self.lyricsLevel }
        }
        a.loginEnabled = { SMAppService.mainApp.status == .enabled }
        a.setLogin = { [weak self] v in self?.setLogin(v); self?.settings.objectWillChange.send() }
        a.setWeather = { [weak self] v in
            guard let self else { return }
            settings.weatherOn = v
            weather.configure(enabled: v && !settings.weatherCity.isEmpty, city: settings.weatherCity)
        }
        a.setAudio = { [weak self] v in
            guard let self else { return }
            settings.audioReactive = v
            if v { startAudio() } else { audioTap.stop() }
        }
        a.testFlash = { SharedState.shared.update { $0.flashKick += 1 } }
        a.setVideoMode = { [weak self] mode in
            guard let self else { return }
            if mode > 0 && settings.videoURL == nil { return closing { self.chooseVideo() }() }
            applyVideo(mode)
        }
        a.chooseVideo = closing { [weak self] in self?.chooseVideo() }
        a.chooseLyrics = closing { [weak self] in self?.chooseLyrics() }
        a.removeLyrics = { [weak self] in self?.removeLyrics() }
        a.reloadLyrics = { [weak self] in self?.reloadLyrics(fresh: true) }
        a.setLockCover = { [weak self] v in self?.setLockCover(v) }
        a.startSaver = closing { [weak self] in self?.showSaver() }
        a.setTouchBar = { [weak self] v in self?.settings.touchBar = v; self?.touchBarLyrics?.setEnabled(v) }
        a.setTouchBarWidth = { [weak self] v in self?.settings.tbWidth = v; self?.touchBarLyrics?.reload() }
        a.record = { [weak self] vertical in self?.closing { self?.startRecording(vertical: vertical) }() }
        a.isRecording = { [weak self] in self?.recorder.isRecording == true }
        a.stopRecording = { [weak self] in Task { @MainActor in await self?.finishRecording() } }
        a.openClips = closing {
            let dir = Recorder.folder
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }
        a.openGallery = closing { [weak self] in self?.showStyleGallery() }
        a.installExtension = closing { [weak self] in self?.showExtensionHelp() }
        a.openYandex = closing { [weak self] in self?.openYandexAccess() }
        a.openAutomation = closing { [weak self] in self?.openAutomation() }
        a.quit = { NSApp.terminate(nil) }
        return a
    }

    @objc private func showStyleGallery() {
        if let galleryWindow {
            galleryWindow.deminiaturize(nil)
            galleryWindow.makeKeyAndOrderFront(nil)
            NSApp.activate()
            updateGalleryVisibility()
            return
        }
        guard let gpu else { return }
        let frame = NSRect(x: 0, y: 0, width: 1020, height: 745)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tr("Галерея LyricWall")
        window.minSize = NSSize(width: 740, height: 540)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: LyricGallery(gpu: gpu, nowPlaying: np, clock: clock,
                                                                  store: lyrics, settings: settings,
                                                                  activity: galleryActivity))
        galleryWindow = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        updateGalleryVisibility()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === galleryWindow {
            updateGalleryVisibility()
        } else {
            updateWallpaperPause()
        }
    }

    private func updateGalleryVisibility() {
        galleryActivity.isVisible = !systemAsleep && galleryWindow?.occlusionState.contains(.visible) == true
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === galleryWindow {
            galleryWindow = nil
            updateGalleryVisibility()
        }
    }

    @objc private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        panel.message = tr("Выбери видео для заставки и обоев (MP4 или MOV)")
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.videoPath = url.path
        applyVideo(settings.videoMode == 0 ? 2 : settings.videoMode)
    }
    private func chooseLyrics() {
        guard let track = np.track else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]
        panel.message = "\(track.artist) — \(track.title)"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try LyricsLibrary.add(url, for: track) } catch { return showLyricsError(error) }
        reloadLyrics()
    }
    private func removeLyrics() {
        guard let track = np.track else { return }
        do { try LyricsLibrary.removeMine(track) } catch { return showLyricsError(error) }
        reloadLyrics()
    }
    private func reloadLyrics(fresh: Bool = false) {
        guard let track = np.track else { return }
        Task { @MainActor in
            await lyrics.load(for: track, fresh: fresh)
            applyMood(for: track)
        }
    }
    private func showLyricsError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = tr("Не получилось с файлом текста")
        alert.informativeText = error.localizedDescription
        NSApp.activate()
        alert.runModal()
    }
    private func applyVideo(_ mode: Int) {
        settings.videoMode = mode
        buildWindows()
        showVideoStill()
        if mode != 2, settings.lockWallpaper, let t = np.track { updateLockWallpaper(t) }
    }
    private func setLockCover(_ on: Bool) {
        guard on != settings.lockWallpaper else { return }
        settings.lockWallpaper = on
        guard on else { return restoreWallpapers() }
        saveOriginalWallpapers()
        showVideoStill()
        if let t = np.track { updateLockWallpaper(t) }
    }
    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            let a = NSAlert()
            a.messageText = tr("Не получилось изменить автозапуск")
            a.informativeText = tr("Перенеси LyricWall.app в папку «Программы» и попробуй ещё раз.") + "\n\n\(error.localizedDescription)"
            a.runModal()
        }
    }
    private func showExtensionHelp() {
        let a = NSAlert()
        do {
            let folder = try ExtensionFiles.install()
            NSWorkspace.shared.activateFileViewerSelecting([folder])
            a.messageText = tr("Расширение для YouTube")
            a.informativeText = tr("Chrome, Яндекс Браузер, Edge, Opera, Brave:") + "\n" + tr("1. Открой страницу chrome://extensions.") + "\n"
                + tr("2. Включи «Режим разработчика».") + "\n" + tr("3. Нажми «Загрузить распакованное расширение» и выбери папку Browser Extension, она открыта в Finder.") + "\n\n"
                + tr("Firefox: about:debugging → Этот Firefox → Загрузить временное дополнение → файл manifest.json из той же папки.")
            a.addButton(withTitle: tr("Понятно"))
            a.addButton(withTitle: tr("Скопировать chrome://extensions"))
        } catch {
            a.messageText = tr("Не удалось подготовить расширение")
            a.informativeText = error.localizedDescription
        }
        NSApp.activate()
        if a.runModal() == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("chrome://extensions", forType: .string)
        }
    }

    @objc private func openYandexAccess() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(prompt) { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openAutomation() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}

@main
struct LyricWallMain {
    static func main() {
        if BrowserBridge.isOldHostLaunch(CommandLine.arguments) { return }
        BrowserBridge.removeOldHost()
        if ExtensionFiles.isInstalled { try? ExtensionFiles.install() }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
