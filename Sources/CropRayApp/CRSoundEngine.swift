import AVFoundation
import CropRayCore
import Foundation

/// Motor sonoro unificado do Arsenal Ray Guns (preset 05 seco — mola dispersiva de aço de 40 estágios).
@MainActor
final class CRSoundEngine {
    static let shared = CRSoundEngine()

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayerIndex = 0
    private let format: AVAudioFormat
    private var isSetup = false
    private var bufferCache: [String: AVAudioPCMBuffer] = [:]
    private var idleStopTask: Task<Void, Never>?

    var isMuted: Bool = false

    private init() {
        self.format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    }

    private func ensureStarted() {
        if !isSetup {
            for _ in 0..<4 {
                let p = AVAudioPlayerNode()
                engine.attach(p)
                engine.connect(p, to: engine.mainMixerNode, format: format)
                players.append(p)
            }
            engine.mainMixerNode.outputVolume = 0.88
            isSetup = true
        }
        if !engine.isRunning {
            try? engine.start()
        }
        guard engine.isRunning else { return }
        for p in players where !p.isPlaying {
            p.play()
        }
    }

    private func scheduleIdleStop() {
        idleStopTask?.cancel()
        idleStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }
            for p in self.players { p.stop() }
            if self.engine.isRunning { self.engine.stop() }
        }
    }

    private func playCached(_ key: String, build: () -> AVAudioPCMBuffer) {
        guard !isMuted else { return }
        idleStopTask?.cancel()
        ensureStarted()
        guard engine.isRunning else { return }
        let buffer = bufferCache[key] ?? {
            let b = build()
            bufferCache[key] = b
            return b
        }()
        let player = players[nextPlayerIndex]
        nextPlayerIndex = (nextPlayerIndex + 1) % players.count
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        scheduleIdleStop()
    }

    func playArm() { playCached("arm") { Self.makeArmBuffer(format: self.format) } }
    func playHolster() { playCached("holster") { Self.makeHolsterBuffer(format: self.format) } }
    func playClick(pitch: Double = 1.0) {
        let key = String(format: "click-%.2f", pitch)
        playCached(key) { Self.makeClickBuffer(pitch: pitch, format: self.format) }
    }
    func playZap(pitch: Double = 1.0) {
        let key = String(format: "zap-%.2f", pitch)
        playCached(key) { Self.makeZapBuffer(pitch: pitch, format: self.format) }
    }
    func playMiss() { playCached("miss") { Self.makeMissBuffer(format: self.format) } }
    /// DESCARREGADA (EMPTY 0/1): the trigger pulled on a spent single-shot chamber dry-fires instead of zapping.
    func playEmptyClick() { playCached("empty") { Self.makeDryFireClick(format: self.format) } }

    nonisolated static func makeArmBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.28
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        var phase = 0.0
        var seed: UInt32 = 0x1357_9BDF
        for i in 0..<Int(count) {
            let t = Double(i) / sr
            let p = t / duration
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let click = (Double(seed >> 8) / Double(1 << 23) - 1.0) * exp(-t * 360.0) * 0.45
            let freq = (320.0 + 1_380.0 * pow(p, 1.25)) * (1.0 + 0.07 * sin(2 * .pi * 32.0 * t))
            phase += 2 * .pi * freq / sr
            let tone = tanh(2.2 * sin(phase)) / tanh(2.2)
            let env = min(1.0, t / 0.01) * pow(max(0.0, 1.0 - p), 0.55)
            ch[i] = Float(max(-0.98, min(0.98, tone * env * 0.48 + click)))
        }
        return buffer
    }

    nonisolated static func makeHolsterBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.20
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        var phase = 0.0
        var seed: UInt32 = 0x2468_ACE1
        for i in 0..<Int(count) {
            let t = Double(i) / sr
            let p = t / duration
            let freq = 1_240.0 * pow(210.0 / 1_240.0, pow(p, 0.85))
            phase += 2 * .pi * freq / sr
            let env = min(1.0, t / 0.004) * exp(-t * 15.0)
            let clickT = abs(t - 0.13)
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = (Double(seed >> 8) / Double(1 << 23) - 1.0)
            let latch = clickT < 0.009 ? noise * exp(-clickT * 340.0) * 0.34 : 0.0
            ch[i] = Float(max(-0.98, min(0.98, sin(phase) * env * 0.40 + latch)))
        }
        return buffer
    }

    nonisolated static func makeClickBuffer(pitch: Double, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.06
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        let freq = 700.0 * pitch
        var seed: UInt32 = 0x9E37_79B9
        for i in 0..<Int(count) {
            let t = Double(i) / sr
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let detent = (Double(seed >> 8) / Double(1 << 23) - 1.0) * exp(-t * 480.0) * 0.42
            let ping = (sin(2 * .pi * freq * t) + 0.35 * sin(2 * .pi * freq * 2.0 * t)) * exp(-t * 78.0) * 0.36
            ch[i] = Float(max(-0.98, min(0.98, detent + ping)))
        }
        return buffer
    }

    nonisolated static func makeZapBuffer(pitch: Double, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.44
        let count = Int(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        var exc = [Double](repeating: 0.0, count: count)
        let excLen = min(count, Int(0.085 * sr))
        var ph = 0.0
        var seed: UInt32 = 0x51A3_7C11
        for k in 0..<excLen {
            let t = Double(k) / sr
            let f = (380.0 + 1_950.0 * exp(-t * 48.0)) * pitch
            ph += 2.0 * .pi * f / sr
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let click = (Double(seed >> 8) / Double(1 << 23) - 1.0) * exp(-t * 320.0) * 0.90
            let pluck = sin(ph) * exp(-t * 28.0) * 0.85
            exc[k] = click + pluck
        }

        var dispersed = exc
        let coeff = 0.79
        for _ in 0..<40 {
            var x1 = 0.0
            var y1 = 0.0
            for i in 0..<count {
                let x = dispersed[i]
                let y = coeff * x + x1 - coeff * y1
                x1 = x
                y1 = y
                dispersed[i] = y
            }
        }

        let d1 = Int(0.112 * sr)
        var out = [Double](repeating: 0.0, count: count)
        var lp = 0.0
        for i in 0..<count {
            let t = Double(i) / sr
            var v = dispersed[i] * 0.94 + exc[i] * 0.24
            if i >= d1 { v += out[i - d1] * 0.18 }
            lp = lp + 0.42 * (v - lp)
            let raw = tanh(lp * 1.38)
            let tailDecay = t > 0.18 ? exp(-(t - 0.18) * 11.5) : 1.0
            let endFade = min(1.0, (duration - t) / 0.045)
            out[i] = raw * tailDecay * endFade
            ch[i] = Float(max(-0.96, min(0.96, out[i] * 0.92)))
        }
        return buffer
    }

    nonisolated static func makeMissBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let duration = 0.22
        let count = AVAudioFrameCount(sr * duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        var phase = 0.0
        var seed: UInt32 = 0x51A3_7C11
        for i in 0..<Int(count) {
            let t = Double(i) / sr
            let freq = 270.0 * exp(-4.8 * t) + 92.0
            phase += 2 * .pi * freq / sr
            let pulseA = exp(-t * 36.0) * min(1.0, t / 0.003)
            let t2 = max(0.0, t - 0.085)
            let pulseB = t >= 0.085 ? exp(-t2 * 32.0) * min(1.0, t2 / 0.003) * 0.78 : 0.0
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let grit = (Double(seed >> 8) / Double(1 << 23) - 1.0) * 0.24
            let body = tanh(2.8 * sin(phase)) / tanh(2.8)
            ch[i] = Float(max(-0.98, min(0.98, (body * 0.78 + grit) * (pulseA + pulseB) * 0.56)))
        }
        return buffer
    }

    /// 32 ms hollow dry-fire click: a noise transient, a 1420 Hz pin and a 240 Hz body. Ported verbatim from Raybox
    /// (`RayboxAudioHaptics.makeDryFireClick`), so the empty chamber sounds the same on both platforms.
    nonisolated static func makeDryFireClick(format: AVAudioFormat) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let frames = Int(sr * 0.032)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buf.frameLength = AVAudioFrameCount(frames)
        guard let ch = buf.floatChannelData?[0] else { return buf }
        var seed: UInt32 = 0x2F6E_2B11
        for i in 0..<frames {
            let t = Double(i) / sr
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(Double(seed >> 8) / 8_388_608.0 - 1.0) * Float(exp(-t * 520.0)) * 0.24
            let pin = Float(sin(2.0 * .pi * 1420.0 * t)) * Float(exp(-t * 210.0)) * 0.20
            let body = Float(sin(2.0 * .pi * 240.0 * t)) * Float(exp(-t * 140.0)) * 0.16
            ch[i] = max(-0.7, min(0.7, noise + pin + body))
        }
        return buf
    }
}
