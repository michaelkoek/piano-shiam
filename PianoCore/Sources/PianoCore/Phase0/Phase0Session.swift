import Foundation

/// Audio window handed to the app for a Basic Pitch run (the Core ML call is app-side).
public struct BasicPitchRequest: Sendable {
    public var step: TestStep
    /// Device-rate audio ending `max(postRolls)` after the attack.
    public var audio: [Float]
    public var sampleRate: Double
    /// Index of the attack inside `audio`.
    public var attackIndex: Int
    public var attackTime: Double
    /// Post-attack durations to evaluate, seconds. Each is one model run.
    public var postRolls: [Double]
}

/// Runs the Phase 0 protocol on top of a `DetectionPipeline`. Pure logic: the caller feeds
/// pipeline steps from its analysis queue and gets finished attempts back.
/// Not thread-safe: use on the same queue as the pipeline.
public final class Phase0Session {
    public enum Output: Sendable {
        case finished(AttemptRecord, clip: [Float])
        case basicPitch(BasicPitchRequest)
        case advanced(toStep: Int)
        case completed
    }

    public struct Timing: Sendable {
        /// Give up on an attempt after this long without a note (seconds).
        public var timeout = 8.0
        /// Pause after a verdict, so the note can ring out and the player can read the result.
        public var cooldown = 0.8
        /// Audio kept before the attack in exported clips.
        public var clipPreRoll = 0.3
        /// Basic Pitch post-attack durations to compare.
        public var basicPitchPostRolls = [0.15, 0.3, 0.5]
        public init() {}
    }

    public let plan: [TestStep]
    public var timing = Timing()
    public private(set) var stepIndex = 0
    public private(set) var isRunning = false

    private enum State {
        case idle
        case waiting(prompt: Int64)
        case collectingChord(attack: Int64, best: [Int: ChordVerifier.NoteResult], allHeardAt: Int64?, bpSent: Bool, verdict: AttemptRecord?)
        case cooldown(until: Int64, record: AttemptRecord?, clipStart: Int64)
    }
    private var state: State = .idle

    public init(plan: [TestStep]) { self.plan = plan }

    public var currentStep: TestStep? { plan.indices.contains(stepIndex) ? plan[stepIndex] : nil }

    public func start(at index: Int, pipeline: DetectionPipeline) {
        guard plan.indices.contains(index) else { return }
        stepIndex = index
        isRunning = true
        pipeline.expect(plan[index].expected)
        state = .waiting(prompt: pipeline.totalSamples)
    }

    public func stop() {
        isRunning = false
        state = .idle
    }

    /// Records the current step as skipped and moves on.
    public func skip(pipeline: DetectionPipeline) -> [Output] {
        guard isRunning, let step = currentStep else { return [] }
        let record = AttemptRecord(step: step, method: step.section.isChord ? .verifier : .pitch, verdict: .skipped)
        state = .cooldown(until: pipeline.totalSamples, record: record, clipStart: pipeline.totalSamples)
        return advanceIfDue(pipeline: pipeline)
    }

    public func consume(_ step: PipelineStep, pipeline: DetectionPipeline) -> [Output] {
        guard isRunning, let test = currentStep else { return [] }
        let now = pipeline.totalSamples
        let sr = pipeline.sampleRate

        switch state {
        case .idle:
            return []

        case .waiting(let prompt):
            if test.section.isChord {
                if let attack = step.attacks.first(where: { $0 >= prompt }) {
                    state = .collectingChord(attack: attack, best: [:], allHeardAt: nil, bpSent: false, verdict: nil)
                    return consume(PipelineStep(), pipeline: pipeline)
                }
            } else if let on = step.notes.first(where: { $0.kind == .on && $0.decisionSample > prompt && ($0.attackSample ?? $0.noteSample) >= prompt - Int64(0.05 * sr) }) {
                var r = AttemptRecord(step: test, method: .pitch, verdict: test.expected.contains(on.midi) ? .correct : .wrong)
                r.detected = [on.midi]
                r.rawDetected = on.rawMidi
                r.cents = on.cents
                r.clarity = on.clarity
                r.octaveGuard = on.octaveGuardApplied
                let start = on.attackSample ?? on.noteSample
                r.attackTime = pipeline.seconds(start)
                r.decisionTime = pipeline.seconds(on.decisionSample)
                r.delayMs = Double(on.decisionSample - start) / sr * 1000
                r.delayFromFrame = on.attackSample == nil
                state = .cooldown(until: now + Int64(timing.cooldown * sr), record: r, clipStart: start - Int64(timing.clipPreRoll * sr))
                return []
            }
            if Double(now - prompt) / sr > timing.timeout {
                var r = AttemptRecord(step: test, method: test.section.isChord ? .verifier : .pitch, verdict: .notHeard)
                r.note = "timeout"
                state = .cooldown(until: now, record: r, clipStart: now - Int64(2 * sr))
                return advanceIfDue(pipeline: pipeline)
            }
            return []

        case .collectingChord(let attack, var best, var allHeardAt, var bpSent, var verdict):
            var outputs: [Output] = []
            let since = now - attack
            let maxWin = Int64(test.section.isChord ? pipeline.config.chord.maxWindowDuration * sr : 0)
            let verdictEnd = attack + Int64(pipeline.config.chord.verdictWindow * sr)

            if verdict == nil, since >= Int64(0.02 * sr) {
                let length = Int(min(since, maxWin))
                let window = pipeline.latestSamples(length)
                let results = window.withUnsafeBufferPointer {
                    ChordVerifier.verify($0, expected: test.expected, sampleRate: sr, tuningCents: pipeline.tuningCents,
                                         noiseFloorRMS: pipeline.noiseFloorRMS, config: pipeline.config.chord)
                }
                for res in results {
                    if let b = best[res.midi] {
                        best[res.midi] = .init(midi: res.midi, score: max(b.score, res.score), heard: b.heard || res.heard)
                    } else {
                        best[res.midi] = res
                    }
                }
                if allHeardAt == nil, results.allSatisfy(\.heard) { allHeardAt = now }
            }

            if verdict == nil, now >= verdictEnd {
                let heard = test.expected.filter { best[$0]?.heard == true }
                var r = AttemptRecord(step: test, method: .verifier,
                                      verdict: heard.count == test.expected.count ? .allHeard : (heard.isEmpty ? .notHeard : .partial))
                r.detected = heard
                r.attackTime = pipeline.seconds(attack)
                if let t = allHeardAt {
                    r.decisionTime = pipeline.seconds(t)
                    r.delayMs = Double(t - attack) / sr * 1000
                }
                r.noteScores = test.expected.map { m in
                    let b = best[m]
                    return "\(Pitch.name(midi: m))=\(String(format: "%.4f", b?.score ?? 0))\(b?.heard == true ? "" : "!")"
                }
                verdict = r
            }

            let maxPost = timing.basicPitchPostRolls.max() ?? 0.5
            if !bpSent, now >= attack + Int64(maxPost * sr) {
                bpSent = true
                let pre = Double(BasicPitch.inputSamples) / BasicPitch.sampleRate - maxPost
                let start = attack - Int64(pre * sr)
                let end = attack + Int64(maxPost * sr)
                if let audio = pipeline.samples(from: max(0, start), to: end) {
                    outputs.append(.basicPitch(BasicPitchRequest(
                        step: test, audio: audio, sampleRate: sr, attackIndex: Int(attack - max(0, start)),
                        attackTime: pipeline.seconds(attack), postRolls: timing.basicPitchPostRolls)))
                }
            }

            if let verdict, bpSent {
                state = .cooldown(until: now + Int64(timing.cooldown * sr), record: verdict, clipStart: attack - Int64(timing.clipPreRoll * sr))
            } else {
                state = .collectingChord(attack: attack, best: best, allHeardAt: allHeardAt, bpSent: bpSent, verdict: verdict)
            }
            return outputs

        case .cooldown:
            return advanceIfDue(pipeline: pipeline)
        }
    }

    private func advanceIfDue(pipeline: DetectionPipeline) -> [Output] {
        guard case .cooldown(let until, let record, let clipStart) = state, pipeline.totalSamples >= until else { return [] }
        var outputs: [Output] = []
        let clip = pipeline.samples(from: max(clipStart, pipeline.totalSamples - Int64(pipeline.historyCapacity) + 1), to: pipeline.totalSamples) ?? []
        if let record { outputs.append(.finished(record, clip: clip)) }
        let next = stepIndex + 1
        if plan.indices.contains(next) {
            start(at: next, pipeline: pipeline)
            outputs.append(.advanced(toStep: next))
        } else {
            stop()
            outputs.append(.completed)
        }
        return outputs
    }

    /// Runs the Basic Pitch comparison for one request. `runModel` maps a 43844-sample
    /// input to (note, onset) arrays of 172×88 and is the app's Core ML call.
    public static func evaluateBasicPitch(
        _ request: BasicPitchRequest,
        config: BasicPitch.Config = BasicPitch.Config(),
        runModel: ([Float]) throws -> (note: [Float], onset: [Float])
    ) -> [AttemptRecord] {
        let resampled = Resampler.resample(request.audio, from: request.sampleRate, to: BasicPitch.sampleRate)
        let ratio = BasicPitch.sampleRate / request.sampleRate
        let attackIndex = Int(Double(request.attackIndex) * ratio)
        return request.postRolls.map { postRoll in
            var r = AttemptRecord(step: request.step, method: .basicPitch, verdict: .notHeard)
            r.postRollMs = postRoll * 1000
            r.attackTime = request.attackTime
            let end = min(resampled.count, attackIndex + Int(postRoll * BasicPitch.sampleRate))
            let (input, _) = BasicPitch.makeInput(Array(resampled[0..<end]))
            // Where the attack lands in the model input (front padding or front trimming).
            let attackFrame = BasicPitch.frame(forInputSample: max(0, attackIndex + BasicPitch.inputSamples - end))
            let lastFrame = BasicPitch.frame(forInputSample: BasicPitch.inputSamples - 1)
            let t0 = Date()
            do {
                let out = try runModel(input)
                let inference = Date().timeIntervalSince(t0)
                r.inferenceMs = inference * 1000
                let results = BasicPitch.evaluate(expected: request.step.expected, note: out.note, onset: out.onset,
                                                  attackFrame: attackFrame, lastFrame: lastFrame, config: config)
                let heard = results.filter(\.heard).map(\.midi)
                r.detected = heard
                r.verdict = heard.count == results.count ? .allHeard : (heard.isEmpty ? .notHeard : .partial)
                r.delayMs = postRoll * 1000 + inference * 1000
                r.noteScores = results.map { "\(Pitch.name(midi: $0.midi))=o\(String(format: "%.2f", $0.onset))/n\(String(format: "%.2f", $0.note))" }
                r.extraNotes = BasicPitch.extraNotes(expected: request.step.expected, onset: out.onset, attackFrame: attackFrame,
                                                     lastFrame: lastFrame, config: config)
            } catch {
                r.note = "model error: \(error.localizedDescription)"
            }
            return r
        }
    }
}
