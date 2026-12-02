import Foundation

/// Stored calibration (SPEC "Calibration"): noise floor, tuning offset, latency.
public struct CalibrationData: Sendable, Codable, Equatable {
    public var noiseFloorRMS: Double
    /// Whole-instrument offset from A440 equal temperament, in cents (negative = flat).
    public var tuningCents: Double
    /// Median delay from the visual beat to the detected attack, seconds. Subtracted from every event.
    public var latency: Double
    public var date: Date

    public init(noiseFloorRMS: Double = 0, tuningCents: Double = 0, latency: Double = 0, date: Date = Date()) {
        self.noiseFloorRMS = noiseFloorRMS
        self.tuningCents = tuningCents
        self.latency = latency
        self.date = date
    }

    public static let uncalibrated = CalibrationData(noiseFloorRMS: 0, tuningCents: 0, latency: 0, date: .distantPast)
    public var isCalibrated: Bool { date != .distantPast }
}

public enum CalibrationMath {
    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// Noise floor: median RMS over short blocks of silence (median ignores a stray click).
    public static func noiseFloorRMS(_ x: [Float], blockSize: Int = 1024) -> Double {
        guard x.count >= blockSize else { return rms(x[...]) }
        var values: [Double] = []
        var i = 0
        while i + blockSize <= x.count {
            values.append(rms(x[i..<(i + blockSize)]))
            i += blockSize
        }
        return median(values) ?? 0
    }

    public static func rms(_ x: ArraySlice<Float>) -> Double {
        guard !x.isEmpty else { return 0 }
        return (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(x.count)).squareRoot()
    }

    /// Tuning offset from frequency readings of known notes (e.g. A4 and middle C).
    /// Each entry's readings are reduced to a median, then the cent offsets are averaged.
    public static func tuningCents(readings: [(midi: Int, frequencies: [Double])]) -> Double? {
        let offsets = readings.compactMap { r -> Double? in
            guard let f = median(r.frequencies.filter { $0 > 0 }) else { return nil }
            return Pitch.cents(from: Pitch.frequency(midi: r.midi), to: f)
        }
        guard !offsets.isEmpty else { return nil }
        return offsets.reduce(0, +) / Double(offsets.count)
    }

    /// Latency: median of (attack time − beat time) for each beat that has an attack
    /// within `maxOffset` after it (or slightly before, for players who anticipate).
    public static func latency(beatTimes: [Double], attackTimes: [Double], maxOffset: Double = 0.5) -> (median: Double, matched: Int)? {
        var offsets: [Double] = []
        for b in beatTimes {
            if let a = attackTimes.filter({ $0 >= b - 0.15 && $0 <= b + maxOffset }).min(by: { abs($0 - b) < abs($1 - b) }) {
                offsets.append(a - b)
            }
        }
        guard let m = median(offsets) else { return nil }
        return (m, offsets.count)
    }
}
