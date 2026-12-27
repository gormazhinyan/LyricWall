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
    static let lengths = [10, 15, 30, 60]
    private let clip = ClipRecorder()

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("LyricWall", isDirectory: true)
    }

    var isRecording: Bool { clip.isRecording }
    func start(vertical: Bool) async throws { try await clip.start(vertical: vertical) }
    func stop() async -> (URL?, String?) { await clip.stop() }
}

final class ClipRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "lyricwall.clip", qos: .userInitiated)
    private var picture: SCStream?
    private var sound: SCStream?
    private var writer: AVAssetWriter?
    private var frames: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var began: CMTime?
    private var lastFrame = CMTime.zero
    private var failure: String?
    private var active = false

    var isRecording: Bool { active }

    func start(vertical: Bool) async throws {
        if active { throw LWError(tr("Запись уже идёт")) }
        active = true
        do { try await open(vertical: vertical) } catch {
            await close()
            queue.sync { writer?.cancelWriting(); writer = nil }
            active = false
            throw error
        }
    }

    private func open(vertical: Bool) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first else {
            throw LWError(tr("Не найден дисплей"))
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let mine = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer < 20 }
        if mine.isEmpty { throw LWError(tr("Не нашёл окна обоев для записи")) }

        let cfg = SCStreamConfiguration()
        let w = CGFloat(display.width)
        let h = CGFloat(display.height)
        if vertical {
            let cut = min(w, h * 9 / 16)
            cfg.sourceRect = CGRect(x: (w - cut) / 2, y: 0, width: cut, height: h)
            cfg.width = 1080
            cfg.height = 1920
        } else {
            cfg.width = 1920
            cfg.height = Int(1920 * h / max(w, 1)) / 2 * 2
        }
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        cfg.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        cfg.showsCursor = false
        cfg.queueDepth = 8

        let hear = SCStreamConfiguration()
        hear.capturesAudio = true
        hear.excludesCurrentProcessAudio = true
        hear.sampleRate = 48_000
        hear.channelCount = 2
        hear.width = 2
        hear.height = 2
        hear.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        try FileManager.default.createDirectory(at: Recorder.folder, withIntermediateDirectories: true)
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let file = Recorder.folder.appendingPathComponent("clip-\(df.string(from: Date()))\(vertical ? "-9x16" : "").mp4")
        let out = try AVAssetWriter(outputURL: file, fileType: .mp4)
        out.shouldOptimizeForNetworkUse = true
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: cfg.width, AVVideoHeightKey: cfg.height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000, AVVideoExpectedSourceFrameRateKey: 30,
                                              AVVideoMaxKeyFrameIntervalKey: 60, AVVideoAllowFrameReorderingKey: false]])
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
        for input in [v, a] {
            input.expectsMediaDataInRealTime = true
            guard out.canAdd(input) else { throw LWError(tr("Файл не сохранился")) }
            out.add(input)
        }
        guard out.startWriting() else { throw out.error ?? LWError(tr("Файл не сохранился")) }
        queue.sync {
            writer = out
            frames = v
            audio = a
            began = nil
            lastFrame = .zero
            failure = nil
        }

        let listen = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: hear, delegate: self)
        try listen.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await listen.startCapture()
        sound = listen
        let watch = SCStream(filter: SCContentFilter(display: display, including: mine), configuration: cfg, delegate: self)
        try watch.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await watch.startCapture()
        picture = watch
    }

    private func close() async {
        try? await picture?.stopCapture()
        try? await sound?.stopCapture()
        picture = nil
        sound = nil
    }

    func stop() async -> (URL?, String?) {
        guard active else { return (nil, tr("Запись не идёт")) }
        await close()
        let (out, fail) = queue.sync { () -> (AVAssetWriter?, String?) in
            let out = writer
            writer = nil
            frames?.markAsFinished()
            audio?.markAsFinished()
            return (began == nil ? nil : out, failure)
        }
        active = false
        guard let out else { return (nil, fail ?? tr("Файл не сохранился")) }
        await out.finishWriting()
        return out.status == .completed ? (out.outputURL, nil) : (nil, out.error?.localizedDescription ?? tr("Файл не сохранился"))
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let writer, writer.status == .writing, sample.isValid else { return }
        let time = sample.presentationTimeStamp
        if type == .screen {
            guard let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete, sample.imageBuffer != nil else { return }
            if began == nil {
                writer.startSession(atSourceTime: time)
                began = time
            }
            if time > lastFrame, frames?.isReadyForMoreMediaData == true, frames?.append(sample) == true { lastFrame = time }
        } else if type == .audio, let began, time >= began, audio?.isReadyForMoreMediaData == true {
            audio?.append(sample)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { if self.failure == nil { self.failure = error.localizedDescription } }
    }
}
