import Foundation
import Testing
@testable import PianoCore

@Suite struct TestPlanTests {
    @Test func standardPlanMatchesSpec() {
        let plan = TestPlan.standard()
        #expect(plan.filter { $0.section == .singles }.count == 29 * 3) // 29 white keys C2...C6
        #expect(plan.filter { $0.section == .pedal }.count == 10)
        #expect(plan.filter { $0.section == .chords2 }.allSatisfy { $0.expected.count == 2 })
        #expect(plan.filter { $0.section == .chords3 }.count == 10)
        #expect(plan.map(\.id) == Array(plan.indices))
        // No octaves inside chords (SPEC: they cannot be separated reliably).
        for s in plan where s.section.isChord {
            for a in s.expected { for b in s.expected where b > a { #expect((b - a) % 12 != 0) } }
        }
    }
}

@Suite struct Phase0SessionTests {
    let sr = 48000.0

    /// Plays a short plan into the session with synthetic tones and checks the records.
    @Test func runsSinglesAndChords() {
        let plan = [
            TestStep(id: 0, section: .singles, expected: [60], pass: 1),
            TestStep(id: 1, section: .singles, expected: [62], pass: 1),
            TestStep(id: 2, section: .chords3, expected: [60, 64, 67], pass: 1),
        ]
        let synth = ToneSynthesizer(sampleRate: sr)
        let audio = synth.render([
            .init(midi: 60, start: 0.3, duration: 0.6),
            .init(midi: 64, start: 1.6, duration: 0.6), // wrong note for step 1
            .init(midi: 60, start: 3.0, duration: 1.0, amplitude: 0.2),
            .init(midi: 64, start: 3.0, duration: 1.0, amplitude: 0.2),
            .init(midi: 67, start: 3.0, duration: 1.0, amplitude: 0.2),
        ], duration: 5.5, noiseRMS: 0.001)

        let pipeline = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)
        let session = Phase0Session(plan: plan)
        session.start(at: 0, pipeline: pipeline)
        var records: [AttemptRecord] = []
        var bpRequests: [BasicPitchRequest] = []
        var completed = false
        var i = 0
        while i < audio.count {
            let step = pipeline.process(Array(audio[i..<min(audio.count, i + 256)]))
            for out in session.consume(step, pipeline: pipeline) {
                switch out {
                case .finished(let r, _): records.append(r)
                case .basicPitch(let req): bpRequests.append(req)
                case .completed: completed = true
                case .advanced: break
                }
            }
            i += 256
        }
        #expect(completed)
        #expect(records.count == 3)
        #expect(records[0].verdict == .correct)
        #expect(records[1].verdict == .wrong)
        #expect(records[1].detected == [64])
        #expect(records[2].method == .verifier)
        #expect(records[2].verdict == .allHeard, "\(records[2].noteScores)")
        #expect((records[0].delayMs ?? 999) < 120)
        #expect(bpRequests.count == 1)

        // Basic Pitch path with a fake model that "hears" C, E and G at the attack.
        if let req = bpRequests.first {
            let bp = Phase0Session.evaluateBasicPitch(req) { input in
                #expect(input.count == BasicPitch.inputSamples)
                var note = [Float](repeating: 0, count: BasicPitch.frames * BasicPitch.pitches)
                var onset = note
                for m in [60, 64, 67] {
                    for f in 0..<BasicPitch.frames { note[f * 88 + m - 21] = 0.8; onset[f * 88 + m - 21] = 0.9 }
                }
                return (note, onset)
            }
            #expect(bp.count == 3)
            let allHeard = bp.allSatisfy { $0.verdict == .allHeard }
            #expect(allHeard)
        }

        let summary = Phase0Summary.compute(records)
        #expect(summary.singles.attempts == 2)
        #expect(summary.singles.hits == 1)
        let csv = CSV.document(meta: [("device", "test")], records: records)
        #expect(csv.contains("meta,device,test"))
        #expect(csv.components(separatedBy: "\n").filter { $0.hasPrefix("0,singles") }.count == 1)
    }

    @Test func timeoutGivesNotHeard() {
        let plan = [TestStep(id: 0, section: .singles, expected: [60], pass: 1)]
        let pipeline = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)
        let session = Phase0Session(plan: plan)
        session.timing.timeout = 1
        session.start(at: 0, pipeline: pipeline)
        var rng = SplitMix64(seed: 9)
        var records: [AttemptRecord] = []
        for _ in 0..<300 {
            let chunk = (0..<256).map { _ in Float(0.001 * rng.nextGaussian()) }
            for case .finished(let r, _) in session.consume(pipeline.process(chunk), pipeline: pipeline) { records.append(r) }
        }
        #expect(records.map(\.verdict) == [.notHeard])
    }
}
