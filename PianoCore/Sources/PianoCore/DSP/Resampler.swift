import Foundation

/// Offline windowed-sinc resampler (Blackman window). Used to feed the
/// Basic Pitch model, which expects 22050 Hz mono. Not for the realtime path.
public enum Resampler {
    public static func resample(_ input: [Float], from sourceRate: Double, to targetRate: Double, halfTaps: Int = 16) -> [Float] {
        guard !input.isEmpty, sourceRate > 0, targetRate > 0 else { return [] }
        if sourceRate == targetRate { return input }
        let ratio = targetRate / sourceRate
        let outCount = Int((Double(input.count) * ratio).rounded(.down))
        // Low-pass at the lower of the two Nyquist frequencies.
        let cutoff = min(1.0, ratio)
        let support = Double(halfTaps) / cutoff
        var output = [Float](repeating: 0, count: outCount)
        input.withUnsafeBufferPointer { x in
            for i in 0..<outCount {
                let center = Double(i) / ratio
                let lo = max(0, Int((center - support).rounded(.up)))
                let hi = min(input.count - 1, Int((center + support).rounded(.down)))
                if lo > hi { continue }
                var acc = 0.0, norm = 0.0
                for j in lo...hi {
                    let t = Double(j) - center
                    let u = t * cutoff
                    let sinc = u == 0 ? 1.0 : sin(Double.pi * u) / (Double.pi * u)
                    let wpos = (t / support + 1) / 2 // 0...1
                    let window = 0.42 - 0.5 * cos(2 * Double.pi * wpos) + 0.08 * cos(4 * Double.pi * wpos)
                    let k = sinc * window
                    acc += Double(x[j]) * k
                    norm += k
                }
                output[i] = norm != 0 ? Float(acc / norm) : 0
            }
        }
        return output
    }
}
