import Foundation

/// Single-frequency DFT (Goertzel) with a Hann window.
public enum Goertzel {
    /// Amplitude estimate of a sinusoid at `frequency` in `x`.
    /// A pure sine of amplitude A at that frequency returns ≈ A.
    public static func amplitude(_ x: UnsafeBufferPointer<Float>, frequency: Double, sampleRate: Double) -> Double {
        let n = x.count
        guard n > 1, frequency > 0, frequency < sampleRate / 2 else { return 0 }
        let w = 2 * Double.pi * frequency / sampleRate
        let coeff = 2 * cos(w)
        var s1 = 0.0, s2 = 0.0
        let hannStep = 2 * Double.pi / Double(n - 1)
        var windowSum = 0.0
        for i in 0..<n {
            let h = 0.5 - 0.5 * cos(hannStep * Double(i))
            windowSum += h
            let s0 = Double(x[i]) * h + coeff * s1 - s2
            s2 = s1
            s1 = s0
        }
        let re = s1 - s2 * cos(w)
        let im = s2 * sin(w)
        return 2 * (re * re + im * im).squareRoot() / windowSum
    }

    public static func amplitude(_ x: [Float], frequency: Double, sampleRate: Double) -> Double {
        x.withUnsafeBufferPointer { amplitude($0, frequency: frequency, sampleRate: sampleRate) }
    }
}
