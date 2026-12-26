import Foundation
import Network

struct BrowserMessage: Decodable {
    var type = ""
    var browser: String?
    var tab: Int?
    var id: String?
    var title: String?
    var artist: String?
    var album: String?
    var cover: String?
    var duration: Double?
    var position: Double?
    var rate: Double?
    var playing: Bool?
    var at: Double?
}

struct BrowserCommand: Encodable {
    var type: String
    var to: Double?
}

private struct BrowserReply: Encodable {
    var ok = true
    var app = "LyricWall"
    var track: String?
    var commands: [BrowserCommand] = []
}

final class BrowserBridge: @unchecked Sendable {
    static let shared = BrowserBridge()
    static let playerID = "local.lyricwall.youtube"
    static let port: UInt16 = 47831
    private static let oldExtension = "youtube@lyricwall.local"

    private struct Source {
        var track: TrackInfo
        var playing: Bool
        var position: Double
        var rate: Double
        var at: Date
        var seen: Date
        var started: Date
        var commands: [(command: BrowserCommand, made: Date)] = []
    }

    private let queue = DispatchQueue(label: "lyricwall.browser")
    private let lock = NSLock()
    private var listener: NWListener?
    private var sources: [String: Source] = [:]
    private var heard = Date.distantPast
    private var chosen: String?
    var onChange: (@Sendable () -> Void)?

    static func isOldHostLaunch(_ arguments: [String]) -> Bool { arguments.contains(oldExtension) }

    static func removeOldHost() {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Mozilla/NativeMessagingHosts/\(playerID).json")
        try? FileManager.default.removeItem(at: file)
    }

    var isConnected: Bool { lock.withLock { Date().timeIntervalSince(heard) < 90 } }

    func start() { queue.async { self.listen() } }

    private func listen() {
        guard listener == nil, let port = NWEndpoint.Port(rawValue: Self.port) else { return }
        let options = NWParameters.tcp
        options.allowLocalEndpointReuse = true
        options.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        guard let l = try? NWListener(using: options) else { return retry() }
        l.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.receive(connection, Data())
            self.queue.asyncAfter(deadline: .now() + 5) { connection.cancel() }
        }
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard case .failed = state else { return }
            l?.cancel()
            self?.listener = nil
            self?.retry()
        }
        listener = l
        l.start(queue: queue)
    }

    private func retry() { queue.asyncAfter(deadline: .now() + 5) { self.listen() } }

    private func receive(_ connection: NWConnection, _ sofar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, ended, error in
            guard let self else { return }
            var all = sofar
            if let data { all.append(data) }
            guard all.count <= 32_768 else { return connection.cancel() }
            if let end = all.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: all[..<end.lowerBound], as: UTF8.self)
                let body = all[end.upperBound...]
                let length = Self.header("content-length", in: head).flatMap(Int.init) ?? 0
                if length >= 0, body.count >= length { return self.answer(connection, head, Data(body.prefix(length))) }
            }
            if ended || error != nil { return connection.cancel() }
            self.receive(connection, all)
        }
    }

    private static func header(_ name: String, in head: String) -> String? {
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == name else { continue }
            return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private func answer(_ connection: NWConnection, _ head: String, _ body: Data) {
        let first = head.components(separatedBy: "\r\n")[0].split(separator: " ")
        let origin = Self.header("origin", in: head) ?? ""
        let fromExtension = ["chrome-extension://", "moz-extension://", "safari-web-extension://"].contains { origin.hasPrefix($0) }
        guard first.count == 3, first[1] == "/now", fromExtension,
              Self.header("host", in: head) == "127.0.0.1:\(Self.port)" else { return reply(connection, "403 Forbidden", "", Data()) }
        if first[0] == "OPTIONS" { return reply(connection, "204 No Content", origin, Data()) }
        guard first[0] == "POST", Self.header("x-lyricwall", in: head) != nil,
              let message = try? JSONDecoder().decode(BrowserMessage.self, from: body) else { return reply(connection, "400 Bad Request", origin, Data()) }
        let result = handle(message)
        reply(connection, "200 OK", origin, (try? JSONEncoder().encode(result)) ?? Data())
    }

    private func reply(_ connection: NWConnection, _ status: String, _ origin: String, _ body: Data) {
        var head = "HTTP/1.1 \(status)\r\nConnection: close\r\nContent-Length: \(body.count)\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n"
        if !origin.isEmpty {
            head += "Access-Control-Allow-Origin: \(origin)\r\nVary: Origin\r\nAccess-Control-Allow-Methods: POST\r\n"
            head += "Access-Control-Allow-Headers: content-type, x-lyricwall\r\nAccess-Control-Allow-Private-Network: true\r\nAccess-Control-Max-Age: 600\r\n"
        }
        connection.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func handle(_ m: BrowserMessage) -> BrowserReply {
        let now = Date()
        var out = BrowserReply()
        var changed = false
        lock.withLock {
            heard = now
            let key = "\(m.browser ?? "")|\(m.tab ?? 0)"
            switch m.type {
            case "track":
                guard let fresh = Self.source(m, now) else { break }
                let old = sources[key]
                var next = fresh
                if let old, old.track == fresh.track, old.playing || !fresh.playing { next.started = old.started }
                next.commands = (old?.commands ?? []).filter { now.timeIntervalSince($0.made) < 4 }
                out.commands = next.commands.map(\.command)
                next.commands = []
                let expected = (old?.position ?? 0) + (old?.playing == true ? fresh.at.timeIntervalSince(old!.at) * old!.rate : 0)
                changed = old == nil || old?.track != fresh.track || old?.playing != fresh.playing || abs(expected - fresh.position) > 0.4
                sources[key] = next
                if sources.count > 40 { sources = sources.filter { now.timeIntervalSince($0.value.seen) < 90 } }
            case "clear":
                changed = sources.removeValue(forKey: key) != nil
            default:
                break
            }
            if m.type == "hello", let s = best(now)?.value { out.track = "\(s.track.artist) — \(s.track.title)" }
        }
        if changed { onChange?() }
        return out
    }

    private static func source(_ m: BrowserMessage, _ now: Date) -> Source? {
        guard let id = m.id, id.range(of: #"^[a-zA-Z0-9_-]{11}$"#, options: .regularExpression) != nil,
              let title = m.title, !title.isEmpty, title.count <= 300,
              let artist = m.artist, !artist.isEmpty, artist.count <= 200,
              let duration = m.duration, duration.isFinite, duration > 0, duration <= 172_800,
              let position = m.position, position.isFinite, position >= 0, position <= duration + 1 else { return nil }
        let rate = m.rate.map { $0.isFinite && (0.1...16).contains($0) ? $0 : 1 } ?? 1
        let sent = m.at.map { Date(timeIntervalSince1970: $0 / 1000) } ?? now
        let at = abs(sent.timeIntervalSince(now)) < 3 ? sent : now
        let names = normalized(title: title, artist: artist)
        var track = TrackInfo(title: names.title, artist: names.artist, album: String((m.album ?? "").prefix(300)), duration: duration, sourceKey: "youtube|" + id)
        if let cover = m.cover.flatMap(URL.init(string:)), cover.scheme == "https", let host = cover.host,
           ["lh3.googleusercontent.com", "yt3.googleusercontent.com", "yt3.ggpht.com", "i.ytimg.com"].contains(host), cover.port == nil { track.artworkPage = cover }
        return Source(track: track, playing: m.playing ?? false, position: position, rate: rate, at: at, seen: now, started: now)
    }

    private func best(_ now: Date) -> (key: String, value: Source)? {
        let live = sources.filter { now.timeIntervalSince($0.value.seen) < ($0.value.playing ? 12 : 90) }
        return live.max { a, b in
            if a.value.playing != b.value.playing { return b.value.playing }
            return a.value.started < b.value.started
        }.map { ($0.key, $0.value) }
    }

    func candidate() -> Candidate? {
        lock.withLock {
            guard let (key, s) = best(Date()) else { chosen = nil; return nil }
            chosen = key
            return Candidate(playerID: Self.playerID, track: s.track, playing: s.playing, position: s.position, at: s.at, rate: s.rate)
        }
    }

    func send(_ command: BrowserCommand) {
        lock.withLock {
            guard let chosen else { return }
            sources[chosen]?.commands.append((command, Date()))
        }
    }

    static func normalized(title: String, artist: String) -> (title: String, artist: String) {
        let cleaned = title.replacingOccurrences(
            of: #"(?i)\s+(?:[\[(]\s*)?(?:official\s+(?:music\s+)?video|official\s+audio|lyrics?|visualizer|премьера клипа)(?:\s*[\])])?\s*$"#,
            with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedArtist = artist.replacingOccurrences(of: #"(?i)\s+-\s+Topic$"#, with: "", options: .regularExpression)
        let source = cleaned as NSString
        for pattern in [#"^(.+?)\s+[-–—]\s+(.+)$"#, #"^(.+?)\s+['"«“](.+)['"»”]$"#] {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: cleaned, range: NSRange(location: 0, length: source.length)) else { continue }
            let prefix = source.substring(with: match.range(at: 1))
            guard prefix.caseInsensitiveCompare(cleanedArtist) == .orderedSame else { continue }
            return (source.substring(with: match.range(at: 2)), cleanedArtist)
        }
        return (cleaned.isEmpty ? title : cleaned, cleanedArtist)
    }
}

enum ExtensionFiles {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LyricWall/Browser Extension", isDirectory: true)
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("manifest.json").path) }

    @discardableResult
    static func install() throws -> URL {
        guard let packed = Bundle.main.resourceURL?.appendingPathComponent("Extension", isDirectory: true) else { throw CocoaError(.fileNoSuchFile) }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in try files.subpathsOfDirectory(atPath: packed.path) {
            let from = packed.appendingPathComponent(name), to = folder.appendingPathComponent(name)
            var isFolder: ObjCBool = false
            files.fileExists(atPath: from.path, isDirectory: &isFolder)
            if isFolder.boolValue { try files.createDirectory(at: to, withIntermediateDirectories: true); continue }
            let data = try Data(contentsOf: from)
            if (try? Data(contentsOf: to)) != data { try data.write(to: to, options: .atomic) }
        }
        return folder
    }
}
