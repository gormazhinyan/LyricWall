import Accelerate
import CoreMedia
import Foundation
import QuartzCore

final class SongListener: @unchecked Sendable {
    struct Recording: Sendable {
        let samples: [Float]
        let heard: [Bool]

        func coverage(_ from: Double, _ to: Double) -> Double {
            let a = max(0, Int(from * 10))
            let b = min(heard.count, Int((to * 10).rounded(.up)))
            guard b > a else { return 0 }
            return Double(heard[a..<b].filter { $0 }.count) / Double(b - a)
        }
    }

    static let rate = 16_000
    private static let taps: [Float] = {
        let n = 47
        let cut = 7_200.0 / 48_000
        var h = (0..<n).map { i -> Double in
            let x = Double(i - n / 2)
            let sinc = x == 0 ? 2 * cut : sin(2 * .pi * cut * x) / (.pi * x)
            return sinc * (0.54 - 0.46 * cos(2 * .pi * Double(i) / Double(n - 1)))
        }
        let sum = h.reduce(0, +)
        h = h.map { $0 / sum }
        return h.map(Float.init)
    }()

    private let lock = NSLock()
    private var samples: [Float] = []
    private var heard: [Bool] = []
    private var tail: [Float] = []
    private var playing = false
    private var position = 0.0
    private var at = 0.0
    private var cursor: Double?

    func begin(duration: Double) {
        lock.withLock {
            samples = [Float](repeating: 0, count: Int(duration * Double(Self.rate)) + Self.rate)
            heard = [Bool](repeating: false, count: Int(duration * 10) + 10)
            tail = []
            cursor = nil
            playing = false
        }
    }

    func cancel() {
        lock.withLock {
            samples = []
            heard = []
            tail = []
            cursor = nil
            playing = false
        }
    }

    func clock(position p: Double, playing on: Bool) {
        lock.withLock {
            let known = p.isFinite && p >= 0 && p <= Double(heard.count) / 10 + 5
            position = known ? p : 0
            at = CACurrentMediaTime()
            playing = on && known
        }
    }

    func snapshot() -> Recording {
        lock.withLock { Recording(samples: samples, heard: heard) }
    }

    func add(_ input: UnsafeBufferPointer<Float>, time: Double) {
        lock.withLock {
            guard !samples.isEmpty, playing, time.isFinite, abs(time - at) < 2 else {
                cursor = nil
                tail = []
                return
            }
            let expected = position + time - at
            if let c = cursor, abs(c - expected) < 0.15 { cursor = c } else {
                cursor = expected
                tail = []
            }
            tail.append(contentsOf: input)
            let n = Self.taps.count
            let count = (tail.count - n) / 3 + 1
            guard tail.count >= n, count > 0 else { return }
            var out = [Float](repeating: 0, count: count)
            vDSP_desamp(tail, 3, Self.taps, &out, vDSP_Length(count), vDSP_Length(n))
            tail.removeFirst(count * 3)
            guard let start = cursor else { return }
            let first = Int(start * Double(Self.rate))
            for i in 0..<count where first + i >= 0 && first + i < samples.count { samples[first + i] = out[i] }
            let end = start + Double(count) / Double(Self.rate)
            for k in max(0, Int(start * 10))...max(0, Int(end * 10)) where k < heard.count { heard[k] = true }
            cursor = end
        }
    }

    static func wav(_ samples: [Float]) -> Data {
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: "RIFF".utf8); put(36 + bytes); d.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        d.append(contentsOf: "data".utf8); put(bytes)
        let peak = max(0.05, vDSP.maximumMagnitude(samples))
        for s in samples { put(Int16(max(-1, min(1, s / peak * 0.95)) * 32_000)) }
        return d
    }
}
