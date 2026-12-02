import Foundation

/// Minimal 16-bit PCM mono WAV encoder, for exporting Phase 0 clips as test fixtures.
public enum WAVWriter {
    public static func data(samples: [Float], sampleRate: Int) -> Data {
        var d = Data()
        let dataBytes = samples.count * 2
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataBytes))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(dataBytes))
        d.reserveCapacity(d.count + dataBytes)
        for s in samples {
            let v = Int16(max(-1, min(1, s)) * 32767)
            u16(UInt16(bitPattern: v))
        }
        return d
    }

    /// Reads back what `data(samples:sampleRate:)` writes (used by tests and by fixture loading).
    public static func read(_ d: Data) -> (samples: [Float], sampleRate: Int)? {
        guard d.count >= 44, String(decoding: d[0..<4], as: UTF8.self) == "RIFF" else { return nil }
        func u32(_ o: Int) -> UInt32 { d[o..<(o + 4)].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) } }
        func u16(_ o: Int) -> UInt16 { UInt16(d[o]) | UInt16(d[o + 1]) << 8 }
        var offset = 12
        var rate = 0, channels = 1, bits = 16
        while offset + 8 <= d.count {
            let id = String(decoding: d[offset..<(offset + 4)], as: UTF8.self)
            let size = Int(u32(offset + 4))
            if id == "fmt " {
                channels = Int(u16(offset + 10)); rate = Int(u32(offset + 12)); bits = Int(u16(offset + 22))
            } else if id == "data" {
                guard bits == 16 else { return nil }
                let frames = min(size, d.count - offset - 8) / (2 * channels)
                var out = [Float](repeating: 0, count: frames)
                for i in 0..<frames {
                    let o = offset + 8 + i * 2 * channels
                    out[i] = Float(Int16(bitPattern: u16(o))) / 32767
                }
                return (out, rate)
            }
            offset += 8 + size + (size & 1)
        }
        return nil
    }
}
