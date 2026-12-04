import Foundation

/// Turns detection-pipeline output into `NoteEvent`s for the microphone source.
/// Single notes come straight from the pitch tracker. When more than one note is expected,
/// each attack is also checked with the expected-chord verifier (SPEC "Chords", D23) once
/// enough audio has arrived, and every expected note it hears is reported as a note-on.
public final class MicEventMapper {
    public private(set) var expected: [Int] = []
    public var latency: Double
    /// Maps a pipeline sample to clock seconds. The app sets this to host time (CACurrentMediaTime),
    /// so microphone, touch, MIDI and the transport share one clock. Default: pipeline seconds.
    public var clock: (@Sendable (Int64) -> Double)?
    private let config: DetectorConfig
    private var pendingChordChecks: [Int64] = []
    private var lastChordAttack: Int64?

    public init(latency: Double, config: DetectorConfig = DetectorConfig()) {
        self.latency = latency
        self.config = config
    }

    public func expect(_ notes: [Int], pipeline: DetectionPipeline) {
        expected = notes
        pipeline.expect(notes)
        pendingChordChecks.removeAll()
    }

    public func map(_ step: PipelineStep, pipeline p: DetectionPipeline) -> [NoteEvent] {
        let sr = p.sampleRate
        func time(_ s: Int64) -> Double { (clock?(s) ?? Double(s) / sr) - latency }
        var out = step.notes.map { n in
            NoteEvent(kind: n.kind, midi: n.midi, time: time(n.noteSample), confidence: n.kind == .on ? n.clarity : 1, source: .mic)
        }
        guard expected.count > 1 else { return out }

        pendingChordChecks += step.attacks
        let window = Int64(config.chord.maxWindowDuration * sr)
        while let attack = pendingChordChecks.first, p.totalSamples >= attack + window {
            pendingChordChecks.removeFirst()
            guard lastChordAttack.map({ attack - $0 > Int64(config.onset.refractory * sr) }) ?? true,
                  let samples = p.samples(from: attack, to: attack + window) else { continue }
            lastChordAttack = attack
            let results = samples.withUnsafeBufferPointer {
                ChordVerifier.verify($0, expected: expected, sampleRate: sr, tuningCents: p.tuningCents,
                                     noiseFloorRMS: p.noiseFloorRMS, config: config.chord)
            }
            let already = Set(out.filter { $0.kind == .on }.map(\.midi))
            for r in results where r.heard && !already.contains(r.midi) {
                out.append(NoteEvent(kind: .on, midi: r.midi, time: time(attack), confidence: 0.8, source: .mic))
            }
        }
        return out
    }
}
