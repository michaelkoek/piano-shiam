import Foundation
import Testing
@testable import PianoCore

@Suite(.enabled(if: Fixtures.dir != nil && ProcessInfo.processInfo.environment["FIXTURE_DEBUG"] != nil))
struct FixtureDebug {
    static var steps: [Int] { (ProcessInfo.processInfo.environment["FIXTURE_STEPS"] ?? "").split(separator: ",").compactMap { Int($0) } }

    @Test func frames() throws {
        for step in Self.steps {
            let (x, sr) = try #require(FixtureReplay.clip(step))
            // harmonic profile of whole post-attack segment against several candidates
            let seg = Array(x[min(x.count, Int(0.3 * Double(sr)))..<min(x.count, Int(0.8 * Double(sr)))])
            var top: [(Int, Double)] = []
            for m in 33...96 {
                top.append((m, Goertzel.amplitude(seg, frequency: Pitch.frequency(midi: m), sampleRate: Double(sr))))
            }
            top.sort { $0.1 > $1.1 }
            print("DBG \(step) len \(String(format: "%.2f", Double(x.count) / Double(sr)))s strongest bins: " + top.prefix(6).map { "\(Pitch.name(midi: $0.0))=\(String(format: "%.2f", $0.1 * 1000))" }.joined(separator: " "))
            let p = DetectionPipeline(sampleRate: Double(sr), noiseFloorRMS: 0.000286, tuningCents: -0.9)
            var i = 0
            while i < x.count {
                let s = p.process(Array(x[i..<min(x.count, i + 256)]))
                if let f = s.lastFrame, let e = f.estimate, Double(f.sample) / Double(sr) > 0.15, Double(f.sample) / Double(sr) < 0.45 {
                    print(String(format: "DBG %d t=%.3f L=%d f=%.1f clar=%.2f rms=%.4f gated=%@", step, Double(f.sample) / Double(sr), f.windowLength, e.frequency, e.clarity, e.rms, f.gated ? "y" : "n"))
                }
                for a in s.attacks { print("DBG \(step) ATTACK \(String(format: "%.3f", Double(a) / Double(sr)))") }
                for n in s.notes { print("DBG \(step) NOTE \(n.kind) \(Pitch.name(midi: n.midi)) raw \(Pitch.name(midi: n.rawMidi)) at \(String(format: "%.3f", Double(n.decisionSample) / Double(sr)))") }
                i += 256
            }
        }
    }
}
