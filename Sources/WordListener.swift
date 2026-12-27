import Foundation
import OSLog

enum WordAligner {
    struct Plan: Sendable { let rows: [RawLine]; let picks: [[Int]]; let table: String }

    static let lag = 0.15
    static let minimumTrust = 2.0
    static let model = LyricsLibrary.root.deletingLastPathComponent().appendingPathComponent("Models/ggml-small-q5_1.bin")
    static var tool: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/lyric-align") }
    static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: tool.path) && FileManager.default.fileExists(atPath: model.path)
    }

    static func language(_ text: String) -> String? {
        var counts: [String: Int] = [:]
        for u in text.unicodeScalars where u.properties.isAlphabetic {
            switch u.value {
            case 0x0400...0x052F: counts["ru", default: 0] += 1
            case 0x0530...0x058F: counts["hy", default: 0] += 1
            case 0x0041...0x024F: counts["en", default: 0] += 1
            default: counts["", default: 0] += 1
            }
        }
        guard let top = counts.max(by: { $0.value < $1.value })?.key, !top.isEmpty else { return nil }
        return top
    }

    static func plan(_ lrc: String) -> Plan {
        let all = LyricsStore.parseLRC(lrc)
        var rows: [RawLine] = []
        var picks: [[Int]] = []
        var table: [String] = []
        for (i, row) in all.enumerated() {
            guard !row.words.isEmpty else { continue }
            let next = i + 1 < all.count ? all[i + 1].time : row.time + 8
            var depth = 0
            var main: [Int] = []
            for (k, w) in row.words.enumerated() {
                if depth <= 0 && !w.hasPrefix("(") { main.append(k) }
                depth += w.filter { $0 == "(" }.count - w.filter { $0 == ")" }.count
            }
            if main.isEmpty { main = Array(row.words.indices) }
            let words = main.map { k -> String in
                let plain = row.words[k].lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "-" }
                return plain.isEmpty ? "a" : plain
            }
            rows.append(row)
            picks.append(main)
            table.append(String(format: "%.2f\t%.2f\t", max(0, row.time - 0.25), min(next + 0.6, row.time + 14)) + words.joined(separator: " "))
        }
        return Plan(rows: rows, picks: picks, table: table.joined(separator: "\n") + "\n")
    }

    static func merge(_ lrc: String, _ plan: Plan, _ output: String) -> String? {
        let table = output.components(separatedBy: "\n").map { $0.split(separator: " ").compactMap { Double($0) } }
        guard table.count >= plan.rows.count else { return nil }
        let found = table.map { Array($0.dropFirst()) }
        let good = plan.rows.indices.filter { found[$0].count == plan.picks[$0].count && !found[$0].isEmpty }
        guard good.count >= 4, good.count * 10 >= plan.rows.count * 7 else { return nil }
        let trust = good.map { table[$0][0] }.sorted()[good.count / 2]
        guard trust >= minimumTrust else { return nil }

        let all = LyricsStore.parseLRC(lrc)
        var starts: [Int: [Double]] = [:]
        for i in good {
            let row = plan.rows[i]
            let limit = (all.first { $0.time > row.time + 0.01 }?.time ?? row.time + 14) - 0.1
            var known = [Double?](repeating: nil, count: row.words.count)
            for (k, t) in zip(plan.picks[i], found[i]) { known[k] = min(max(row.time, t - lag), max(row.time, limit)) }
            starts[i] = fill(known, words: row.words, from: row.time, to: max(row.time, limit))
        }
        var out: [String] = []
        var i = 0
        for row in all {
            let stamp = "[\(WordSync.stamp(row.time * 1000))]"
            guard !row.words.isEmpty else { out.append(stamp); continue }
            if let s = starts[i] {
                out.append(stamp + zip(s, row.words).map { "<\(WordSync.stamp($0 * 1000))>\($1)" }.joined(separator: " "))
            } else {
                out.append(stamp + row.words.joined(separator: " "))
            }
            i += 1
        }
        return out.joined(separator: "\n")
    }

    static func fill(_ known: [Double?], words: [String], from: Double, to: Double) -> [Double] {
        let weight = words.map { Double(Syllables.count($0)) + 0.35 }
        var out = known
        if out[0] == nil { out[0] = from }
        var k = 1
        while k < out.count {
            if out[k] != nil { k += 1; continue }
            var j = k
            while j < out.count && out[j] == nil { j += 1 }
            let a = out[k - 1] ?? from
            let total = weight[(k - 1)..<j].reduce(0, +)
            let b = j < out.count ? out[j] ?? to : min(to, a + total * 0.24)
            var acc = 0.0
            for m in k..<j {
                acc += weight[m - 1]
                out[m] = a + max(0, b - a) * acc / total
            }
            k = j
        }
        var last = from
        return out.map { v in
            last = max(last, v ?? last)
            return last
        }
    }

    static func run(_ lrc: String, samples: [Float], tool: URL = tool, model: URL = model) throws -> String? {
        guard let lang = language(lrc) else { return nil }
        let plan = plan(lrc)
        guard plan.rows.count >= 4 else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lyricwall-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let wav = dir.appendingPathComponent("song.wav")
        let table = dir.appendingPathComponent("lines.tsv")
        try SongListener.wav(samples).write(to: wav)
        try plan.table.write(to: table, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = tool
        p.arguments = [model.path, "small", wav.path, table.path, lang, "3"]
        p.qualityOfService = .utility
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw LWError("lyric-align \(p.terminationStatus)") }
        return merge(lrc, plan, String(decoding: data, as: UTF8.self))
    }
}

@MainActor
final class WordListener {
    private let np: NowPlaying
    private let store: LyricsStore
    private let settings: Settings
    private let ear: SongListener
    private var timer: Timer?
    private var track: TrackInfo?
    private var busy = false
    var hold: () -> Bool = { false }
    private let log = Logger(subsystem: "local.lyricwall.preview", category: "Words")

    init(np: NowPlaying, store: LyricsStore, settings: Settings, ear: SongListener) {
        self.np = np
        self.store = store
        self.settings = settings
        self.ear = ear
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func reset() {
        if track != nil { ear.cancel() }
        track = nil
        show(.off)
    }

    private func show(_ state: Listening) {
        if store.listening != state { store.listening = state }
    }

    private func tick() {
        guard settings.listenWords, settings.audioReactive, let now = np.track, now.duration >= 40, now.duration <= 900 else { return reset() }
        if busy { return }
        if track != now {
            track = now
            ear.begin(duration: now.duration)
        }
        ear.clock(position: np.position(at: Date()), playing: np.isPlaying)
        guard let text = store.needsWords(now), WordAligner.isInstalled else {
            show(.off)
            return
        }
        show(.hearing)
        guard Int(Date().timeIntervalSinceReferenceDate * 4) % 8 == 0, let first = store.lines.first?.time, let last = store.lines.last?.time else { return }
        let recording = ear.snapshot()
        let end = min(now.duration - 1, last + 7)
        guard end > first, recording.coverage(max(0, first - 0.5), end) >= 0.93, !hold() else { return }
        busy = true
        show(.working)
        ear.cancel()
        Task { @MainActor in
            let result = await Task.detached(priority: .utility) { try? WordAligner.run(text.text, samples: recording.samples) }.value
            log.notice("Words: \(result == nil ? "rejected" : "ready", privacy: .public) \(now.title, privacy: .public)")
            store.setWords(result, for: now, base: text)
            busy = false
            track = nil
        }
    }
}
