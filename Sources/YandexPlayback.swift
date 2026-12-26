import ApplicationServices
import Foundation

enum YandexPlayback {
    static let bundleID = "ru.yandex.desktop.music"
    private static var enabledProcess: pid_t?

    static func candidate(process: pid_t) -> Candidate? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(process)
        AXUIElementSetMessagingTimeout(app, 0.15)
        if enabledProcess != process,
           AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
            enabledProcess = process
        }
        let end = ProcessInfo.processInfo.systemUptime + 0.8
        let windows: [AXUIElement] = attribute(app, kAXWindowsAttribute) ?? []
        for window in windows {
            guard let player = findPlayer(in: window, before: end),
                  let media = readPlayer(player, before: end) else { continue }
            return media
        }
        return nil
    }

    private static func findPlayer(in window: AXUIElement, before end: Double) -> AXUIElement? {
        var pending = [window]
        var scanned = 0
        while let element = pending.popLast(), scanned < 120, ProcessInfo.processInfo.systemUptime < end {
            scanned += 1
            let childElements = children(element)
            if childElements.count > 1 {
                if names(element).contains(where: { ["Плеер", "Player"].contains($0) }) {
                    return element
                }
                if childElements.contains(where: { names($0).contains("Управление таймкодом") }) {
                    return element
                }
            }
            pending += childElements
        }
        return nil
    }

    private static func readPlayer(_ player: AXUIElement, before end: Double) -> Candidate? {
        var trackTitle: String?
        var trackID: String?
        var artworkPage: URL?
        var artists: [String] = []
        var position: Double?
        var duration: Double?
        var playing: Bool?
        var pending = Array(children(player).reversed())
        var scanned = 0
        while let element = pending.popLast(), scanned < 110, ProcessInfo.processInfo.systemUptime < end {
            scanned += 1
            let role: String? = attribute(element, kAXRoleAttribute)
            let labels = names(element)
            switch role {
            case "AXLink":
                let url: URL? = attribute(element, kAXURLAttribute)
                if let title = strip(labels, prefixes: ["Трек ", "Track "]) {
                    trackTitle = title
                    if let url {
                        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                        trackID = items?.first(where: { $0.name == "trackId" })?.value
                        if let id = trackID, let album = items?.first(where: { $0.name == "albumId" })?.value {
                            artworkPage = PlaybackArtwork.yandexTrackPage(album: album, track: id)
                        }
                    }
                }
                if let artist = strip(labels, prefixes: ["Артист ", "Исполнитель ", "Artist "]),
                   !artists.contains(artist) { artists.append(artist) }
            case kAXSliderRole:
                if labels.contains(where: { ["Управление таймкодом", "Playback progress", "Seek"].contains($0) }) {
                    position = number(element, kAXValueAttribute)
                        ?? number(element, kAXValueDescriptionAttribute)
                    duration = number(element, kAXMaxValueAttribute)
                }
            case kAXButtonRole:
                if labels.contains(where: { ["Пауза", "Pause"].contains($0) }) { playing = true }
                if labels.contains(where: { ["Воспроизведение", "Play"].contains($0) }) { playing = false }
            default: break
            }
            pending += children(element).reversed()
        }

        guard let title = trackTitle, !artists.isEmpty, let pos = position, let playing,
              pos.isFinite, pos >= 0 else { return nil }
        let length = duration.flatMap { $0.isFinite && $0 >= pos - 1 ? $0 : nil } ?? 0
        let track = TrackInfo(title: title, artist: artists.joined(separator: ", "), album: "",
                              duration: length, sourceKey: trackID.map { "yandex|" + $0 }, artworkPage: artworkPage)
        return Candidate(playerID: bundleID, track: track, playing: playing, position: pos, at: Date())
    }

    private static func strip(_ labels: [String], prefixes: [String]) -> String? {
        for label in labels {
            for prefix in prefixes where label.hasPrefix(prefix) {
                let name = label.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    private static func names(_ element: AXUIElement) -> [String] {
        let title: String? = attribute(element, kAXTitleAttribute)
        let description: String? = attribute(element, kAXDescriptionAttribute)
        let label: String? = attribute(element, "AXLabel")
        return [description, title, label].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static func number(_ element: AXUIElement, _ name: String) -> Double? {
        if let value: NSNumber = attribute(element, name) { return value.doubleValue }
        if let value: String = attribute(element, name) { return seconds(value) }
        return nil
    }

    static func seconds(_ value: String) -> Double? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let numeric = Double(trimmed) { return numeric }
        let parts = trimmed.split(separator: ":")
        if (2...3).contains(parts.count), parts.allSatisfy({ Double($0) != nil }) {
            return parts.reduce(0) { $0 * 60 + (Double($1) ?? 0) }
        }
        let source = trimmed as NSString
        guard let regex = try? NSRegularExpression(
            pattern: #"(?i)(\d+)\s*(час\w*|минут\w*|секунд\w*|hours?|minutes?|seconds?)"#
        ) else { return nil }
        let fields = regex.matches(in: trimmed, range: NSRange(location: 0, length: source.length))
        guard !fields.isEmpty else { return nil }
        return fields.reduce(0) { total, field in
            let count = Double(source.substring(with: field.range(at: 1))) ?? 0
            let unit = source.substring(with: field.range(at: 2)).lowercased()
            if unit.hasPrefix("час") || unit.hasPrefix("hour") { return total + count * 3600 }
            if unit.hasPrefix("минут") || unit.hasPrefix("minute") { return total + count * 60 }
            return total + count
        }
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) ?? []
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success else { return nil }
        return raw as? T
    }
}
