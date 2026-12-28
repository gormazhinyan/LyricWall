import Foundation

enum WordSync {
    struct Word { var text = ""; var start: Double? }
    struct Line { var text = ""; var start: Double?; var end: Double?; var words: [Word] = [] }

    static func lrc(_ file: String) -> String? {
        let lines = parse(file)
        guard lines.filter({ $0.words.count > 1 }).count >= 4 else { return nil }
        var out: [String] = []
        for line in lines {
            guard let start = line.start else { return nil }
            var row = "[\(stamp(start))]"
            let timed = line.words.allSatisfy { $0.start != nil }
            let joined = LyricsStore.normalize(line.words.map(\.text).joined())
            if !line.words.isEmpty, timed, joined == LyricsStore.normalize(line.text) {
                for word in line.words { row += "<\(stamp(word.start ?? start))>\(word.text)" }
                if let end = line.end, end > (line.words.last?.start ?? start) { row += " <\(stamp(end))>" }
            } else {
                row += line.text
            }
            out.append(row)
        }
        return out.joined(separator: "\n")
    }

    static let longest = 86_400_000.0

    static func time(_ value: Substring) -> Double? {
        guard let ms = Double(value), ms.isFinite, ms >= 0, ms <= longest else { return nil }
        return ms
    }

    static func stamp(_ ms: Double) -> String {
        let total = ms.isFinite ? Int(min(max(0, ms), longest).rounded()) : 0
        return String(format: "%02d:%02d.%03d", total / 60_000, total / 1000 % 60, total % 1000)
    }

    static func parse(_ file: String) -> [Line] {
        var lines: [Line] = []
        var inside = false
        var inWords = false
        for raw in file.components(separatedBy: "\n") {
            if lines.count > 2_000 { break }
            let indent = raw.prefix { $0 == " " }.count
            var body = raw.dropFirst(indent)
            if indent == 0, !body.hasPrefix("-"), !body.isEmpty {
                inside = body.hasPrefix("lines:")
                continue
            }
            guard inside, !body.isEmpty else { continue }
            let item = body.hasPrefix("- ")
            if item {
                body = body.dropFirst(2)
                if indent == 0 {
                    lines.append(Line())
                    inWords = false
                } else if inWords, !lines.isEmpty, lines[lines.count - 1].words.count < 200 {
                    lines[lines.count - 1].words.append(Word())
                }
            }
            guard !lines.isEmpty, let colon = body.firstIndex(of: ":") else { continue }
            let key = body[..<colon]
            let value = body[body.index(after: colon)...].drop { $0 == " " }
            let n = lines.count - 1
            if key == "words" {
                inWords = true
            } else if inWords, indent >= 2, !lines[n].words.isEmpty {
                let w = lines[n].words.count - 1
                if key == "text" { lines[n].words[w].text = scalar(value) }
                if key == "start_ms" { lines[n].words[w].start = time(value) }
            } else {
                if key == "text" { lines[n].text = scalar(value) }
                if key == "start_ms" { lines[n].start = time(value) }
                if key == "end_ms" { lines[n].end = time(value) }
            }
        }
        return lines
    }

    static func scalar(_ value: Substring) -> String {
        guard value.count >= 2, let quote = value.first, quote == value.last else { return String(value) }
        let inner = String(value.dropFirst().dropLast())
        if quote == "'" { return inner.replacingOccurrences(of: "''", with: "'") }
        if quote == "\"" { return (try? JSONDecoder().decode(String.self, from: Data(value.utf8))) ?? inner }
        return String(value)
    }

    static func hasWords(_ lrc: String) -> Bool {
        lrc.range(of: #"<\d+:\d+"#, options: .regularExpression) != nil
    }

    static func shift(from words: String, to lines: String) -> Double? {
        func starts(_ s: String) -> [(String, Double)] {
            LyricsStore.parseLRC(s).map { (LyricsStore.normalize($0.words.joined()), $0.time) }.filter { !$0.0.isEmpty }
        }
        var left = starts(words)[...]
        let base = starts(lines)
        var gaps: [Double] = []
        for (text, time) in base {
            guard let i = left.firstIndex(where: { $0.0 == text }) else { continue }
            gaps.append(time - left[i].1)
            left = left[(i + 1)...]
        }
        guard gaps.count >= 5, gaps.count * 2 >= base.count else { return nil }
        let middle = gaps.sorted()[gaps.count / 2]
        let spread = gaps.map { abs($0 - middle) }.sorted()[gaps.count * 3 / 4]
        return spread <= 0.6 && abs(middle) <= 5 ? middle : nil
    }

    static func moved(_ lrc: String, by seconds: Double) -> String {
        abs(seconds) < 0.05 ? lrc : "[offset:\(Int((-seconds * 1000).rounded()))]\n" + lrc
    }
}
