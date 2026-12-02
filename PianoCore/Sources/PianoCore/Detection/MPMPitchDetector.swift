import Accelerate

/// Result of one pitch analysis frame.
public struct PitchEstimate: Sendable, Equatable {
    public var frequency: Double
    /// Peak value of the normalised square difference function, 0...1.
    public var clarity: Double
    public var rms: Double

    public init(frequency: Double, clarity: Double, rms: Double) {
        self.frequency = frequency
        self.clarity = clarity
        self.rms = rms
    }
}

/// McLeod Pitch Method (McLeod & Wyvill, "A smarter way to find pitch", 2005).
/// Not thread-safe: one instance per analysis thread.
public final class MPMPitchDetector {
    public let sampleRate: Double
    /// Pick the first key maximum at or above this fraction of the highest one.
    public var cutoff: Double = 0.93
    /// Ignore key maxima below this NSDF value.
    public var smallCutoff: Double = 0.5

    private let correlator: Autocorrelator
    private var r: [Float] = []
    private var prefix: [Double] = []
    private var nsdf: [Double] = []

    public init(sampleRate: Double, maxWindow: Int) {
        self.sampleRate = sampleRate
        correlator = Autocorrelator(maxInputLength: maxWindow)
    }

    /// - Parameters:
    ///   - x: analysis window.
    ///   - minFrequency/maxFrequency: search range. Lag range is also capped at x.count / 2.
    public func estimate(_ x: UnsafeBufferPointer<Float>, minFrequency: Double, maxFrequency: Double) -> PitchEstimate? {
        let n = x.count
        guard n >= 64 else { return nil }
        var ms: Float = 0
        vDSP_measqv(x.baseAddress!, 1, &ms, vDSP_Length(n))
        let rms = Double(ms).squareRoot()
        guard rms > 0 else { return nil }

        let tauMin = max(2, Int((sampleRate / maxFrequency).rounded(.down)))
        let tauMax = min(n / 2, Int((sampleRate / minFrequency).rounded(.up)) + 1)
        guard tauMax > tauMin + 2 else { return nil }

        correlator.autocorrelate(x, into: &r)

        // Prefix sums of squares for m'(τ) = Σ_{j=0}^{N-1-τ} (x_j² + x_{j+τ}²).
        if prefix.count != n + 1 { prefix = [Double](repeating: 0, count: n + 1) }
        for i in 0..<n { prefix[i + 1] = prefix[i] + Double(x[i]) * Double(x[i]) }
        let total = prefix[n]

        if nsdf.count < tauMax + 2 { nsdf = [Double](repeating: 0, count: tauMax + 2) }
        for tau in 0...(tauMax + 1) where tau < n {
            let m = prefix[n - tau] + (total - prefix[tau])
            nsdf[tau] = m > 0 ? 2 * Double(r[tau]) / m : 0
        }

        // Key maxima: highest point of each positive region after the first negative-going zero crossing.
        var keyMaxima: [(tau: Int, value: Double)] = []
        var tau = 1
        while tau < tauMax, nsdf[tau] > 0 { tau += 1 } // skip the τ=0 lobe
        var inPositive = false
        var best = (tau: 0, value: -Double.infinity)
        while tau <= tauMax {
            let v = nsdf[tau]
            if v > 0 {
                if !inPositive { inPositive = true; best = (0, -Double.infinity) }
                if v > best.value, tau > 0, tau < n - 1, v >= nsdf[tau - 1], v >= nsdf[tau + 1] {
                    best = (tau, v)
                }
            } else if inPositive {
                inPositive = false
                if best.tau >= tauMin { keyMaxima.append(best) }
            }
            tau += 1
        }
        if inPositive, best.tau >= tauMin, best.tau < tauMax { keyMaxima.append(best) }

        guard let highest = keyMaxima.map(\.value).max(), highest >= smallCutoff else {
            return PitchEstimate(frequency: 0, clarity: max(0, keyMaxima.map(\.value).max() ?? 0), rms: rms)
        }
        let threshold = cutoff * highest
        guard let chosen = keyMaxima.first(where: { $0.value >= threshold }) else { return nil }

        // Parabolic interpolation around the chosen lag.
        let t = chosen.tau
        let a = nsdf[t - 1], b = nsdf[t], c = nsdf[t + 1]
        let denom = a - 2 * b + c
        let shift = denom != 0 ? 0.5 * (a - c) / denom : 0
        let refinedTau = Double(t) + max(-1, min(1, shift))
        let refinedValue = b - 0.25 * (a - c) * shift

        return PitchEstimate(frequency: sampleRate / refinedTau, clarity: min(1, refinedValue), rms: rms)
    }
}
