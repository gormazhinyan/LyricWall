import AppKit
import Metal
import MetalKit
import QuartzCore
import ScreenCaptureKit
import CoreMedia
import Accelerate

struct Uniforms {
    var c0: SIMD4<Float>
    var c1: SIMD4<Float>
    var c2: SIMD4<Float>
    var b0: SIMD4<Float>
    var b1: SIMD4<Float>
    var res: SIMD2<Float>
    var time: Float
    var level: Float
    var bass: Float
    var flash: Float
    var coverMix: Float
    var pad0: Float
    var mode: Int32
    var gridW: Int32
    var weather: Int32
    var isDay: Int32
}

final class GPU: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let bgPipeline: MTLRenderPipelineState
    let terrainPipeline: MTLRenderPipelineState
    let particlePipeline: MTLRenderPipelineState
    let cubePipeline: MTLRenderPipelineState
    let weatherPipeline: MTLRenderPipelineState
    private let fallback: MTLTexture
    private let texLock = NSLock()
    private var coverTex: MTLTexture?
    private var prevTex: MTLTexture?
    private var changeTime: CFTimeInterval = 0

    static let hasTwo: Bool = {
        let all = MTLCopyAllDevices()
        return all.contains { $0.isLowPower && !$0.isRemovable } && all.contains { !$0.isLowPower && !$0.isRemovable }
    }()

    func covers(now: CFTimeInterval) -> (MTLTexture, MTLTexture, Float) {
        texLock.lock()
        defer { texLock.unlock() }
        let cur: MTLTexture = coverTex ?? fallback
        let prev: MTLTexture = prevTex ?? fallback
        let k: Double = min(1.0, max(0.0, (now - changeTime) / 1.6))
        return (cur, prev, Float(k))
    }

    private static func pipeline(_ d: MTLDevice, _ lib: MTLLibrary, _ vs: String, _ fs: String,
                                 blend: Int) throws -> MTLRenderPipelineState {
        guard let v = lib.makeFunction(name: vs), let f = lib.makeFunction(name: fs) else {
            throw LWError(tr("Не найдены шейдерные функции") + " \(vs)/\(fs)")
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = v
        desc.fragmentFunction = f
        let ca: MTLRenderPipelineColorAttachmentDescriptor = desc.colorAttachments[0]
        ca.pixelFormat = .bgra8Unorm
        if blend > 0 {
            ca.isBlendingEnabled = true
            ca.rgbBlendOperation = .add
            ca.alphaBlendOperation = .add
            ca.sourceRGBBlendFactor = .one
            ca.sourceAlphaBlendFactor = .one
            if blend == 1 {
                ca.destinationRGBBlendFactor = .one
                ca.destinationAlphaBlendFactor = .one
            } else {
                ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
                ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
        }
        return try d.makeRenderPipelineState(descriptor: desc)
    }

    init() throws {
        let eco = UserDefaults.standard.bool(forKey: "eco")
        let integrated = eco ? MTLCopyAllDevices().first { $0.isLowPower && !$0.isRemovable } : nil
        guard let d = integrated ?? MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else {
            throw LWError(tr("Metal недоступен на этом Mac"))
        }
        device = d
        queue = q
        let lib = try d.makeLibrary(source: shaderSource, options: nil)
        bgPipeline = try GPU.pipeline(d, lib, "quadVS", "bgFS", blend: 0)
        terrainPipeline = try GPU.pipeline(d, lib, "terrainVS", "pointFS", blend: 1)
        particlePipeline = try GPU.pipeline(d, lib, "particlesVS", "pointFS", blend: 1)
        cubePipeline = try GPU.pipeline(d, lib, "cubeVS", "cubeFS", blend: 0)
        weatherPipeline = try GPU.pipeline(d, lib, "quadVS", "weatherFS", blend: 2)

        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let fb = d.makeTexture(descriptor: td) else { throw LWError(tr("Не удалось создать текстуру")) }
        let px: [UInt8] = [110, 50, 200, 255]
        px.withUnsafeBytes { buf in
            if let base = buf.baseAddress {
                fb.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: base, bytesPerRow: 4)
            }
        }
        fallback = fb
    }

    func setCover(_ cg: CGImage?) {
        var tex: MTLTexture?
        if let cg {
            let loader = MTKTextureLoader(device: device)
            let opts: [MTKTextureLoader.Option: Any] = [.generateMipmaps: true, .SRGB: false]
            tex = try? loader.newTexture(cgImage: cg, options: opts)
        }
        let now = CACurrentMediaTime()
        texLock.lock()
        prevTex = coverTex ?? fallback
        coverTex = tex
        changeTime = now
        texLock.unlock()
    }
}

final class WallRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    let gpu: GPU
    private let start: CFTimeInterval = CACurrentMediaTime()
    private var lastFrame: CFTimeInterval = CACurrentMediaTime()
    private var level: Float = 0
    private var bass: Float = 0
    private var slowBass: Float = 0.2
    private var flash: Float = 0
    private var lastDrop: CFTimeInterval = 0
    private var lastKick: Int = 0
    private var peakL: Float = 0.05
    private var peakB: Float = 0.03
    private var bands0 = SIMD4<Float>(repeating: 0)
    private var bands1 = SIMD4<Float>(repeating: 0)
    private var peak0 = SIMD4<Float>(repeating: 0.01)
    private var peak1 = SIMD4<Float>(repeating: 0.01)

    init(gpu: GPU) {
        self.gpu = gpu
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private func smooth(_ cur: SIMD4<Float>, _ target: SIMD4<Float>) -> SIMD4<Float> {
        var k = SIMD4<Float>(repeating: 0.12)
        k.replace(with: 0.55, where: target .> cur)
        return cur + (target - cur) * k
    }

    private func updateAudio(_ s: WallState, now: CFTimeInterval, dt: Float) {
        var targetL: Float = 0.15
        var targetB: Float = 0
        var tb0 = SIMD4<Float>(repeating: 0)
        var tb1 = SIMD4<Float>(repeating: 0)
        if s.audioActive {
            peakL = max(peakL * 0.998, s.rawLevel, 0.02)
            peakB = max(peakB * 0.998, s.rawBass, 0.01)
            targetL = min(1, s.rawLevel / peakL)
            let b: Float = min(1, s.rawBass / peakB)
            targetB = b * b
            let decay = SIMD4<Float>(repeating: 0.997)
            let floorV = SIMD4<Float>(repeating: 0.002)
            peak0 = pointwiseMax(pointwiseMax(peak0 * decay, s.rawBands0), floorV)
            peak1 = pointwiseMax(pointwiseMax(peak1 * decay, s.rawBands1), floorV)
            tb0 = pointwiseMin(s.rawBands0 / peak0, SIMD4<Float>(repeating: 1))
            tb1 = pointwiseMin(s.rawBands1 / peak1, SIMD4<Float>(repeating: 1))
        } else if s.playing {
            let phase: Double = now * 2.0 * Double.pi * 2.0
            let beat: Float = Float(0.5 + 0.5 * sin(phase))
            targetL = 0.45
            targetB = pow(beat, 6) * 0.6
            var arr: [Float] = []
            for i in 0..<8 {
                let fi: Double = Double(i)
                let v: Double = 0.35 + 0.3 * sin(now * (1.3 + fi * 0.37) + fi * 1.7) + 0.2 * sin(now * 3.1 + fi)
                arr.append(Float(max(0.05, v)) * (i < 2 ? (0.4 + targetB) : 1.0))
            }
            tb0 = SIMD4<Float>(arr[0], arr[1], arr[2], arr[3])
            tb1 = SIMD4<Float>(arr[4], arr[5], arr[6], arr[7])
        }
        let kL: Float = targetL > level ? 0.5 : 0.08
        let kB: Float = targetB > bass ? 0.6 : 0.1
        level += (targetL - level) * kL
        bass += (targetB - bass) * kB
        bands0 = smooth(bands0, tb0)
        bands1 = smooth(bands1, tb1)

        slowBass += (bass - slowBass) * 0.02
        if s.audioActive && s.dropFlash && bass > 0.55 && bass > slowBass * 1.8 && now - lastDrop > 0.4 {
            flash = 1
            lastDrop = now
        }
        if s.flashKick != lastKick {
            lastKick = s.flashKick
            flash = 1
        }
        flash *= pow(0.88, dt * 60.0)
        if flash < 0.003 { flash = 0 }
    }

    static func encode(_ gpu: GPU, _ enc: MTLRenderCommandEncoder, _ u: inout Uniforms, _ cur: MTLTexture, _ prev: MTLTexture) {
        let len = MemoryLayout<Uniforms>.stride
        enc.setRenderPipelineState(gpu.bgPipeline)
        enc.setVertexBytes(&u, length: len, index: 0)
        enc.setFragmentBytes(&u, length: len, index: 0)
        enc.setFragmentTexture(cur, index: 0)
        enc.setFragmentTexture(prev, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        if u.mode == 0 || u.mode == 5 {
            enc.setRenderPipelineState(gpu.terrainPipeline)
            enc.setVertexBytes(&u, length: len, index: 0)
            enc.setVertexTexture(cur, index: 0)
            enc.setVertexTexture(prev, index: 1)
            let count: Int = Int(u.gridW) * Int(u.gridW / 2)
            enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
        } else if (u.mode == 6) {
            enc.setRenderPipelineState(gpu.particlePipeline)
            enc.setVertexBytes(&u, length: len, index: 0)
            enc.setVertexTexture(cur, index: 0)
            enc.setVertexTexture(prev, index: 1)
            let count: Int = Int(u.gridW) * Int(u.gridW)
            enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
        } else if u.mode == 7 {
            enc.setRenderPipelineState(gpu.cubePipeline)
            enc.setVertexBytes(&u, length: len, index: 0)
            enc.setFragmentBytes(&u, length: len, index: 0)
            enc.setFragmentTexture(cur, index: 0)
            enc.setFragmentTexture(prev, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36)
        }

        if u.weather > 0 {
            enc.setRenderPipelineState(gpu.weatherPipeline)
            enc.setVertexBytes(&u, length: len, index: 0)
            enc.setFragmentBytes(&u, length: len, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    static func snapshot(gpu: GPU, mode: Int32, theme: Theme, width: Int, height: Int) -> CGImage? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget]
        guard let tex = gpu.device.makeTexture(descriptor: d),
              let buf = gpu.device.makeBuffer(length: width * height * 4, options: .storageModeShared),
              let cb = gpu.queue.makeCommandBuffer() else { return nil }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = tex
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return nil }
        let (cur, prev, _) = gpu.covers(now: CACurrentMediaTime())
        var u = Uniforms(c0: theme.simd(0), c1: theme.simd(1), c2: theme.simd(2), b0: SIMD4(0.8, 0.6, 0.7, 0.5), b1: SIMD4(0.6, 0.4, 0.5, 0.3),
                         res: SIMD2(Float(width), Float(height)), time: 7.3, level: 0.6, bass: 0.4, flash: 0, coverMix: 1, pad0: 0,
                         mode: mode, gridW: mode == 6 ? 110 : 120, weather: 0, isDay: 1)
        encode(gpu, enc, &u, cur, prev)
        enc.endEncoding()
        guard let blit = cb.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: buf, destinationOffset: 0, destinationBytesPerRow: width * 4, destinationBytesPerImage: width * height * 4)
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        let data = Data(bytes: buf.contents(), count: width * height * 4) as CFData
        guard let source = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable else { return }
        paint(drawable, size: view.drawableSize)
    }

    func render(to layer: CAMetalLayer) {
        guard let drawable = layer.nextDrawable() else { return }
        paint(drawable, size: CGSize(width: drawable.texture.width, height: drawable.texture.height))
    }

    private func paint(_ drawable: CAMetalDrawable, size: CGSize) {
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = drawable.texture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].storeAction = .store
        guard let cb = gpu.queue.makeCommandBuffer(),
              let enc = cb.makeRenderCommandEncoder(descriptor: rpd) else { return }

        let s = SharedState.shared.snapshot()
        let now = CACurrentMediaTime()
        let dt: Float = Float(min(0.1, max(0.0, now - lastFrame)))
        lastFrame = now
        updateAudio(s, now: now, dt: dt)
        let t: Float = Float((now - start).truncatingRemainder(dividingBy: 3600))
        let res = SIMD2<Float>(Float(size.width), Float(size.height))
        let (cur, prev, mix) = gpu.covers(now: now)
        let isParticles: Bool = s.mode == 6
        let grid: Int32 = isParticles ? 220 : 240
        var u = Uniforms(c0: s.c0, c1: s.c1, c2: s.c2, b0: bands0, b1: bands1, res: res, time: t,
                         level: level, bass: bass, flash: flash, coverMix: mix, pad0: 0,
                         mode: s.mode, gridW: grid, weather: s.weather, isDay: s.isDay)
        Self.encode(gpu, enc, &u, cur, prev)
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }
}

final class AudioTap: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "lyricwall.audio")
    private var lp: Float = 0
    let listener = SongListener()

    private let fftN: Int = 1024
    private let log2n: vDSP_Length = 10
    private var fftSetup: FFTSetup?
    private var window: [Float]
    private var ring: [Float]
    private var ringPos: Int = 0
    private let edges: [Int] = [1, 3, 6, 12, 24, 48, 96, 192, 384]

    override init() {
        window = [Float](repeating: 0, count: 1024)
        ring = [Float](repeating: 0, count: 1024)
        fftSetup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))
        super.init()
        vDSP_hann_window(&window, vDSP_Length(1024), Int32(vDSP_HANN_NORM))
    }

    func start() async throws {
        if stream != nil { return }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw LWError(tr("Не найден дисплей")) }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.capturesAudio = true
        cfg.excludesCurrentProcessAudio = true
        cfg.sampleRate = 48000
        cfg.channelCount = 1
        cfg.width = 64
        cfg.height = 64
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 2)
        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    func stop() {
        let s = stream
        stream = nil
        s?.stopCapture(completionHandler: nil)
        SharedState.shared.update { st in
            st.audioActive = false
            st.rawLevel = 0
            st.rawBass = 0
            st.rawBands0 = SIMD4<Float>(repeating: 0)
            st.rawBands1 = SIMD4<Float>(repeating: 0)
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, let bb = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var total: Int = 0
        var ptr: UnsafeMutablePointer<CChar>?
        let st = CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil,
                                             totalLengthOut: &total, dataPointerOut: &ptr)
        guard st == kCMBlockBufferNoErr, let p = ptr else { return }
        let n: Int = total / MemoryLayout<Float>.size
        guard n > 0 else { return }
        var sum: Float = 0
        var bassSum: Float = 0
        var lpv: Float = lp
        let k: Float = 0.02
        let N = fftN
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        p.withMemoryRebound(to: Float.self, capacity: n) { f in
            listener.add(UnsafeBufferPointer(start: f, count: n), time: time)
            for i in 0..<n {
                let x: Float = f[i]
                sum += x * x
                lpv += k * (x - lpv)
                bassSum += lpv * lpv
                ring[ringPos] = x
                ringPos = (ringPos + 1) % N
            }
        }
        lp = lpv
        let rms: Float = (sum / Float(n)).squareRoot()
        let bass: Float = (bassSum / Float(n)).squareRoot()
        let bands: [Float] = analyze()
        let b0 = SIMD4<Float>(bands[0], bands[1], bands[2], bands[3])
        let b1 = SIMD4<Float>(bands[4], bands[5], bands[6], bands[7])
        SharedState.shared.update { s in
            s.rawLevel = rms
            s.rawBass = bass
            s.rawBands0 = b0
            s.rawBands1 = b1
        }
    }

    private func analyze() -> [Float] {
        guard let setup = fftSetup else { return [Float](repeating: 0, count: 8) }
        let N = fftN
        let half = N / 2
        var frame = [Float](repeating: 0, count: N)
        for i in 0..<N {
            frame[i] = ring[(ringPos + i) % N] * window[i]
        }
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        let l2 = log2n
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                guard let rb = rp.baseAddress, let ib = ip.baseAddress else { return }
                var split = DSPSplitComplex(realp: rb, imagp: ib)
                frame.withUnsafeBufferPointer { fp in
                    guard let fb = fp.baseAddress else { return }
                    fb.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, l2, FFTDirection(FFT_FORWARD))
                mags.withUnsafeMutableBufferPointer { mp in
                    guard let mb = mp.baseAddress else { return }
                    vDSP_zvmags(&split, 1, mb, 1, vDSP_Length(half))
                }
            }
        }
        var out: [Float] = []
        for b in 0..<8 {
            let lo: Int = edges[b]
            let hi: Int = min(edges[b + 1], half)
            var s: Float = 0
            for i in lo..<hi { s += mags[i] }
            let avg: Float = s / Float(max(1, hi - lo))
            out.append(avg.squareRoot())
        }
        return out
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.stream = nil
        SharedState.shared.update { $0.audioActive = false; $0.rawLevel = 0; $0.rawBass = 0 }
    }
}
