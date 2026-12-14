import Accelerate
import Foundation
import os

// MARK: - RT-Safe Soft-Knee Limiter (prevents harsh digital clipping on boosted audio)

enum AudioSoftLimiter {
    static let threshold: Float = 0.95
    static let ceiling: Float = 1.0
    static var headroom: Float { ceiling - threshold }

    @inline(__always)
    static func apply(_ sample: Float) -> Float {
        let absVal = abs(sample)
        guard absVal > threshold else { return sample }
        let overshoot = absVal - threshold
        let compressed = threshold + headroom * (overshoot / (overshoot + headroom))
        return sample >= 0 ? compressed : -compressed
    }

    @inline(__always)
    static func processBuffer(_ buffer: UnsafeMutablePointer<Float>, sampleCount: Int) {
        guard sampleCount > 0 else { return }
        var peak: Float = 0
        vDSP_maxmgv(buffer, 1, &peak, vDSP_Length(sampleCount))
        guard peak > threshold else { return }
        for i in 0..<sampleCount {
            buffer[i] = apply(buffer[i])
        }
    }
}

// MARK: - RT-Safe 10-Band Biquad Graphic EQ (vDSP_biquad)

final class AudioBiquadEQ: @unchecked Sendable {
    private let sectionCount = EQSettings.bandCount
    private let delayCapacity: Int
    private let scratchCapacity = 8192
    private var sampleRate: Double

    // Lock guarding activeSetup swaps and delay/scratch access between main and HAL RT queue.
    // HAL queue uses trylock so it never blocks or waits on the audio thread.
    private let lock: os_unfair_lock_t
    private nonisolated(unsafe) var activeSetup: vDSP_biquad_Setup?
    private nonisolated(unsafe) var isEnabled: Bool = false

    // Fixed pre-allocated delay & scratch buffers (zero Swift CoW / exclusivity issues)
    private let delayLeftPtr: UnsafeMutablePointer<Float>
    private let delayRightPtr: UnsafeMutablePointer<Float>
    private let scratchLeftPtr: UnsafeMutablePointer<Float>
    private let scratchRightPtr: UnsafeMutablePointer<Float>
    private var currentSettings: EQSettings = .flat

    init(sampleRate: Double) {
        self.sampleRate = max(8000, sampleRate)
        let delayLen = 2 * (EQSettings.bandCount + 1)
        self.delayCapacity = delayLen
        self.lock = .allocate(capacity: 1)
        self.lock.initialize(to: os_unfair_lock())
        self.delayLeftPtr = .allocate(capacity: delayLen)
        self.delayRightPtr = .allocate(capacity: delayLen)
        self.scratchLeftPtr = .allocate(capacity: scratchCapacity)
        self.scratchRightPtr = .allocate(capacity: scratchCapacity)
        self.delayLeftPtr.initialize(repeating: 0, count: delayLen)
        self.delayRightPtr.initialize(repeating: 0, count: delayLen)
        self.scratchLeftPtr.initialize(repeating: 0, count: scratchCapacity)
        self.scratchRightPtr.initialize(repeating: 0, count: scratchCapacity)
        update(settings: .flat)
    }

    deinit {
        os_unfair_lock_lock(lock)
        isEnabled = false
        let setup = activeSetup
        activeSetup = nil
        os_unfair_lock_unlock(lock)

        if let setup {
            vDSP_biquad_DestroySetup(setup)
        }
        delayLeftPtr.deallocate()
        delayRightPtr.deallocate()
        scratchLeftPtr.deallocate()
        scratchRightPtr.deallocate()
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    func updateSampleRate(_ newRate: Double) {
        let clamped = max(8000, newRate)
        os_unfair_lock_lock(lock)
        guard abs(clamped - sampleRate) > 1.0 else {
            os_unfair_lock_unlock(lock)
            return
        }
        sampleRate = clamped
        delayLeftPtr.update(repeating: 0, count: delayCapacity)
        delayRightPtr.update(repeating: 0, count: delayCapacity)
        let settings = currentSettings
        os_unfair_lock_unlock(lock)
        update(settings: settings)
    }

    func update(settings: EQSettings) {
        os_unfair_lock_lock(lock)
        let rate = sampleRate
        os_unfair_lock_unlock(lock)

        let coeffs = Self.peakingCoefficients(gains: settings.clampedGains, sampleRate: rate)
        let newSetup = coeffs.withUnsafeBufferPointer { ptr in
            vDSP_biquad_CreateSetup(ptr.baseAddress!, vDSP_Length(sectionCount))
        }

        os_unfair_lock_lock(lock)
        currentSettings = settings
        // A flat EQ changes nothing (same 0.05 dB threshold as the coefficients): skip the filters.
        isEnabled = settings.isEnabled && settings.clampedGains.contains { abs($0) >= 0.05 }
        let old = activeSetup
        activeSetup = newSetup
        os_unfair_lock_unlock(lock)

        if let old {
            vDSP_biquad_DestroySetup(old)
        }
    }

    /// Processes interleaved stereo Float32 buffer in-place on the real-time HAL thread.
    @inline(__always)
    func processInterleavedStereo(_ data: UnsafeMutablePointer<Float>, frameCount: Int) {
        guard frameCount > 0, frameCount <= scratchCapacity else { return }
        guard os_unfair_lock_trylock(lock) else { return }
        defer { os_unfair_lock_unlock(lock) }

        guard isEnabled, let setup = activeSetup else { return }

        let lPtr = scratchLeftPtr
        let rPtr = scratchRightPtr
        for i in 0..<frameCount {
            lPtr[i] = data[i * 2]
            rPtr[i] = data[i * 2 + 1]
        }

        vDSP_biquad(setup, delayLeftPtr, lPtr, 1, lPtr, 1, vDSP_Length(frameCount))
        vDSP_biquad(setup, delayRightPtr, rPtr, 1, rPtr, 1, vDSP_Length(frameCount))

        for i in 0..<frameCount {
            let l = lPtr[i]
            let r = rPtr[i]
            data[i * 2] = l.isFinite ? l : 0
            data[i * 2 + 1] = r.isFinite ? r : 0
        }
    }

    // Audio EQ Cookbook Peaking EQ coefficients in vDSP layout [b0, b1, b2, a1, a2]
    private static func peakingCoefficients(gains: [Float], sampleRate: Double) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(EQSettings.bandCount * 5)
        let q: Double = 1.41421356

        for (idx, band) in EQBand.allCases.enumerated() {
            let db = Double(gains.indices.contains(idx) ? gains[idx] : 0)
            let freq = min(band.frequency, sampleRate * 0.45)

            if abs(db) < 0.05 {
                // Unity pass-through
                result.append(contentsOf: [1.0, 0.0, 0.0, 0.0, 0.0])
                continue
            }

            let a = pow(10.0, db / 40.0)
            let omega = 2.0 * Double.pi * freq / sampleRate
            let sinW = sin(omega)
            let cosW = cos(omega)
            let alpha = sinW / (2.0 * q)

            let b0 = 1.0 + alpha * a
            let b1 = -2.0 * cosW
            let b2 = 1.0 - alpha * a
            let a0 = 1.0 + alpha / a
            let a1 = -2.0 * cosW
            let a2 = 1.0 - alpha / a

            result.append(contentsOf: [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0])
        }
        return result
    }
}
