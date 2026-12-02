import Foundation

/// A note decision from the pipeline, with the diagnostics Phase 0 logs.
public struct DetectedNote: Sendable, Equatable {
    public var kind: NoteEvent.Kind
    public var midi: Int
    /// What the pitch detector said before the octave guard.
    public var rawMidi: Int
    public var frequency: Double
    public var cents: Double
    public var clarity: Double
    /// Sample index the note is dated at: the attack if one was seen, else the first stable frame.
    public var noteSample: Int64
    /// Attack (onset) sample, if the note followed a detected attack.
    public var attackSample: Int64?
    /// Sample index at which the decision was made (end of the deciding frame).
    public var decisionSample: Int64
    public var octaveGuardApplied: Bool
}

/// Snapshot of the latest analysis frame, for the live readout.
public struct FrameInfo: Sendable, Equatable {
    public var sample: Int64
    public var windowLength: Int
    public var estimate: PitchEstimate?
    public var nearestMidi: Int?
    public var cents: Double
    public var gated: Bool
}

public struct PipelineStep: Sendable {
    public var notes: [DetectedNote] = []
    public var attacks: [Int64] = []
    public var lastFrame: FrameInfo?
}

/// Microphone samples in, note-on/off decisions out. Pure DSP, no audio hardware:
/// the app feeds it from the audio thread's ring buffer, tests feed it synthesised tones.
/// Not thread-safe: call from one serial queue.
public final class DetectionPipeline {
    public let sampleRate: Double
    public let config: DetectorConfig
    public private(set) var noiseFloorRMS: Double
    public private(set) var tuningCents: Double
    public private(set) var expected: [Int] = []
    public private(set) var totalSamples: Int64 = 0

    private let hop: Int
    private let minWindow: Int
    private let maxWindow: Int
    private var onset: OnsetDetector
    private let detector: MPMPitchDetector
    private var history: [Float]
    private var historyWrite = 0
    private var scratch: [Float]
    private var hopFill = 0

    // Tracker state
    private var current: Int?
    private var pendingMidi: Int?
    private var pendingCount = 0
    private var pendingFirstSample: Int64 = 0
    private var lastAttack: Int64?
    /// Attacks found since the last hop boundary (a hop can span several `process` calls).
    private var unregisteredAttacks: [Int64] = []
    private var armed = false
    private var releaseCounter = 0
    /// Lowest window RMS since the last note-on (0 after silence). See `DetectorConfig.unattackedRise`.
    private var levelFloor = 0.0

    public init(sampleRate: Double, config: DetectorConfig = DetectorConfig(), noiseFloorRMS: Double = 0, tuningCents: Double = 0, historyDuration: Double = 3) {
        self.sampleRate = sampleRate
        self.config = config
        self.noiseFloorRMS = noiseFloorRMS
        self.tuningCents = tuningCents
        hop = config.hopSize(sampleRate: sampleRate)
        minWindow = config.minWindow(sampleRate: sampleRate)
        maxWindow = config.maxWindow(sampleRate: sampleRate)
        onset = OnsetDetector(sampleRate: sampleRate, noiseFloorRMS: noiseFloorRMS, config: config.onset)
        detector = MPMPitchDetector(sampleRate: sampleRate, maxWindow: maxWindow)
        detector.cutoff = config.mpmCutoff
        let historyLength = max(Int(sampleRate * historyDuration), maxWindow, Int(sampleRate * config.chord.maxWindowDuration))
        history = [Float](repeating: 0, count: historyLength)
        scratch = [Float](repeating: 0, count: historyLength)
    }

    public var historyCapacity: Int { history.count }

    /// Notes due next. Used only for the octave guard (and by callers for chord verification).
    public func expect(_ midiNotes: [Int]) { expected = midiNotes }

    public func setCalibration(noiseFloorRMS: Double, tuningCents: Double) {
        self.noiseFloorRMS = noiseFloorRMS
        self.tuningCents = tuningCents
        onset.noiseFloorRMS = noiseFloorRMS
    }

    public func seconds(_ sample: Int64) -> Double { Double(sample) / sampleRate }

    /// Copies the most recent `count` samples (oldest first).
    public func latestSamples(_ count: Int) -> [Float] {
        let n = min(count, history.count, Int(totalSamples))
        var out = [Float](repeating: 0, count: n)
        copyLatest(n, into: &out)
        return out
    }

    /// Samples in [start, end) if still in history.
    public func samples(from start: Int64, to end: Int64) -> [Float]? {
        let oldest = totalSamples - Int64(min(history.count, Int(totalSamples)))
        guard start >= oldest, end <= totalSamples, end > start else { return nil }
        let all = latestSamples(Int(totalSamples - start))
        return Array(all.prefix(Int(end - start)))
    }

    private func copyLatest(_ n: Int, into out: inout [Float]) {
        let cap = history.count
        let start = (historyWrite - n + cap) % cap
        let first = min(n, cap - start)
        out.withUnsafeMutableBufferPointer { o in
            history.withUnsafeBufferPointer { h in
                o.baseAddress!.update(from: h.baseAddress! + start, count: first)
                if first < n { (o.baseAddress! + first).update(from: h.baseAddress!, count: n - first) }
            }
        }
    }

    public func process(_ samples: [Float]) -> PipelineStep {
        samples.withUnsafeBufferPointer { process($0) }
    }

    public func process(_ x: UnsafeBufferPointer<Float>) -> PipelineStep {
        var step = PipelineStep()
        var index = 0
        while index < x.count {
            let take = min(hop - hopFill, x.count - index)
            let piece = UnsafeBufferPointer(rebasing: x[index..<(index + take)])
            append(piece)
            let found = onset.process(piece)
            step.attacks += found
            unregisteredAttacks += found
            hopFill += take
            index += take
            if hopFill == hop {
                hopFill = 0
                for a in unregisteredAttacks { registerAttack(a) }
                unregisteredAttacks.removeAll(keepingCapacity: true)
                analyse(into: &step)
            }
        }
        return step
    }

    private func append(_ x: UnsafeBufferPointer<Float>) {
        let cap = history.count
        var i = 0
        while i < x.count {
            let n = min(x.count - i, cap - historyWrite)
            history.withUnsafeMutableBufferPointer { h in
                (h.baseAddress! + historyWrite).update(from: x.baseAddress! + i, count: n)
            }
            historyWrite = (historyWrite + n) % cap
            i += n
        }
        totalSamples += Int64(x.count)
    }

    private func registerAttack(_ sample: Int64) {
        lastAttack = sample
        armed = true
        pendingMidi = nil
        pendingCount = 0
    }

    private func analyse(into step: inout PipelineStep) {
        let now = totalSamples
        // An attack only re-arms a repeated note for a short while.
        if armed, let a = lastAttack, now - a > Int64(maxWindow + 4 * hop) { armed = false }

        var length = maxWindow
        if let a = lastAttack {
            let since = Int(now - a)
            if since < minWindow { return } // wait for enough post-attack signal
            if since < maxWindow { length = since }
        }
        length = min(length, Int(now))
        guard length >= minWindow else { return }

        copyLatest(length, into: &scratch)
        let gateRMS = max(config.absoluteMinRMS, noiseFloorRMS * config.gateFactor)
        let minF = Pitch.frequency(midi: config.lowestMidi, tuningCents: tuningCents) * 0.97
        let maxF = Pitch.frequency(midi: config.highestMidi, tuningCents: tuningCents) * 1.03
        let estimate = scratch.withUnsafeBufferPointer { s in
            detector.estimate(UnsafeBufferPointer(rebasing: s[0..<length]), minFrequency: minF, maxFrequency: maxF)
        }

        var frame = FrameInfo(sample: now, windowLength: length, estimate: estimate, nearestMidi: nil, cents: 0, gated: true)
        defer { step.lastFrame = frame }

        levelFloor = min(levelFloor, estimate?.rms ?? 0)
        guard let est = estimate, est.rms >= gateRMS else { silentOrUnclear(now, into: &step); return }
        frame.gated = false
        guard est.frequency > 0, est.clarity >= config.clarityThreshold else { silentOrUnclear(now, into: &step); return }

        let (raw, cents) = Pitch.nearest(frequency: est.frequency, tuningCents: tuningCents)
        frame.nearestMidi = raw
        frame.cents = cents
        guard (config.lowestMidi...config.highestMidi).contains(raw) else { silentOrUnclear(now, into: &step); return }
        // Not enough signal yet to rule out the octave below: neither confirm nor reject.
        if length < config.requiredWindow(forCandidate: raw, sampleRate: sampleRate, tuningCents: tuningCents) { return }

        // A note above the range (e.g. D7+) reads as a subharmonic inside it: ignore it instead of guessing (D19).
        guard let corrected = subharmonicCorrection(raw, frequency: est.frequency, length: length) else {
            silentOrUnclear(now, into: &step); return
        }
        let (guardedMidi, guardedByExpectation) = octaveGuard(raw: corrected, length: length)
        let candidate = guardedMidi
        let guarded = guardedByExpectation || corrected != raw
        releaseCounter = 0
        if candidate == pendingMidi {
            pendingCount += 1
        } else {
            pendingMidi = candidate
            pendingCount = 1
            pendingFirstSample = now
        }
        guard pendingCount >= config.stableFrames, candidate != current || armed else { return }
        // No attack and no rise in level: the ringing note changed its apparent pitch, not a new key.
        if !armed, est.rms < levelFloor * config.unattackedRise,
           harmonicRise(candidate, length: length) < config.unattackedRise { return }
        if armed, candidate == current, est.rms < levelFloor * config.restrikeRise,
           harmonicRise(candidate, length: length) < config.restrikeRise { return }

        if let cur = current {
            step.notes.append(DetectedNote(kind: .off, midi: cur, rawMidi: cur, frequency: 0, cents: 0, clarity: est.clarity,
                                           noteSample: now, attackSample: nil, decisionSample: now, octaveGuardApplied: false))
        }
        let attack = armed ? lastAttack : nil
        step.notes.append(DetectedNote(kind: .on, midi: candidate, rawMidi: raw, frequency: est.frequency, cents: cents, clarity: est.clarity,
                                       noteSample: attack ?? pendingFirstSample, attackSample: attack, decisionSample: now,
                                       octaveGuardApplied: guarded))
        current = candidate
        armed = false
        levelFloor = est.rms
    }

    /// Energy at the candidate's harmonics 1-3 in the current window divided by the same in the
    /// window of equal length just before it. Large for a newly struck string, ≤ 1 for a misread
    /// of partials that are already ringing.
    private func harmonicRise(_ midi: Int, length: Int) -> Double {
        let now = totalSamples
        guard let before = samples(from: now - Int64(2 * length), to: now - Int64(length)) else { return .infinity }
        let f = Pitch.frequency(midi: midi, tuningCents: tuningCents)
        func energy(_ w: UnsafeBufferPointer<Float>) -> Double {
            (1...3).reduce(0.0) { acc, k in
                let fk = f * Double(k)
                return fk < sampleRate / 2 ? acc + Goertzel.amplitude(w, frequency: fk, sampleRate: sampleRate) : acc
            }
        }
        let current = scratch.withUnsafeBufferPointer { energy(UnsafeBufferPointer(rebasing: $0[0..<length])) }
        let previous = before.withUnsafeBufferPointer { energy($0) }
        return current / max(previous, 1e-9)
    }

    private func silentOrUnclear(_ now: Int64, into step: inout PipelineStep) {
        pendingMidi = nil
        pendingCount = 0
        releaseCounter += 1
        if releaseCounter >= config.releaseFrames, let cur = current {
            step.notes.append(DetectedNote(kind: .off, midi: cur, rawMidi: cur, frequency: 0, cents: 0, clarity: 0,
                                           noteSample: now, attackSample: nil, decisionSample: now, octaveGuardApplied: false))
            current = nil
        }
    }

    /// Fixes readings at a subharmonic of the real note (period ×2 or ×3), which the Phase 0
    /// recordings showed on a real piano (G4 read as C3, A3 as A2). Uses the measured frequency,
    /// so tuning and stretch are respected.
    private func subharmonicCorrection(_ midi: Int, frequency: Double, length: Int) -> Int? {
        var m = midi
        var f = frequency
        for _ in 0..<2 {
            // Needs about 4 periods for the bins of f and 2f to separate.
            guard Double(length) >= 4 * sampleRate / f else { return m }
            let a = scratch.withUnsafeBufferPointer { s -> [Double] in
                let w = UnsafeBufferPointer(rebasing: s[0..<length])
                return (1...6).map { k in
                    let fk = f * Double(k)
                    return fk < sampleRate / 2 ? Goertzel.amplitude(w, frequency: fk, sampleRate: sampleRate) : 0
                }
            }
            let odd = a[0] + a[2] + a[4], even = a[1] + a[3] + a[5]
            let notThirds = a[0] + a[1] + a[3] + a[4], thirds = a[2] + a[5]
            if even > 0, odd < config.subharmonicRatio * even {
                m += 12; f *= 2
                if m > config.highestMidi { return nil }
            } else if thirds > 0, notThirds < config.subharmonicRatio * thirds {
                m += 19; f *= 3
                if m > config.highestMidi { return nil }
            } else {
                return m
            }
        }
        return m
    }

    /// SPEC: when the result is exactly one octave from the expected note, check the
    /// energy at the expected fundamental before calling it wrong.
    private func octaveGuard(raw: Int, length: Int) -> (Int, Bool) {
        guard !expected.isEmpty, !expected.contains(raw) else { return (raw, false) }
        for e in expected where abs(e - raw) == 12 {
            let (ae, ar) = scratch.withUnsafeBufferPointer { s -> (Double, Double) in
                let w = UnsafeBufferPointer(rebasing: s[0..<length])
                return (Goertzel.amplitude(w, frequency: Pitch.frequency(midi: e, tuningCents: tuningCents), sampleRate: sampleRate),
                        Goertzel.amplitude(w, frequency: Pitch.frequency(midi: raw, tuningCents: tuningCents), sampleRate: sampleRate))
            }
            if e < raw {
                // Detector heard the octave above: trust the expected note if its (often weak) fundamental is present.
                if ae >= config.octaveGuardRatio * ar { return (e, true) }
            } else {
                // Detector heard the octave below: if there is no real energy there, it was a sub-harmonic error.
                if ar < config.octaveGuardRatio * ae { return (e, true) }
            }
        }
        return (raw, false)
    }
}
