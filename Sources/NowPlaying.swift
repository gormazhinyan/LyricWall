import Foundation
import AppKit
import ApplicationServices
import OSLog

struct TrackInfo: Sendable {
    let title: String
    let artist: String
    let album: String
    let duration: Double
    var sourceKey: String? = nil
    var artworkPage: URL? = nil
    var lyricsKey: String { sourceKey ?? "\(artist)|\(title)" }
}

extension TrackInfo: Equatable {
    static func == (a: TrackInfo, b: TrackInfo) -> Bool {
        a.lyricsKey == b.lyricsKey && a.title == b.title && a.artist == b.artist
    }
}

struct Candidate: Sendable {
    let playerID: String
    let track: TrackInfo
    let playing: Bool
    let position: Double
    let at: Date
    var rate: Double = 1
}

struct PollResult: Sendable {
    var candidates: [Candidate] = []
    var denied = false
    var status = ""
}

struct NotifResult: Sendable {
    let playerID: String
    let track: TrackInfo?
    let playing: Bool
    let position: Double?
}

enum OSA {
    struct Output: Sendable {
        var text: String?
        var denied = false
        var error: String?
    }

    static func run(_ source: String, timeout: Double) -> Output {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
        } catch {
            return Output(text: nil, denied: false, error: error.localizedDescription)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if p.isRunning {
            p.terminate()
            return Output(text: nil, denied: false, error: "timeout")
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8) ?? ""
        if p.terminationStatus != 0 {
            let denied = errText.contains("-1743") || errText.lowercased().contains("not authorized")
            return Output(text: nil, denied: denied, error: errText)
        }
        var text = String(data: outData, encoding: .utf8) ?? ""
        while text.hasSuffix("\n") { text.removeLast() }
        return Output(text: text, denied: false, error: nil)
    }
}

enum ArtResult: Sendable {
    case data(Data)
    case url(URL)
    case none
}

struct PlayerDef: Sendable {
    let bundleID: String
    let name: String
    let appName: String
    let durationInMs: Bool
    var script: String {
        """
        tell application "\(appName)"
            if player state is stopped then return "STOPPED"
            set t to current track
            return (player state as text) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & ((duration of t) as text) & linefeed & ((player position) as text)
        end tell
        """
    }
}

@MainActor
final class NowPlaying: ObservableObject {
    @Published private(set) var track: TrackInfo?
    @Published private(set) var isPlaying = false
    @Published private(set) var message: String?
    private(set) var playerID: String?
    private(set) var status: String = tr("Жду плеер…")

    var onTrackChange: ((TrackInfo) -> Void)?

    private var basePosition: Double = 0
    private var baseDate = Date()
    private var playbackRate = 1.0
    private var timer: Timer?
    private var busy = false
    private var bridgesBusy = false
    private var nativeResult = PollResult()
    private var browserResult: Candidate?
    private var browserStatus = ""
    private var yandexResult: Candidate?
    private var yandexStatus = ""
    private var playStarts: [String: Date] = [:]
    private var previouslyPlaying: Set<String> = []
    private var seekLock = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private let queue = DispatchQueue(label: "lyricwall.nowplaying")
    private let bridgeQueue = DispatchQueue(label: "lyricwall.playback-bridges")
    private let logger = Logger(subsystem: "local.lyricwall.preview", category: "Playback")

    private let players: [PlayerDef] = [
        PlayerDef(bundleID: "com.apple.Music", name: "Music", appName: "Music", durationInMs: false),
        PlayerDef(bundleID: "com.spotify.client", name: "Spotify", appName: "Spotify", durationInMs: true),
    ]

    func position(at date: Date) -> Double {
        isPlaying ? basePosition + date.timeIntervalSince(baseDate) * playbackRate : basePosition
    }

    func start() {
        let dnc = DistributedNotificationCenter.default()
        let musicObs = dnc.addObserver(forName: NSNotification.Name("com.apple.Music.playerInfo"),
                                       object: nil, queue: .main) { [weak self] n in
            let r = NowPlaying.fromNotification(n.userInfo, id: "com.apple.Music",
                                                durationKey: "Total Time", positionKey: nil)
            MainActor.assumeIsolated { self?.applyNotification(r) }
        }
        let spotifyObs = dnc.addObserver(forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
                                         object: nil, queue: .main) { [weak self] n in
            let r = NowPlaying.fromNotification(n.userInfo, id: "com.spotify.client",
                                                durationKey: "Duration", positionKey: "Playback Position")
            MainActor.assumeIsolated { self?.applyNotification(r) }
        }
        observers = [musicObs, spotifyObs]

        BrowserBridge.shared.onChange = { [weak self] in
            Task { @MainActor [weak self] in
                self?.readBrowser()
                self?.applyCombined()
            }
        }
        BrowserBridge.shared.start()
        poll()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    nonisolated static func fromNotification(_ info: [AnyHashable: Any]?, id: String,
                                             durationKey: String, positionKey: String?) -> NotifResult {
        let dict = info ?? [:]
        let state = (dict["Player State"] as? String ?? "").lowercased()
        let name = dict["Name"] as? String ?? ""
        if state == "stopped" || name.isEmpty {
            return NotifResult(playerID: id, track: nil, playing: false, position: nil)
        }
        let artist = dict["Artist"] as? String ?? ""
        let album = dict["Album"] as? String ?? ""
        let durMs: Double = (dict[durationKey] as? NSNumber)?.doubleValue ?? 0
        var pos: Double?
        if let key = positionKey, let n = dict[key] as? NSNumber { pos = n.doubleValue }
        let t = TrackInfo(title: name, artist: artist, album: album, duration: durMs / 1000.0)
        return NotifResult(playerID: id, track: t, playing: state == "playing", position: pos)
    }

    private func applyNotification(_ r: NotifResult) {
        let now = Date()
        guard let t = r.track else {
            if playerID == r.playerID || playerID == nil {
                if track != nil { track = nil }
                if isPlaying { isPlaying = false }
            }
            return
        }
        let changed: Bool = t != track
        playbackRate = 1
        if changed {
            basePosition = r.position ?? 0
            baseDate = now
        } else if let p = r.position {
            basePosition = p
            baseDate = now
        } else if r.playing != isPlaying {
            basePosition = position(at: now)
            baseDate = now
        }
        playerID = r.playerID
        if r.playing != isPlaying { isPlaying = r.playing }
        if message != nil { message = nil }
        if changed {
            track = t
            onTrackChange?(t)
        }
        poll()
    }

    private func poll() {
        let apps = NSWorkspace.shared.runningApplications
        let running = Dictionary(apps.compactMap { app in app.bundleIdentifier.map { ($0, app.processIdentifier) } }, uniquingKeysWith: { a, _ in a })
        let yandexPID = apps.first { $0.bundleIdentifier == YandexPlayback.bundleID }?.processIdentifier
        let list = players
        if !busy {
            busy = true
            queue.async { [weak self] in
                let r = NowPlaying.query(players: list, running: running)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.busy = false
                    self.nativeResult = r
                    self.applyCombined()
                }
            }
        }
        readBrowser()
        if yandexPID == nil {
            yandexResult = nil
            yandexStatus = ""
        }
        applyCombined()
        guard let yandexPID, !bridgesBusy else { return }
        bridgesBusy = true
        bridgeQueue.async { [weak self] in
            let trusted = AXIsProcessTrusted()
            let yandex = trusted ? YandexPlayback.candidate(process: yandexPID) : nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.bridgesBusy = false
                if let yandex { self.yandexResult = yandex }
                if !trusted { self.yandexResult = nil }
                self.yandexStatus = trusted ? tr("Яндекс Музыка: жду открытый плеер")
                    : tr("Яндекс Музыка: нужен Универсальный доступ")
                self.applyCombined()
            }
        }
    }

    private func readBrowser() {
        browserResult = BrowserBridge.shared.candidate()
        browserStatus = browserResult != nil ? "YouTube: OK" : (BrowserBridge.shared.isConnected ? tr("YouTube: жду песню") : "")
    }

    private func applyCombined() {
        var result = nativeResult
        if let browserResult { result.candidates.append(browserResult) }
        if let yandexResult, abs(yandexResult.at.timeIntervalSinceNow) < 4.5 {
            result.candidates.append(yandexResult)
            result.status = [result.status, browserStatus, tr("Яндекс Музыка")].filter { !$0.isEmpty }.joined(separator: " · ")
        } else {
            result.status = [result.status, browserStatus, yandexStatus].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        apply(result)
    }

    nonisolated static func query(players: [PlayerDef], running: [String: pid_t]) -> PollResult {
        var res = PollResult()
        var parts: [String] = []
        for p in players {
            guard let pid = running[p.bundleID] else { continue }
            do {
                switch try PlayerEvents.ask(pid: pid, durationInMs: p.durationInMs) {
                case .stopped:
                    parts.append("\(p.name): " + tr("остановлен"))
                case let .song(track, playing, position, at):
                    res.candidates.append(Candidate(playerID: p.bundleID, track: track, playing: playing, position: position, at: at))
                    parts.append("\(p.name): OK")
                }
                continue
            } catch PlayerEvents.Failure.denied {
                res.denied = true
                parts.append("\(p.name): " + tr("нет доступа"))
                continue
            } catch {}
            let out = OSA.run(p.script, timeout: 30)
            let answeredAt = Date().addingTimeInterval(-0.02)
            if out.denied {
                res.denied = true
                parts.append("\(p.name): " + tr("нет доступа"))
                continue
            }
            guard let s = out.text else {
                parts.append("\(p.name): " + tr("ошибка"))
                continue
            }
            if s == "STOPPED" {
                parts.append("\(p.name): " + tr("остановлен"))
                continue
            }
            if let c = parse(s, ms: p.durationInMs, id: p.bundleID, at: answeredAt) {
                res.candidates.append(c)
                parts.append("\(p.name): OK")
            } else {
                parts.append("\(p.name): " + tr("не понял ответ"))
            }
        }
        res.status = parts.isEmpty ? tr("Music и Spotify не запущены") : parts.joined(separator: " · ")
        return res
    }

    nonisolated static func parse(_ s: String, ms: Bool, id: String, at: Date) -> Candidate? {
        let parts = s.components(separatedBy: CharacterSet(charactersIn: "\n\r"))
        guard parts.count >= 6 else { return nil }
        func num(_ x: String) -> Double {
            let clean = x.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
            return Double(clean) ?? 0
        }
        var dur: Double = num(parts[4])
        if ms { dur /= 1000 }
        let info = TrackInfo(title: parts[1], artist: parts[2], album: parts[3], duration: dur)
        let state = parts[0].lowercased()
        return Candidate(playerID: id, track: info, playing: state == "playing", position: num(parts[5]), at: at)
    }

    private func apply(_ r: PollResult) {
        if status != r.status {
            status = r.status
            logger.notice("\(r.status, privacy: .public)")
        }
        let playing = r.candidates.filter(\.playing)
        let currentPlaying = Set(playing.map(\.playerID))
        for candidate in playing where !previouslyPlaying.contains(candidate.playerID) {
            playStarts[candidate.playerID] = candidate.at
        }
        previouslyPlaying = currentPlaying
        let chosen = playing.max {
            (playStarts[$0.playerID] ?? .distantPast) < (playStarts[$1.playerID] ?? .distantPast)
        }
            ?? r.candidates.first(where: { $0.playerID == playerID })
            ?? r.candidates.first
        if chosen == nil {
            let newMessage: String? = r.denied && track == nil
                ? tr("Нет доступа к плееру. Разреши LyricWall в Настройках → Конфиденциальность → Автоматизация")
                : nil
            if newMessage != message { message = newMessage }
            if !busy && !r.denied && r.candidates.isEmpty && !r.status.contains(tr("ошибка")) {
                if track != nil { track = nil }
                if isPlaying { isPlaying = false }
            }
            return
        }
        guard let c = chosen else { return }
        if message != nil { message = nil }
        if Date().timeIntervalSince(seekLock) < 2.0 { return }
        let at: Date = c.at
        let predicted = position(at: at)
        let changed: Bool = c.track != track
        let tolerance = c.playerID == YandexPlayback.bundleID ? 1.2 : c.playerID == BrowserBridge.playerID ? 0.35 : 0.25
        if changed || c.playerID != playerID || c.rate != playbackRate || c.playing != isPlaying || abs(predicted - c.position) > tolerance {
            basePosition = c.position
            baseDate = at
        }
        if c.playing != isPlaying { isPlaying = c.playing }
        if playerID != c.playerID { logger.notice("Selected source: \(c.playerID, privacy: .public)") }
        playbackRate = c.rate
        playerID = c.playerID
        if changed {
            track = c.track
            onTrackChange?(c.track)
        }
    }

    private var appName: String? {
        guard let pid = playerID else { return nil }
        return players.first(where: { $0.bundleID == pid })?.appName
    }

    private var isBrowser: Bool { playerID == BrowserBridge.playerID }

    func seek(by x: Double) {
        guard appName != nil || isBrowser, track != nil else { return }
        let now = Date()
        let dur: Double = track?.duration ?? 0
        var target: Double = max(0, position(at: now) + x)
        if dur > 1 { target = min(target, dur - 0.5) }
        basePosition = target
        baseDate = now
        seekLock = now
        guard let app = appName else { return BrowserBridge.shared.send(BrowserCommand(type: "seek", to: target)) }
        let value = String(format: "%.2f", target)
        let src = "tell application \"\(app)\" to set player position to \(value)"
        queue.async {
            _ = OSA.run(src, timeout: 5)
        }
    }

    func togglePlay() { runPlayerCommand("playpause") }

    func nextTrack() { runPlayerCommand("next track") }
    func previousTrack() { runPlayerCommand("previous track") }

    private func runPlayerCommand(_ cmd: String) {
        guard let app = appName else {
            let names = ["playpause": "toggle", "next track": "next", "previous track": "previous"]
            if isBrowser, let name = names[cmd] { BrowserBridge.shared.send(BrowserCommand(type: name)) }
            return
        }
        let src = "tell application \"\(app)\" to \(cmd)"
        queue.async { [weak self] in
            _ = OSA.run(src, timeout: 5)
            guard let strong = self else { return }
            Task { @MainActor in strong.poll() }
        }
    }

    func artworkData() async -> Data? {
        guard let pid = playerID, let track else { return nil }
        if pid == BrowserBridge.playerID, let page = track.artworkPage { return await PlaybackArtwork.image(at: page) }
        if pid == BrowserBridge.playerID, let key = track.sourceKey, key.hasPrefix("youtube|") {
            let id = key.dropFirst("youtube|".count)
            if let url = URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") {
                return await PlaybackArtwork.image(at: url)
            }
        }
        if pid == YandexPlayback.bundleID, let page = track.artworkPage {
            return await PlaybackArtwork.yandexImage(on: page)
        }
        guard players.contains(where: { $0.bundleID == pid }) else { return nil }
        let q = queue
        let art: ArtResult = await withCheckedContinuation { cont in
            q.async { cont.resume(returning: NowPlaying.queryArtwork(pid)) }
        }
        switch art {
        case .data(let d):
            return d
        case .url(let u):
            return try? await URLSession.shared.data(from: u).0
        case .none:
            return nil
        }
    }

    nonisolated static func queryArtwork(_ pid: String) -> ArtResult {
        if pid == "com.spotify.client" {
            let out = OSA.run("tell application \"Spotify\" to return artwork url of current track", timeout: 8)
            if let s = out.text, s.hasPrefix("http"), let u = URL(string: s) { return .url(u) }
            return .none
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lyricwall-artwork.bin")
        try? FileManager.default.removeItem(at: file)
        let path = file.path.replacingOccurrences(of: "\"", with: "\\\"")
        let src = """
        tell application "Music"
            try
                set d to raw data of artwork 1 of current track
            on error
                return "NONE"
            end try
        end tell
        set f to open for access (POSIX file "\(path)") with write permission
        try
            set eof f to 0
            write d to f
        end try
        close access f
        return "OK"
        """
        let out = OSA.run(src, timeout: 8)
        guard out.text == "OK", let d = try? Data(contentsOf: file), d.count > 100 else { return .none }
        return .data(d)
    }
}
