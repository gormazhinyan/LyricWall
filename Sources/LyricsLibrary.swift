import CryptoKit
import Foundation

enum LyricsSource: String, Codable, Sendable {
    case mine, lrclib, netease, ovh

    var title: String {
        switch self {
        case .mine: return tr("свой файл")
        case .lrclib: return "LRCLIB"
        case .netease: return "NetEase"
        case .ovh: return "lyrics.ovh"
        }
    }
}

struct StoredLyrics: Codable, Sendable {
    enum Kind: String, Codable, Sendable { case synced, plain, instrumental }

    let kind: Kind
    let source: LyricsSource
    let text: String
    let duration: Double
    var saved = Date()
    var wordsChecked: Bool? = true
    var silenceChecked: Bool? = true
    var heard: Bool?

    var hasWords: Bool { kind == .synced && WordSync.hasWords(text) }

    var isStale: Bool {
        switch kind {
        case .synced: return !hasWords && (wordsChecked != true || Date().timeIntervalSince(saved) > 7 * 86_400)
        case .plain: return Date().timeIntervalSince(saved) > 7 * 86_400
        case .instrumental: return silenceChecked != true || Date().timeIntervalSince(saved) > 30 * 86_400
        }
    }

    func fits(_ duration: Double) -> Bool {
        kind != .synced || LyricsFinder.close(self.duration, duration)
    }
}

enum LyricsLibrary {
    enum ImportError: LocalizedError {
        case unreadable
        var errorDescription: String? { tr("В этом файле нет текста песни") }
    }

    static let sizeLimit = 1_000_000

    static let root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LyricWall/Lyrics", isDirectory: true)

    static func cacheURL(_ key: String, in root: URL) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("Cache", isDirectory: true).appendingPathComponent(name + ".json")
    }

    static func mineFolder(in root: URL) -> URL {
        root.appendingPathComponent("My Lyrics", isDirectory: true)
    }

    static func read(_ t: TrackInfo, in root: URL = root) -> StoredLyrics? {
        guard let data = try? Data(contentsOf: cacheURL(t.lyricsKey, in: root)),
              let found = try? JSONDecoder().decode(StoredLyrics.self, from: data), found.fits(t.duration) else { return nil }
        return found
    }

    static func write(_ lyrics: StoredLyrics, for t: TrackInfo, in root: URL = root) {
        let url = cacheURL(t.lyricsKey, in: root)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(lyrics).write(to: url, options: .atomic)
    }

    static func forget(_ t: TrackInfo, in root: URL = root) {
        try? FileManager.default.removeItem(at: cacheURL(t.lyricsKey, in: root))
    }

    static func stem(_ t: TrackInfo) -> String {
        "\(t.artist.prefix(60)) - \(t.title.prefix(60))".map { "/:\\\0\n".contains($0) ? "-" : String($0) }.joined()
    }

    static func mineURL(_ t: TrackInfo, in root: URL = root) -> URL? {
        let folder = mineFolder(in: root)
        let names = Set([t.artist + t.title, t.title + t.artist, stem(t)].map(LyricsStore.normalize)).subtracting([""])
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.sorted { $0.path < $1.path }.first { file in
            ["lrc", "txt"].contains(file.pathExtension.lowercased())
                && names.contains(LyricsStore.normalize(file.deletingPathExtension().lastPathComponent))
        }
    }

    static func mine(_ t: TrackInfo, in root: URL = root) -> StoredLyrics? {
        mineURL(t, in: root).flatMap { load($0, duration: t.duration) }
    }

    static func load(_ url: URL, duration: Double) -> StoredLyrics? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= sizeLimit,
              let data = try? Data(contentsOf: url), let text = decode(data) else { return nil }
        if LyricsStore.parseLRC(text).contains(where: { !$0.words.isEmpty }) {
            return StoredLyrics(kind: .synced, source: .mine, text: text, duration: duration)
        }
        guard !LyricsStore.plainRows(text).isEmpty else { return nil }
        return StoredLyrics(kind: .plain, source: .mine, text: text, duration: duration)
    }

    static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251)
        guard let text, !text.contains("\0") else { return nil }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    static func add(_ file: URL, for t: TrackInfo, in root: URL = root) throws {
        guard load(file, duration: t.duration) != nil else { throw ImportError.unreadable }
        let data = try Data(contentsOf: file)
        let folder = mineFolder(in: root)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = mineURL(t, in: root)
        let target = folder.appendingPathComponent(stem(t) + "." + file.pathExtension.lowercased())
        try data.write(to: target, options: .atomic)
        if let old, old.lastPathComponent.lowercased() != target.lastPathComponent.lowercased() { try FileManager.default.trashItem(at: old, resultingItemURL: nil) }
    }

    static func removeMine(_ t: TrackInfo, in root: URL = root) throws {
        guard let url = mineURL(t, in: root) else { return }
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}

enum LyricsFinder {
    static let tolerance = 3.0

    static func close(_ a: Double, _ b: Double) -> Bool {
        a <= 0 || b <= 0 || abs(a - b) <= tolerance
    }

    static func find(_ t: TrackInfo) async -> (lyrics: StoredLyrics?, offline: Bool) {
        var offline = false
        var plain: StoredLyrics?
        var silent: StoredLyrics?

        func synced(_ text: String) -> StoredLyrics { StoredLyrics(kind: .synced, source: .lrclib, text: text, duration: t.duration) }

        func consider(_ r: LRCRecord) -> StoredLyrics? {
            if r.instrumental == true {
                silent = StoredLyrics(kind: .instrumental, source: .lrclib, text: "", duration: t.duration)
                return nil
            }
            if let s = r.wordTimed ?? r.syncedLyrics, !s.isEmpty { return synced(s) }
            if plain == nil, let p = r.plainLyrics, !p.isEmpty { plain = StoredLyrics(kind: .plain, source: .lrclib, text: p, duration: t.duration) }
            return nil
        }

        do {
            let direct = try await exact(t).flatMap(consider)
            if let direct, direct.hasWords { return (direct, false) }
            if let silent, namedInstrumental(t.title) { return (silent, false) }
            let all: [LRCRecord]
            do { all = try await search(t) } catch {
                guard let direct else { throw error }
                return (direct, false)
            }
            if let direct { return (withWords(direct, from: all, duration: t.duration).map(synced) ?? direct, false) }
            if let r = best(all, duration: t.duration), let found = consider(r) { return (found, false) }
            if plain == nil, let p = all.first(where: { !($0.plainLyrics ?? "").isEmpty && (silent == nil || close($0.duration ?? -100, t.duration)) })?.plainLyrics {
                plain = StoredLyrics(kind: .plain, source: .lrclib, text: p, duration: t.duration)
            }
        } catch { offline = true }

        do {
            if let s = try await netease(t) { return (StoredLyrics(kind: .synced, source: .netease, text: s, duration: t.duration, wordsChecked: !offline), false) }
        } catch { offline = offline || error is URLError }

        if let plain { return (plain, false) }
        if var silent {
            silent.silenceChecked = !offline
            return (silent, false)
        }
        if let p = try? await ovh(t) { return (StoredLyrics(kind: .plain, source: .ovh, text: p, duration: t.duration), false) }
        return (nil, offline)
    }

    static func namedInstrumental(_ title: String) -> Bool {
        title.range(of: "instrumental|инструментал|karaoke|караоке|минус", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func best(_ all: [LRCRecord], duration: Double) -> LRCRecord? {
        let synced = all.filter { !($0.syncedLyrics ?? "").isEmpty }
        if duration <= 0 { return synced.first { $0.wordTimed != nil } ?? synced.first }
        let near = synced.filter { abs(($0.duration ?? -100) - duration) <= tolerance }
            .sorted { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }
        return near.first { abs(($0.duration ?? 0) - duration) <= 1.5 && $0.wordTimed != nil } ?? near.first
    }

    static func withWords(_ direct: StoredLyrics, from all: [LRCRecord], duration: Double) -> String? {
        all.filter { $0.hasWordSync == true && close($0.duration ?? -100, duration) }
            .sorted { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }
            .prefix(6)
            .lazy.compactMap { r -> String? in
                guard let words = r.wordTimed, let gap = WordSync.shift(from: words, to: direct.text) else { return nil }
                return WordSync.moved(words, by: gap)
            }
            .first
    }

    static func request(_ address: String, _ items: [URLQueryItem] = []) async throws -> Data? {
        guard var c = URLComponents(string: address) else { return nil }
        if !items.isEmpty {
            c.queryItems = items
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.httpShouldHandleCookies = false
        req.setValue("LyricWall/5.1 (macOS wallpaper app)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 429 || code >= 500 { throw URLError(.badServerResponse) }
        return code == 200 && data.count <= 4_000_000 ? data : nil
    }

    static func exact(_ t: TrackInfo) async throws -> LRCRecord? {
        var items = [URLQueryItem(name: "track_name", value: t.title), URLQueryItem(name: "artist_name", value: t.artist)]
        if !t.album.isEmpty { items.append(URLQueryItem(name: "album_name", value: t.album)) }
        if t.duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(min(t.duration, 172_800).rounded())))) }
        guard let d = try await request("https://lrclib.net/api/get", items) else { return nil }
        return try? JSONDecoder().decode(LRCRecord.self, from: d)
    }

    static func search(_ t: TrackInfo) async throws -> [LRCRecord] {
        let items = [URLQueryItem(name: "track_name", value: LyricsStore.cleanTitle(t.title)), URLQueryItem(name: "artist_name", value: t.artist)]
        guard let d = try await request("https://lrclib.net/api/search", items) else { return [] }
        return (try? JSONDecoder().decode([LRCRecord].self, from: d)) ?? []
    }

    struct NetEaseSearch: Decodable {
        struct Result: Decodable { let songs: [Song]? }
        struct Song: Decodable { let id: Int; let name: String; let duration: Double; let artists: [Artist] }
        struct Artist: Decodable { let name: String }
        let result: Result?
    }

    struct NetEaseLyrics: Decodable {
        struct Text: Decodable { let lyric: String? }
        let lrc: Text?
    }

    static func matches(_ songs: [NetEaseSearch.Song], _ t: TrackInfo) -> [NetEaseSearch.Song] {
        let title = LyricsStore.normalize(LyricsStore.cleanTitle(t.title))
        let artist = LyricsStore.normalize(t.artist)
        guard !title.isEmpty, !artist.isEmpty else { return [] }
        let fitting = songs.filter { s in
            LyricsStore.normalize(LyricsStore.cleanTitle(s.name)) == title && close(s.duration / 1000, t.duration)
                && s.artists.contains { a in
                    let name = LyricsStore.normalize(a.name)
                    return !name.isEmpty && (artist.contains(name) || name.contains(artist))
                }
        }
        guard t.duration > 0 else { return fitting }
        return fitting.sorted { abs($0.duration / 1000 - t.duration) < abs($1.duration / 1000 - t.duration) }
    }

    static func netease(_ t: TrackInfo) async throws -> String? {
        let query = [URLQueryItem(name: "s", value: "\(LyricsStore.cleanTitle(t.title)) \(t.artist)"),
                     URLQueryItem(name: "type", value: "1"), URLQueryItem(name: "limit", value: "10")]
        guard let d = try await request("https://music.163.com/api/search/get", query),
              let songs = try? JSONDecoder().decode(NetEaseSearch.self, from: d).result?.songs else { return nil }
        for song in matches(songs, t).prefix(3) {
            let ask = [URLQueryItem(name: "id", value: String(song.id)), URLQueryItem(name: "lv", value: "1")]
            guard let l = try await request("https://music.163.com/api/song/lyric", ask),
                  let text = try? JSONDecoder().decode(NetEaseLyrics.self, from: l).lrc?.lyric else { continue }
            let clean = withoutCredits(text)
            if LyricsStore.parseLRC(clean).filter({ !$0.words.isEmpty }).count >= 4 { return clean }
        }
        return nil
    }

    static func withoutCredits(_ text: String) -> String {
        text.components(separatedBy: .newlines).filter { line in
            let body = line.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            return body.range(of: #"^\p{Han}[\p{Han}\s/]{0,11}\s*[:：]"#, options: .regularExpression) == nil && !body.contains("纯音乐")
        }
        .joined(separator: "\n")
    }

    static func ovh(_ t: TrackInfo) async throws -> String? {
        struct Reply: Decodable { let lyrics: String? }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        guard let artist = t.artist.addingPercentEncoding(withAllowedCharacters: allowed), !artist.isEmpty,
              let title = LyricsStore.cleanTitle(t.title).addingPercentEncoding(withAllowedCharacters: allowed), !title.isEmpty,
              let d = try await request("https://api.lyrics.ovh/v1/\(artist)/\(title)"),
              let text = try? JSONDecoder().decode(Reply.self, from: d).lyrics, !LyricsStore.plainRows(text).isEmpty else { return nil }
        return text
    }
}
