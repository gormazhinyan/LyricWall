import Foundation
import AppKit
import ScreenCaptureKit
import CoreMedia
import AVFoundation

struct GeoResponse: Decodable {
    struct Place: Decodable {
        let name: String
        let latitude: Double
        let longitude: Double
    }
    let results: [Place]?
}

struct ForecastResponse: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double?
        let weather_code: Int?
        let is_day: Int?
    }
    let current: Current?
}

@MainActor
final class WeatherService {
    private(set) var label: String = ""
    private var timer: Timer?
    private var city: String = ""
    private var enabled = false

    nonisolated static func kind(for code: Int) -> Int32 {
        switch code {
        case 0, 1: return 1
        case 2, 3: return 2
        case 45, 48: return 6
        case 51...67, 80...82: return 3
        case 71...77, 85, 86: return 4
        case 95...99: return 5
        default: return 2
        }
    }

    nonisolated static func title(_ k: Int32) -> String {
        switch k {
        case 1: return tr("ясно")
        case 2: return tr("облачно")
        case 3: return tr("дождь")
        case 4: return tr("снег")
        case 5: return tr("гроза")
        case 6: return tr("туман")
        default: return ""
        }
    }

    func configure(enabled: Bool, city: String) {
        self.enabled = enabled
        self.city = city
        timer?.invalidate()
        timer = nil
        if !enabled || city.isEmpty {
            label = city.isEmpty && enabled ? tr("Укажи город") : ""
            SharedState.shared.update { $0.weather = 0 }
            return
        }
        Task { await refresh() }
        let t = Timer(timeInterval: 15 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.refresh() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() async {
        guard enabled, !city.isEmpty else { return }
        label = tr("Загружаю погоду…")
        let name = city
        do {
            let (place, kind, temp, day) = try await WeatherService.fetch(city: name)
            guard enabled, city == name else { return }
            SharedState.shared.update { s in
                s.weather = kind
                s.isDay = day ? 1 : 0
            }
            label = "\(place): \(Int(temp.rounded()))°, \(WeatherService.title(kind))"
        } catch {
            label = tr("Погода:") + " \(error.localizedDescription)"
            SharedState.shared.update { $0.weather = 0 }
        }
    }

    nonisolated static func fetch(city: String) async throws -> (String, Int32, Double, Bool) {
        guard var g = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search") else {
            throw LWError(tr("неверный адрес"))
        }
        g.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "1"),
                        URLQueryItem(name: "language", value: Language.isEnglish ? "en" : "ru"), URLQueryItem(name: "format", value: "json")]
        guard let gu = g.url else { throw LWError(tr("неверный адрес")) }
        let (gd, _) = try await URLSession.shared.data(from: gu)
        let geo = try JSONDecoder().decode(GeoResponse.self, from: gd)
        guard let p = geo.results?.first else { throw LWError(tr("Город не найден:") + " \(city)") }

        guard var f = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else {
            throw LWError(tr("неверный адрес"))
        }
        f.queryItems = [URLQueryItem(name: "latitude", value: String(p.latitude)),
                        URLQueryItem(name: "longitude", value: String(p.longitude)),
                        URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day")]
        guard let fu = f.url else { throw LWError(tr("неверный адрес")) }
        let (fd, _) = try await URLSession.shared.data(from: fu)
        let fc = try JSONDecoder().decode(ForecastResponse.self, from: fd)
        guard let cur = fc.current else { throw LWError(tr("нет данных")) }
        let k = kind(for: cur.weather_code ?? 2)
        return (p.name, k, cur.temperature_2m ?? 0, (cur.is_day ?? 1) == 1)
    }
}

@MainActor
final class Recorder {
    private var box: Any?

    static var isSupported: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("LyricWall", isDirectory: true)
    }

    var isRecording: Bool {
        if #available(macOS 15.0, *) { return (box as? ClipRecorder)?.isRecording == true }
        return false
    }

    func start(vertical: Bool) async throws {
        guard #available(macOS 15.0, *) else { throw LWError(tr("Запись клипа работает на macOS 15 и новее.")) }
        let clip = box as? ClipRecorder ?? ClipRecorder()
        box = clip
        _ = try await clip.start(vertical: vertical)
    }

    func stop() async -> (URL?, String?) {
        guard #available(macOS 15.0, *), let clip = box as? ClipRecorder else { return (nil, tr("Запись не идёт")) }
        return await clip.stop()
    }
}

@available(macOS 15.0, *)
final class ClipRecorder: NSObject, SCRecordingOutputDelegate, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private let lock = NSLock()
    private var finished = false
    private var failure: String?
    private let queue = DispatchQueue(label: "lyricwall.clip")
    private(set) var url: URL?

    var isRecording: Bool { stream != nil }

    func start(vertical: Bool) async throws -> URL {
        if stream != nil { throw LWError(tr("Запись уже идёт")) }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first else {
            throw LWError(tr("Не найден дисплей"))
        }
        let myPID = ProcessInfo.processInfo.processIdentifier
        let mine: [SCWindow] = content.windows.filter { w in
            w.owningApplication?.processID == myPID && w.windowLayer < 20
        }
        if mine.isEmpty { throw LWError(tr("Не нашёл окна обоев для записи")) }
        let filter = SCContentFilter(display: display, including: mine)

        let cfg = SCStreamConfiguration()
        let W = CGFloat(display.width)
        let H = CGFloat(display.height)
        if vertical {
            let cw: CGFloat = min(W, H * 9.0 / 16.0)
            cfg.sourceRect = CGRect(x: (W - cw) / 2, y: 0, width: cw, height: H)
            cfg.width = 1080
            cfg.height = 1920
        } else {
            cfg.width = 1920
            let h: Int = Int(1920.0 * H / max(W, 1))
            cfg.height = h - (h % 2)
        }
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        cfg.showsCursor = false
        cfg.capturesAudio = true
        cfg.sampleRate = 48000
        cfg.channelCount = 2
        cfg.excludesCurrentProcessAudio = true
        cfg.queueDepth = 6

        let dir = Recorder.folder
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let file = dir.appendingPathComponent("clip-\(df.string(from: Date()))\(vertical ? "-9x16" : "").mp4")

        let rc = SCRecordingOutputConfiguration()
        rc.outputURL = file
        rc.outputFileType = .mp4
        rc.videoCodecType = .h264
        let ro = SCRecordingOutput(configuration: rc, delegate: self)

        resetState()

        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try s.addRecordingOutput(ro)
        try await s.startCapture()
        stream = s
        output = ro
        url = file
        return file
    }

    func stop() async -> (URL?, String?) {
        guard let s = stream else { return (nil, tr("Запись не идёт")) }
        stream = nil
        do {
            try await s.stopCapture()
        } catch {
        }
        for _ in 0..<40 {
            let (done, f) = readState()
            if done || f != nil { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let fail = readState().1
        output = nil
        let file = url
        if let file, FileManager.default.fileExists(atPath: file.path) {
            return (file, nil)
        }
        return (nil, fail ?? tr("Файл не сохранился"))
    }

    private func resetState() {
        lock.lock()
        finished = false
        failure = nil
        lock.unlock()
    }

    private func readState() -> (Bool, String?) {
        lock.lock()
        defer { lock.unlock() }
        return (finished, failure)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock()
        if failure == nil { failure = error.localizedDescription }
        lock.unlock()
    }

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {}

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        lock.lock()
        finished = true
        lock.unlock()
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        lock.lock()
        failure = error.localizedDescription
        lock.unlock()
    }
}
