import AppKit
import Metal
import QuartzCore
import CoreVideo

private final class WallLoop: @unchecked Sendable {
    let layer: CAMetalLayer
    let renderer: WallRenderer
    private let queue = DispatchQueue(label: "lyricwall.wall", qos: .userInteractive)
    private let lock = NSLock()
    private var busy = false
    private var running = false
    private var interval = 1.0 / 60
    private var due = 0.0

    init(layer: CAMetalLayer, renderer: WallRenderer) {
        self.layer = layer
        self.renderer = renderer
    }

    func set(running on: Bool) { lock.withLock { running = on } }
    func set(fps: Int) { lock.withLock { interval = 1.0 / Double(max(1, fps)) } }

    func tick() {
        let now = CACurrentMediaTime()
        let go = lock.withLock { () -> Bool in
            guard running, !busy, now >= due - 0.004 else { return false }
            due = max(due + interval, now)
            busy = true
            return true
        }
        guard go else { return }
        queue.async { [self] in
            autoreleasepool { renderer.render(to: layer) }
            lock.withLock { busy = false }
        }
    }
}

@MainActor
final class WallView: NSView {
    private let metal = CAMetalLayer()
    private let loop: WallLoop
    private var link: CVDisplayLink?

    var isPaused = true {
        didSet {
            guard isPaused != oldValue, let link else { return }
            loop.set(running: !isPaused)
            if isPaused { CVDisplayLinkStop(link) } else { CVDisplayLinkStart(link) }
        }
    }

    var preferredFramesPerSecond = 60 {
        didSet { if preferredFramesPerSecond != oldValue { loop.set(fps: preferredFramesPerSecond) } }
    }

    init(screen: NSScreen, gpu: GPU, scale: CGFloat, fps: Int) {
        loop = WallLoop(layer: metal, renderer: WallRenderer(gpu: gpu))
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
        metal.device = gpu.device
        metal.pixelFormat = .bgra8Unorm
        metal.framebufferOnly = true
        metal.isOpaque = true
        metal.backgroundColor = .black
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale)
        wantsLayer = true
        layer = metal
        preferredFramesPerSecond = fps
        loop.set(fps: fps)
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        CVDisplayLinkCreateWithCGDisplay(id, &link)
        let loop = loop
        if let link { CVDisplayLinkSetOutputHandler(link) { _, _, _, _, _ in loop.tick(); return kCVReturnSuccess } }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func stop() {
        isPaused = true
        link = nil
    }
}
