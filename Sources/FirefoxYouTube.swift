import Foundation

struct FirefoxYouTube: Codable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let position: Double
    let rate: Double
    let playing: Bool

    static let playerID = "local.lyricwall.youtube"
    static let extensionID = "youtube@lyricwall.local"
    static let snapshot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("local.lyricwall.youtube/track.json")

    var isValid: Bool {
        id.count == 11 && id.range(of: #"^[a-zA-Z0-9_-]{11}$"#, options: .regularExpression) != nil &&
        !title.isEmpty && title.count <= 300 && !artist.isEmpty && artist.count <= 200 && album.count <= 300 &&
        duration.isFinite && duration > 0 && position.isFinite && (0...duration).contains(position) &&
        rate.isFinite && (0.25...8).contains(rate)
    }

    static func candidate() -> Candidate? {
        guard let values = try? snapshot.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = values.contentModificationDate, abs(date.timeIntervalSinceNow) < 4,
              let size = values.fileSize, size <= 8192,
              let bytes = try? Data(contentsOf: snapshot),
              let track = try? JSONDecoder().decode(Self.self, from: bytes), track.isValid else { return nil }
        let metadata = normalized(title: track.title, artist: track.artist)
        let info = TrackInfo(title: metadata.title, artist: metadata.artist, album: track.album, duration: track.duration,
                             sourceKey: "youtube|" + track.id)
        return Candidate(playerID: playerID, track: info, playing: track.playing,
                         position: track.position, at: date, rate: track.rate)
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

    static func register() throws {
        guard let executable = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Mozilla/NativeMessagingHosts")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let manifest: [String: Any] = [
            "name": playerID, "description": tr("LyricWall — текущий трек YouTube"),
            "path": executable.path, "type": "stdio", "allowed_extensions": [extensionID]
        ]
        let url = directory.appendingPathComponent(playerID + ".json")
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            .write(to: url, options: .atomic)
    }

    static func runHost() throws {
        let directory = snapshot.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let input = FileHandle.standardInput
        while let header = try read(4, from: input), header.count == 4 {
            let length = header.withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self)) }
            guard (1...8192).contains(length), let payload = try read(length, from: input),
                  payload.count == length else { return }
            if let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Bool],
               object["clear"] == true {
                try? FileManager.default.removeItem(at: snapshot)
            } else if let now = try? JSONDecoder().decode(Self.self, from: payload), now.isValid {
                try JSONEncoder().encode(now).write(to: snapshot, options: .atomic)
            }
        }
    }

    private static func read(_ count: Int, from input: FileHandle) throws -> Data? {
        var data = Data()
        while data.count < count {
            guard let piece = try input.read(upToCount: count - data.count), !piece.isEmpty else { return nil }
            data.append(piece)
        }
        return data
    }
}
