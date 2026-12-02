import Accelerate

/// Linear (non-circular) autocorrelation via FFT, using vDSP's packed real FFT.
/// r(τ) = Σ_{j=0}^{N-1-τ} x[j]·x[j+τ] for τ in 0..<N.
/// Not thread-safe: one instance per analysis thread.
public final class Autocorrelator {
    public let maxInputLength: Int
    private let log2n: vDSP_Length
    private let n: Int
    private let setup: FFTSetup
    private var real: [Float]
    private var imag: [Float]
    private var padded: [Float]

    public init(maxInputLength: Int) {
        precondition(maxInputLength > 1)
        self.maxInputLength = maxInputLength
        var l = 1
        while (1 << l) < 2 * maxInputLength { l += 1 }
        log2n = vDSP_Length(l)
        n = 1 << l
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        real = [Float](repeating: 0, count: n / 2)
        imag = [Float](repeating: 0, count: n / 2)
        padded = [Float](repeating: 0, count: n)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Writes r(0..<x.count) into `output` (resized as needed).
    public func autocorrelate(_ x: UnsafeBufferPointer<Float>, into output: inout [Float]) {
        let count = x.count
        precondition(count <= maxInputLength)
        if output.count != count { output = [Float](repeating: 0, count: count) }
        guard count > 0 else { return }

        // Zero-pad to n (>= 2N) so the circular correlation equals the linear one.
        padded.withUnsafeMutableBufferPointer { p in
            p.baseAddress!.update(from: x.baseAddress!, count: count)
            (p.baseAddress! + count).update(repeating: 0, count: n - count)
        }

        let half = n / 2
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                padded.withUnsafeBufferPointer { pp in
                    pp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))

                // Power spectrum. Packed format: realp[0] = DC, imagp[0] = Nyquist.
                let dc = rp[0] * rp[0]
                let nyquist = ip[0] * ip[0]
                vDSP_zvmags(&split, 1, rp.baseAddress!, 1, vDSP_Length(half))
                rp[0] = dc
                vDSP_vclr(ip.baseAddress!, 1, vDSP_Length(half))
                ip[0] = nyquist

                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                padded.withUnsafeMutableBufferPointer { pp in
                    pp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(half))
                    }
                }
            }
        }

        // Rescale so r(0) equals the directly computed energy (vDSP scaling factors cancel out).
        var energy: Float = 0
        vDSP_svesq(x.baseAddress!, 1, &energy, vDSP_Length(count))
        let scale = padded[0] != 0 ? energy / padded[0] : 0
        output.withUnsafeMutableBufferPointer { o in
            padded.withUnsafeBufferPointer { p in
                var s = scale
                vDSP_vsmul(p.baseAddress!, 1, &s, o.baseAddress!, 1, vDSP_Length(count))
            }
        }
    }
}
