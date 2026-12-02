import Foundation
import Testing
@testable import PianoCore

/// Scores the detector against the labelled Phase 0 recordings (fixtures/phase0-run1/labels.json).
/// Each clip starts ~0.3 s before the attack. Skipped when fixtures are absent.
@Suite(.enabled(if: Fixtures.dir != nil))
struct FixtureScore {
    struct Labels: Decodable { var played: [String: Int] }
    struct Cal: Decodable { var noiseFloorRMS: Double; var tuningCents: Double }

    struct Outcome { var step: Int; var expected: Int; var played: Int; var detected: Int?; var raw: Int?; var delayMs: Double?; var attack: Bool; var guardUsed: Bool }

    static func score(config: DetectorConfig = DetectorConfig(), useExpected: Bool = true) throws -> [Outcome] {
        let dir = Fixtures.dir!
        let labels = try JSONDecoder().decode(Labels.self, from: Data(contentsOf: dir.appending(path: "labels.json")))
        let cal = try JSONDecoder().decode(Cal.self, from: Data(contentsOf: dir.appending(path: "calibration.json")))
        let rows = try JSONDecoder().decode([FixtureReplay.Row].self, from: Data(contentsOf: dir.appending(path: "records.json")))
        var expectedByStep: [Int: Int] = [:]
        for r in rows where r.method == "pitch" { expectedByStep[r.stepID] = r.expected[0] }
        var out: [Outcome] = []
        for (key, played) in labels.played.sorted(by: { Int($0.key)! < Int($1.key)! }) {
            let step = Int(key)!
            guard let (x, sr) = FixtureReplay.clip(step), let exp = expectedByStep[step] else { continue }
            let p = DetectionPipeline(sampleRate: Double(sr), config: config, noiseFloorRMS: cal.noiseFloorRMS, tuningCents: cal.tuningCents)
            if useExpected { p.expect([exp]) }
            let from = Int64(0.1 * Double(sr))
            var first: DetectedNote?
            var i = 0
            while i < x.count, first == nil {
                let step = p.process(Array(x[i..<min(x.count, i + 240)]))
                first = step.notes.first { $0.kind == .on && ($0.attackSample ?? $0.noteSample) >= from }
                i += 240
            }
            out.append(Outcome(step: step, expected: exp, played: played, detected: first?.midi, raw: first?.rawMidi,
                               delayMs: first.flatMap { n in n.attackSample.map { Double(n.decisionSample - $0) / Double(sr) * 1000 } },
                               attack: first?.attackSample != nil, guardUsed: first?.octaveGuardApplied ?? false))
        }
        return out
    }

    static func report(_ o: [Outcome], title: String) -> Double {
        let ok = o.filter { $0.detected == $0.played }
        let delays = ok.compactMap(\.delayMs).sorted()
        let acc = Double(ok.count) / Double(max(1, o.count))
        print(String(format: "SCORE %@: %d/%d = %.1f%%  attack found %d/%d  delay median %@ p90 %@",
                     title, ok.count, o.count, acc * 100, o.filter(\.attack).count, o.count,
                     CalibrationMath.median(delays).map { String(format: "%.0f", $0) } ?? "-",
                     delays.isEmpty ? "-" : String(format: "%.0f", delays[max(0, Int(Double(delays.count) * 0.9) - 1)])))
        for m in o where m.detected != m.played {
            print("  MISS step \(m.step) expected \(Pitch.name(midi: m.expected)) played \(Pitch.name(midi: m.played)) → \(m.detected.map(Pitch.name(midi:)) ?? "nothing") raw \(m.raw.map(Pitch.name(midi:)) ?? "-") guard \(m.guardUsed)")
        }
        return acc
    }

    @Test func detectorAgainstRecordings() throws {
        // Phase 0 targets on the owner's own piano: >= 95% correct, median delay < 120 ms.
        let outcomes = try Self.score()
        let acc = Self.report(outcomes, title: "with expected")
        #expect(acc >= 0.95)
        let delays = outcomes.filter { $0.detected == $0.played }.compactMap(\.delayMs)
        #expect((CalibrationMath.median(delays) ?? 999) < 120)
        _ = Self.report(try Self.score(useExpected: false), title: "no expected")
    }
}

extension FixtureScore {
    /// Attack detection on the recordings: one attack expected near 0.3 s (clip pre-roll),
    /// none later in the clip (no false re-triggers on a ringing note).
    @Test func attacksOnRecordings() throws {
        let labels = try JSONDecoder().decode(Labels.self, from: Data(contentsOf: Fixtures.dir!.appending(path: "labels.json")))
        let cal = try JSONDecoder().decode(Cal.self, from: Data(contentsOf: Fixtures.dir!.appending(path: "calibration.json")))
        for ratio in [1.8, 2.5, 3.5] {
            var found = 0, extra = 0, total = 0
            for key in labels.played.keys {
                guard let (x, sr) = FixtureReplay.clip(Int(key)!) else { continue }
                var cfg = OnsetDetector.Config(); cfg.riseRatio = ratio
                var o = OnsetDetector(sampleRate: Double(sr), noiseFloorRMS: cal.noiseFloorRMS, config: cfg)
                let t = x.withUnsafeBufferPointer { o.process($0) }.map { Double($0) / Double(sr) }
                total += 1
                if t.contains(where: { $0 > 0.2 && $0 < 0.42 }) { found += 1 }
                extra += t.filter { $0 >= 0.42 }.count
            }
            print(String(format: "ATTACKS ratio %.1f: found %d/%d, extra after 0.42 s: %d", ratio, found, total, extra))
        }
    }
}

extension FixtureScore {
    /// Replays each clip the way the session saw it: the first note-on after the step became
    /// active must be the key the owner played. Run 2 clips start with the previous note ringing.
    @Test func noPhantomFromRingingNote() throws {
        guard ProcessInfo.processInfo.environment["FIXTURE_RUN"] == "phase0-run2" else { return }
        let rows = try JSONDecoder().decode([FixtureReplay.Row].self, from: Data(contentsOf: Fixtures.dir!.appending(path: "records.json")))
        var ok = 0, total = 0
        for r in rows where r.method == "pitch" {
            guard let (x, sr) = FixtureReplay.clip(r.stepID) else { continue }
            let p = DetectionPipeline(sampleRate: Double(sr), noiseFloorRMS: 0.000286, tuningCents: -0.9)
            p.expect(r.expected)
            var ons: [(Int, Double)] = []
            var i = 0
            while i < x.count {
                for n in p.process(Array(x[i..<min(x.count, i + 240)])).notes where n.kind == .on {
                    ons.append((n.midi, Double(n.decisionSample) / Double(sr)))
                }
                i += 240
            }
            // ignore the note already sounding when the replay starts (first 0.1 s)
            let first = ons.first { $0.1 > 0.1 }
            total += 1
            if first?.0 == r.expected[0] { ok += 1 } else {
                print("PHANTOM step \(r.stepID) expected \(Pitch.name(midi: r.expected[0])) first \(first.map { "\(Pitch.name(midi: $0.0)) at \(String(format: "%.2f", $0.1))" } ?? "none") all \(ons.map { Pitch.name(midi: $0.0) })")
            }
        }
        print("RUN2 first note after start = expected: \(ok)/\(total)")
        // 92/97 after the D22 fix (was 87 on the phone). Remaining: 1 real phantom, 3 replay artefacts, 1 clip without the key.
        #expect(ok >= 92)
    }
}
