import Foundation
import SwiftUI
import OSLog
import AppKit
import QuartzCore

struct LyricLine: Identifiable, Sendable {
    let id: Int
    let time: Double
    let text: String
    let words: [String]
    var wordStarts: [Double] = []
    var end: Double = 0
    var isChorus: Bool = false
    var approximate: Bool = false
}

struct LRCRecord: Decodable, Sendable {
    let syncedLyrics: String?
    let plainLyrics: String?
    let instrumental: Bool?
    let duration: Double?
    var hasWordSync: Bool? = nil
    var lyricsfile: String? = nil

    var wordTimed: String? {
        hasWordSync == true ? lyricsfile.flatMap(WordSync.lrc) : nil
    }
}

struct RawLine: Sendable {
    let time: Double
    let words: [String]
    let tagTimes: [Double?]
    let endTag: Double?
}

struct LyricsResult: Sendable {
    var lines: [LyricLine] = []
    var status = ""
    var wordsPerSecond: Double = 0
    var source: LyricsSource?
    var approximate = false
    var exactWords = false
    var heardWords = false
}

enum Listening { case off, hearing, working }

enum Syllables {
    static let vowels: Set<Character> = Set("aeiouyаеёиоуыэюяàáâãäåèéêëìíîïòóôõöùúûüýæœіїєőű")

    static func isCJK(_ v: UInt32) -> Bool {
        return (v >= 0x3040 && v <= 0x30FF) || (v >= 0x3400 && v <= 0x4DBF)
            || (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0xAC00 && v <= 0xD7AF)
    }

    static func count(_ w: String) -> Int {
        var n = 0
        var inVowel = false
        for ch in w.lowercased() {
            let v: UInt32 = ch.unicodeScalars.first?.value ?? 0
            if isCJK(v) {
                n += 1
                inVowel = false
                continue
            }
            if vowels.contains(ch) {
                if !inVowel { n += 1 }
                inVowel = true
            } else {
                inVowel = false
            }
        }
        return max(1, n)
    }
}

@MainActor
final class LyricsStore: ObservableObject {
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var status = ""
    @Published private(set) var source: LyricsSource?
    @Published private(set) var approximate = false
    @Published private(set) var exactWords = false
    @Published private(set) var heardWords = false
    @Published var listening = Listening.off
    private(set) var wordsPerSecond: Double = 0
    private var currentKey = ""
    private var stored: StoredLyrics?

    func index(at pos: Double) -> Int? {
        var lo = 0
        var hi = lines.count - 1
        var res: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= pos {
                res = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return res
    }

    func load(for t: TrackInfo, fresh: Bool = false) async {
        let key = t.lyricsKey
        currentKey = key
        stored = nil
        show(LyricsResult(status: tr("Ищу текст…")))
        let known = await Task.detached(priority: .userInitiated) { () -> StoredLyrics? in
            if let mine = LyricsLibrary.mine(t) { return mine }
            if fresh { LyricsLibrary.forget(t) }
            return LyricsLibrary.read(t)
        }.value
        guard currentKey == key else { return }
        if let known {
            stored = known
            show(Self.result(known, duration: t.duration))
            if known.source == .mine || !known.isStale { return }
        }
        let found = await LyricsFinder.find(t)
        let log = Logger(subsystem: "local.lyricwall.preview", category: "Lyrics")
        log.notice("Lookup: \(found.lyrics?.kind.rawValue ?? "none", privacy: .public) from \(found.lyrics?.source.rawValue ?? "-", privacy: .public)")
        if let lyrics = found.lyrics {
            if known?.kind == .synced, !lyrics.hasWords { return }
            LyricsLibrary.write(lyrics, for: t)
            guard currentKey == key else { return }
            stored = lyrics
            show(Self.result(lyrics, duration: t.duration))
        } else if known == nil, currentKey == key {
            show(LyricsResult(status: found.offline ? tr("Нет связи с базой текстов") : tr("Текст не найден")))
        }
    }

    func needsWords(_ t: TrackInfo) -> StoredLyrics? {
        guard currentKey == t.lyricsKey, let stored, stored.kind == .synced, stored.source != .mine,
              !stored.hasWords, stored.heard == nil, lines.count >= 4 else { return nil }
        return stored
    }

    func setWords(_ text: String?, for t: TrackInfo, base: StoredLyrics) {
        var lyrics = StoredLyrics(kind: .synced, source: base.source, text: text ?? base.text, duration: base.duration)
        lyrics.saved = base.saved
        lyrics.wordsChecked = base.wordsChecked
        lyrics.heard = text != nil
        LyricsLibrary.write(lyrics, for: t)
        guard currentKey == t.lyricsKey else { return }
        stored = lyrics
        show(Self.result(lyrics, duration: t.duration))
    }

    private func show(_ r: LyricsResult) {
        lines = r.lines
        status = r.status
        source = r.source
        approximate = r.approximate
        exactWords = r.exactWords
        heardWords = r.heardWords
        wordsPerSecond = r.wordsPerSecond
    }

    nonisolated static func result(_ s: StoredLyrics, duration: Double) -> LyricsResult {
        switch s.kind {
        case .instrumental:
            return LyricsResult(status: tr("♪ Инструментал"), source: s.source)
        case .synced:
            let l = buildLines(parseLRC(s.text))
            if l.isEmpty { return LyricsResult(status: tr("Текст не найден")) }
            return LyricsResult(lines: l, wordsPerSecond: wordRate(l), source: s.source, exactWords: s.hasWords, heardWords: s.hasWords && s.heard == true)
        case .plain:
            let l = plainLines(s.text, duration: duration)
            if l.isEmpty { return LyricsResult(status: tr("Текст не найден")) }
            return LyricsResult(lines: l, source: s.source, approximate: true)
        }
    }

    nonisolated static func plainRows(_ text: String) -> [String] {
        Array(text.prefix(500_000).components(separatedBy: .newlines)
            .map { $0.prefix(2_000).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.range(of: #"^\[[^\]]*\]$"#, options: .regularExpression) == nil }
            .prefix(2_000))
    }

    nonisolated static func plainLines(_ text: String, duration: Double) -> [LyricLine] {
        let rows = plainRows(text).map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init) }
        guard !rows.isEmpty else { return [] }
        let weights: [Double] = rows.map { r in 4 + r.reduce(0.0) { $0 + Double(Syllables.count($1)) } }
        let total: Double = weights.reduce(0, +)
        let start: Double = duration > 0 ? min(15, duration * 0.07) : 8
        let finish: Double = duration > 0 ? duration - min(12, duration * 0.06) : start + Double(rows.count) * 3.2
        var at = start
        return rows.enumerated().map { i, words in
            let next: Double = at + (finish - start) * weights[i] / total
            defer { at = next }
            return LyricLine(id: i, time: at, text: words.joined(separator: " "), words: words,
                             wordStarts: [Double](repeating: at, count: words.count), end: next, approximate: true)
        }
    }

    nonisolated static func wordRate(_ l: [LyricLine]) -> Double {
        guard let first = l.first, let last = l.last, last.end > first.time + 5 else { return 0 }
        var words = 0
        for x in l { words += x.words.count }
        return Double(words) / (last.end - first.time)
    }

    nonisolated static func cleanTitle(_ s: String) -> String {
        var r = s
        if let range = r.range(of: " - ") { r = String(r[..<range.lowerBound]) }
        if let range = r.range(of: " (") { r = String(r[..<range.lowerBound]) }
        if let range = r.range(of: " [") { r = String(r[..<range.lowerBound]) }
        return r.trimmingCharacters(in: .whitespaces)
    }

    nonisolated static func tagTime(_ ns: NSString, _ m: NSTextCheckingResult) -> Double {
        let mins: Double = Double(ns.substring(with: m.range(at: 1))) ?? 0
        let secStr = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ":", with: ".")
        let secs: Double = Double(secStr) ?? 0
        return min(86_400, mins * 60 + secs)
    }

    nonisolated static func parseWords(_ rest: String, _ re: NSRegularExpression) -> ([String], [Double?], Double?) {
        let ns = rest as NSString
        let ms = re.matches(in: rest, range: NSRange(location: 0, length: ns.length))
        if ms.isEmpty {
            let words = rest.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            return (words, [Double?](repeating: nil, count: words.count), nil)
        }
        var words: [String] = []
        var times: [Double?] = []
        var lastEndsSpace = true
        var endTag: Double?

        func add(_ seg: String, _ t: Double?) {
            if seg.isEmpty { return }
            let startsSpace: Bool = seg.first == " "
            let parts: [String] = seg.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            for (k, w) in parts.enumerated() {
                if k == 0 && !startsSpace && !lastEndsSpace && !words.isEmpty {
                    words[words.count - 1] += w
                } else {
                    words.append(w)
                    times.append(k == 0 ? t : nil)
                }
            }
            lastEndsSpace = seg.last == " "
        }

        add(ns.substring(to: ms[0].range.location), nil)
        for (i, m) in ms.enumerated() {
            let t = tagTime(ns, m)
            let from: Int = m.range.location + m.range.length
            let to: Int = i + 1 < ms.count ? ms[i + 1].range.location : ns.length
            let seg = ns.substring(with: NSRange(location: from, length: max(0, to - from)))
            if seg.trimmingCharacters(in: .whitespaces).isEmpty {
                if i == ms.count - 1 { endTag = t }
                if !seg.isEmpty { lastEndsSpace = true }
                continue
            }
            add(seg, t)
        }
        return (words, times, endTag)
    }

    nonisolated static func parseLRC(_ s: String) -> [RawLine] {
        guard let lineRe = try? NSRegularExpression(pattern: #"\[(\d+):(\d+(?:[.:]\d+)?)\]"#),
              let wordRe = try? NSRegularExpression(pattern: #"<(\d+):(\d+(?:[.:]\d+)?)>"#) else { return [] }
        var shift: Double = 0
        if let tag = s.range(of: #"\[offset:\s*[+-]?\d+\s*\]"#, options: [.regularExpression, .caseInsensitive]) {
            shift = (Double(s[tag].filter { $0.isNumber || $0 == "-" }) ?? 0) / 1000
            shift = min(60, max(-60, shift))
        }
        var out: [RawLine] = []
        for full in s.prefix(500_000).components(separatedBy: .newlines) {
            if out.count >= 2_000 { break }
            let raw = String(full.prefix(2_000))
            let ns = raw as NSString
            let matches = lineRe.matches(in: raw, range: NSRange(location: 0, length: ns.length)).prefix(40)
            guard let last = matches.last else { continue }
            let rest = ns.substring(from: last.range.location + last.range.length)
            let (words, times, endTag) = parseWords(rest, wordRe)
            for m in matches {
                let t = max(0, tagTime(ns, m) - shift)
                out.append(RawLine(time: t, words: words, tagTimes: times.map { $0.map { max(0, $0 - shift) } }, endTag: endTag.map { max(0, $0 - shift) }))
            }
        }
        return out.sorted { $0.time < $1.time }
    }

    nonisolated static func estimateRate(_ raw: [RawLine], _ syl: [[Int]]) -> Double {
        var ratios: [Double] = []
        if raw.count > 1 {
            for i in 0..<(raw.count - 1) {
                let gap: Double = raw[i + 1].time - raw[i].time
                let s: Int = syl[i].reduce(0, +)
                if gap >= 0.3 && gap <= 10 && s >= 3 {
                    ratios.append(gap / Double(s))
                }
            }
        }
        if ratios.isEmpty { return 0.22 }
        ratios.sort()
        let idx: Int = Int(Double(ratios.count - 1) * 0.3)
        return min(0.5, max(0.11, ratios[idx]))
    }

    nonisolated static func normalize(_ s: String) -> String {
        let low = s.lowercased()
        return String(low.filter { $0.isLetter || $0.isNumber })
    }

    nonisolated static func buildLines(_ raw: [RawLine]) -> [LyricLine] {
        let syl: [[Int]] = raw.map { r in r.words.map { Syllables.count($0) } }
        let rate: Double = estimateRate(raw, syl)

        var counts: [String: Int] = [:]
        for r in raw where r.words.count >= 2 {
            counts[normalize(r.words.joined(separator: " ")), default: 0] += 1
        }

        var result: [LyricLine] = []
        for (i, r) in raw.enumerated() {
            let next: Double = i + 1 < raw.count ? raw[i + 1].time : r.time + 8.0
            let text = r.words.joined(separator: " ")
            var line = LyricLine(id: i, time: r.time, text: text, words: r.words)
            let n = r.words.count
            if n == 0 {
                line.end = min(next, r.time + 2.0)
                result.append(line)
                continue
            }
            let s: [Int] = syl[i]
            let maxEnd: Double = max(r.time + 0.25, next - 0.08)
            let hasTags: Bool = r.tagTimes.contains(where: { $0 != nil }) || r.endTag != nil
            if hasTags {
                line.wordStarts = taggedStarts(r, s, rate)
                let lastStart: Double = line.wordStarts[n - 1]
                let est: Double = min(lastStart + Double(s[n - 1]) * rate + 0.25, maxEnd)
                line.end = max(r.endTag ?? est, lastStart + 0.1)
            } else {
                let total: Int = s.reduce(0, +)
                var dur: Double = Double(total) * rate * 1.08 + 0.2
                dur = min(dur, next - r.time - 0.08)
                dur = max(dur, 0.25)
                var weights: [Double] = []
                for v in s { weights.append(Double(v) + 0.35) }
                let wsum: Double = weights.reduce(0, +)
                var acc: Double = 0
                var starts: [Double] = []
                for w in weights {
                    starts.append(r.time + dur * acc / wsum)
                    acc += w
                }
                line.wordStarts = starts
                line.end = r.time + dur
            }
            line.isChorus = n >= 2 && (counts[normalize(text)] ?? 0) >= 2
            result.append(line)
        }
        return result
    }

    nonisolated static func taggedStarts(_ r: RawLine, _ s: [Int], _ rate: Double) -> [Double] {
        let n = r.words.count
        var st: [Double?] = r.tagTimes
        while st.count < n { st.append(nil) }
        if st[0] == nil { st[0] = r.time }
        var k = 1
        while k < n {
            if st[k] != nil {
                k += 1
                continue
            }
            var j = k
            while j < n && st[j] == nil { j += 1 }
            let a: Double = st[k - 1] ?? r.time
            if j < n, let b = st[j] {
                var ws: [Double] = []
                for m in (k - 1)..<j { ws.append(Double(s[m]) + 0.35) }
                let total: Double = ws.reduce(0, +)
                var acc: Double = 0
                for m in k..<j {
                    acc += ws[m - k]
                    st[m] = a + (b - a) * acc / total
                }
            } else {
                var acc: Double = a
                for m in k..<n {
                    acc += Double(s[m - 1]) * rate + 0.05
                    st[m] = acc
                }
            }
            k = j
        }
        var out: [Double] = []
        var prev: Double = -1e9
        for v in st {
            let x: Double = max(v ?? prev, prev)
            out.append(x)
            prev = x
        }
        return out
    }
}

@MainActor
final class LyricsProgress: ObservableObject {
    @Published var value: Double = 0
}

@MainActor
private final class ClockPulse: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func fire() { action() }
}

@MainActor
final class LyricsClock: ObservableObject {
    @Published private(set) var line: Int?
    @Published private(set) var anchor: Int?
    @Published private(set) var word: Int = 0
    let progress = LyricsProgress()
    let previewProgress = LyricsProgress()
    var wantsProgress: () -> Bool = { false }
    var wantsPreviewProgress: () -> Bool = { false }
    private var lastPreviewUpdate = 0.0

    private let np: NowPlaying
    private let store: LyricsStore
    private let settings: Settings
    private var link: CADisplayLink?
    private var pulse: ClockPulse?

    init(np: NowPlaying, store: LyricsStore, settings: Settings) {
        self.np = np
        self.store = store
        self.settings = settings
    }

    func start() {
        pulse = ClockPulse { [weak self] in self?.tick() }
        attach()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attach() }
        }
    }

    private func attach() {
        link?.invalidate()
        guard let pulse, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let l = screen.displayLink(target: pulse, selector: #selector(ClockPulse.fire))
        l.add(to: .main, forMode: .common)
        link = l
    }

    var position: Double {
        np.position(at: Date()) + 0.1 + settings.totalOffset
    }

    private func tick() {
        let lines = store.lines
        if np.track == nil || lines.isEmpty {
            if line != nil { line = nil }
            if anchor != nil { anchor = nil }
            if word != 0 { word = 0 }
            lastPreviewUpdate = 0
            return
        }
        let pos = position
        let ai: Int? = store.index(at: pos)
        var li: Int? = ai
        var prog: Double = 0
        if let i = ai {
            let l = lines[i]
            let nextT: Double = i + 1 < lines.count ? lines[i + 1].time : Double.infinity
            if pos > l.end + 1.2 && nextT - pos > 2.0 { li = nil }
            prog = LyricsClock.wordProgress(l, pos)
        }
        var wi = 0
        if let i = li {
            let n = lines[i].words.count
            wi = max(0, min(n - 1, Int(prog)))
        }
        let v: Double = li == nil ? 0 : prog
        if wantsProgress() {
            if li != line || abs(v - progress.value) > 0.008 { progress.value = v }
        }
        if wantsPreviewProgress() {
            let now = ProcessInfo.processInfo.systemUptime
            if li != line || now - lastPreviewUpdate >= 1.0 / GalleryActivity.frameRate - 0.004 {
                if previewProgress.value != v { previewProgress.value = v }
                lastPreviewUpdate = now
            }
        } else {
            lastPreviewUpdate = 0
        }
        if ai != anchor { anchor = ai }
        if li != line { line = li }
        if wi != word { word = wi }
    }

    nonisolated static func wordProgress(_ l: LyricLine, _ pos: Double) -> Double {
        let n = l.wordStarts.count
        if n == 0 { return 0 }
        if pos < l.wordStarts[0] { return 0 }
        if l.approximate { return Double(n) }
        if pos >= l.end { return Double(n) }
        var k = 0
        for i in 0..<n where l.wordStarts[i] <= pos { k = i }
        let nextS: Double = k + 1 < n ? l.wordStarts[k + 1] : l.end
        let span: Double = max(0.05, nextS - l.wordStarts[k])
        let frac: Double = min(1, max(0, (pos - l.wordStarts[k]) / span))
        return Double(k) + frac
    }
}
