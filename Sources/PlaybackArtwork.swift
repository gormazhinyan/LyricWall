import Foundation

enum PlaybackArtwork {
    static func yandexTrackPage(album: String, track: String) -> URL? {
        guard album.range(of: #"^[0-9]{1,20}$"#, options: .regularExpression) != nil,
              track.range(of: #"^[0-9]{1,20}$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://music.yandex.ru/album/\(album)/track/\(track)")
    }

    static func yandexImage(on page: URL) async -> Data? {
        guard let (data, response) = await fetch(page),
              response.url?.host == "music.yandex.ru", data.count < 3_000_000,
              let html = String(data: data, encoding: .utf8),
              let imageURL = yandexImageURL(in: html) else { return nil }
        return await image(at: imageURL)
    }

    static func yandexImageURL(in html: String) -> URL? {
        guard let tags = try? NSRegularExpression(pattern: #"<meta\b[^>]*>"#, options: .caseInsensitive),
              let property = try? NSRegularExpression(pattern: #"\b(?:property|name)\s*=\s*["']og:image(?::secure_url)?["']"#,
                                                      options: .caseInsensitive),
              let content = try? NSRegularExpression(pattern: #"\bcontent\s*=\s*["']([^"']+)["']"#,
                                                     options: .caseInsensitive) else { return nil }
        let ns = html as NSString
        for match in tags.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: match.range)
            let range = NSRange(tag.startIndex..., in: tag)
            guard property.firstMatch(in: tag, range: range) != nil,
                  let value = content.firstMatch(in: tag, range: range),
                  let url = URL(string: (tag as NSString).substring(with: value.range(at: 1))
                    .replacingOccurrences(of: "&amp;", with: "&")),
                  url.scheme == "https",
                  ["music-avatars.music.yandex.net", "avatars.yandex.net", "avatars.mds.yandex.net"]
                    .contains(url.host ?? "") else { continue }
            return url
        }
        return nil
    }

    static func image(at url: URL) async -> Data? {
        guard let (data, response) = await fetch(url, limit: 6_000_000, sameHost: true),
              response.mimeType?.hasPrefix("image/") == true else { return nil }
        return data
    }

    private final class StayOnHost: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            request.url?.scheme == "https" && request.url?.host == response.url?.host ? request : nil
        }
    }

    private static func fetch(_ url: URL, limit: Int = 3_000_000, sameHost: Bool = false) async -> (Data, HTTPURLResponse)? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request, delegate: sameHost ? StayOnHost() : nil),
              let http = response as? HTTPURLResponse, http.statusCode == 200, http.expectedContentLength <= Int64(limit) else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > limit { return nil }
            }
        } catch { return nil }
        return (data, http)
    }
}
