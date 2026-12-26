import SwiftUI
import AppKit
import AVFoundation

final class LoopingVideoView: NSView {
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper
    private let video: AVPlayerLayer

    init(frame: NSRect, url: URL) {
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        video = AVPlayerLayer(player: player)
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .black
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        video.videoGravity = .resizeAspectFill
        video.frame = bounds
        video.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(video)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    var isPaused = true {
        didSet {
            guard isPaused != oldValue else { return }
            isPaused ? player.pause() : player.play()
        }
    }

    func stop() {
        isPaused = true
        looper.disableLooping()
        player.removeAllItems()
    }
}

struct VideoClock: View {
    var body: some View {
        TimelineView(.everyMinute) { tick in
            VStack(spacing: -6) {
                Text(tick.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Language.locale)))
                    .font(.system(size: 26, weight: .semibold))
                    .opacity(0.85)
                Text(tick.date, format: .dateTime.hour().minute())
                    .font(.system(size: 124, weight: .bold, design: .rounded).monospacedDigit())
            }
            .foregroundStyle(.white.opacity(0.92))
            .shadow(color: .black.opacity(0.35), radius: 12)
        }
        .padding(.top, 70)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

enum VideoStill {
    static func make(from url: URL) async -> URL? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        guard let seconds = try? await generator.asset.load(.duration).seconds,
              let frame = try? await generator.image(at: CMTime(seconds: seconds * 0.8, preferredTimescale: 600)).image,
              let png = NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]) else { return nil }
        let out = LockWallpaper.folder.appendingPathComponent("lock-\(Int(Date().timeIntervalSince1970)).png")
        try? FileManager.default.createDirectory(at: LockWallpaper.folder, withIntermediateDirectories: true)
        return (try? png.write(to: out)) == nil ? nil : out
    }
}

enum SystemWallpaper {
    private static let mark = "/LyricWall/lock-"

    static var store: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    }

    static func replaceOurs(in object: Any, with original: String, count: inout Int) -> Any {
        if let text = object as? String {
            guard text.contains(mark) else { return text }
            count += 1
            return original
        }
        if let list = object as? [Any] { return list.map { replaceOurs(in: $0, with: original, count: &count) } }
        if let dict = object as? [String: Any] {
            return dict.mapValues { replaceOurs(in: $0, with: original, count: &count) }
        }
        if let data = object as? Data, data.starts(with: Array("bplist".utf8)),
           let inner = try? PropertyListSerialization.propertyList(from: data, format: nil) {
            var inside = 0
            let fixed = replaceOurs(in: inner, with: original, count: &inside)
            guard inside > 0, let packed = try? PropertyListSerialization.data(fromPropertyList: fixed, format: .binary, options: 0)
            else { return data }
            count += inside
            return packed
        }
        return object
    }

    static func restoreEverywhere(_ original: URL) {
        guard let data = try? Data(contentsOf: store),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return }
        var count = 0
        let fixed = replaceOurs(in: root, with: original.absoluteString, count: &count)
        guard count > 0, let out = try? PropertyListSerialization.data(fromPropertyList: fixed, format: .binary, options: 0) else { return }
        restartAgent()
        guard (try? out.write(to: store, options: .atomic)) != nil else { return }
        restartAgent()
    }

    private static func restartAgent() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["-KILL", "WallpaperAgent"]
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}
