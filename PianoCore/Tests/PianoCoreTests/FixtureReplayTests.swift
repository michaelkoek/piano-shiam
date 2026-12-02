import Foundation
import Testing
@testable import PianoCore

/// Replays Phase 0 recordings from the phone (fixtures/phase0-run*/) through the detector.
/// Skipped when the fixtures are absent. Run: swift test --filter FixtureReplay
enum Fixtures {
    static let dir: URL? = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../fixtures/\(ProcessInfo.processInfo.environment["FIXTURE_RUN"] ?? "phase0-run1")").standardized
        return FileManager.default.fileExists(atPath: url.appending(path: "records.json").path) ? url : nil
    }()
}

@Suite(.enabled(if: Fixtures.dir != nil))
struct FixtureReplay {
    static var dir: URL? { Fixtures.dir }

    struct Row: Decodable { var stepID: Int; var section: String; var method: String; var expected: [Int]; var verdict: String; var detected: [Int]? }

    static func clip(_ step: Int) -> (samples: [Float], sampleRate: Int)? {
        guard let dir, let d = try? Data(contentsOf: dir.appending(path: String(format: "clips/step-%03d.wav", step))) else { return nil }
        return WAVWriter.read(d)
    }

    @Test func harmonicCheck() throws {
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: Self.dir!.appending(path: "records.json")))
            .filter { $0.method == "pitch" }
        print("step exp→det  verdict | amplitude (×1000) at harmonics 1..6 of the LOWER octave; odd harmonics ≈ 0 means the lower note was not played")
        for r in rows {
            guard let (x, sr) = Self.clip(r.stepID) else { continue }
            let exp = r.expected[0]
            let det = r.detected?.first ?? exp
            let low = det < exp ? det : exp - 12
            let start = Int(0.32 * Double(sr)), end = min(x.count, Int(0.82 * Double(sr)))
            guard end > start else { continue }
            let seg = Array(x[start..<end])
            let a = (1...6).map { Goertzel.amplitude(seg, frequency: Double($0) * Pitch.frequency(midi: low), sampleRate: Double(sr)) * 1000 }
            let odd = a[0] + a[2] + a[4], even = a[1] + a[3] + a[5]
            print(String(format: "%3d %4@→%-4@ %-9@ low=%-4@ ", r.stepID, Pitch.name(midi: exp), Pitch.name(midi: det), r.verdict, Pitch.name(midi: low))
                  + a.map { String(format: "%6.2f", $0) }.joined(separator: " ") + String(format: "  odd/even %.2f", odd / max(even, 1e-9)))
        }
    }
}

extension FixtureReplay {
    /// For timeouts the clip is the last 2 s before giving up. Report its level and the strongest semitone.
    @Test func notHeardClips() throws {
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: Self.dir!.appending(path: "records.json")))
            .filter { $0.method == "pitch" && ($0.verdict == "not-heard" || $0.expected[0] < 48) }
        for r in rows {
            guard let (x, sr) = Self.clip(r.stepID) else { continue }
            let rms = CalibrationMath.rms(x[...])
            var peak: Float = 0; for s in x { peak = max(peak, abs(s)) }
            // strongest fundamental-ish among C1...C5 using sum of first 3 harmonics
            var best = (0, 0.0)
            for m in 24...72 {
                let s = (1...3).reduce(0.0) { $0 + Goertzel.amplitude(x, frequency: Double($1) * Pitch.frequency(midi: m), sampleRate: Double(sr)) }
                if s > best.1 { best = (m, s) }
            }
            let e = r.expected[0]
            let atExp = (1...3).reduce(0.0) { $0 + Goertzel.amplitude(x, frequency: Double($1) * Pitch.frequency(midi: e), sampleRate: Double(sr)) }
            print(String(format: "NH %3d %-4@ %-9@ len %.1fs rms %.4f (%.0f dB) peak %.3f  strongest %@ (%.2f)  at expected %.2f",
                         r.stepID, Pitch.name(midi: e), r.verdict, Double(x.count) / Double(sr), rms, 20 * log10(max(rms, 1e-9)), peak,
                         Pitch.name(midi: best.0), best.1 * 1000, atExp * 1000))
        }
    }
}
