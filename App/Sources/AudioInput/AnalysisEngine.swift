import Foundation
import PianoCore

/// What the live screens show, sent to the main actor about 30 times a second.
struct LiveSnapshot: Sendable {
    var frame: FrameInfo?
    var currentNote: Int?
    var sampleRate: Double = 48000
    var droppedSamples = 0
    var totalSeconds = 0.0
    /// Attacks detected since the engine started (shown during latency calibration).
    var attackCount = 0
}

/// Outcome of the latency calibration, with enough detail to see what went wrong.
struct LatencyResult: Sendable {
    var medianSeconds: Double?
    var matched: Int
    var beats: Int
    var attacksHeard: Int
    /// Attack − beat per matched beat, ms (nil = no attack near that beat).
    var offsetsMs: [Double?]
}

/// One detected note for the live log (and its CSV export).
struct LiveNote: Sendable, Identifiable {
    let id = UUID()
    var kind: NoteEvent.Kind
    var midi: Int
    var cents: Double
    var clarity: Double
    /// Audio-clock seconds, latency-compensated (the NoteEvent time).
    var time: Double
    /// Decision − attack, ms. Nil when no attack was detected.
    var delayMs: Double?
    var octaveGuard: Bool
}

/// Owns the detection pipeline and runs everything on one serial queue: it drains the
/// microphone ring every 5 ms, feeds the pipeline, and drives calibration and the Phase 0 session.
/// All mutable state is confined to `queue`; public methods hop onto it.
final class AnalysisEngine: @unchecked Sendable {
    struct Callbacks: Sendable {
        var snapshot: @Sendable (LiveSnapshot) -> Void
        var notes: @Sendable ([LiveNote]) -> Void
        var test: @Sendable ([Phase0Session.Output]) -> Void
        /// Play mode: note events for the microphone input source. Called on the analysis queue.
        var play: @Sendable ([NoteEvent]) -> Void
    }

    private let queue = DispatchQueue(label: "piano.analysis", qos: .userInteractive)
    private let callbacks: Callbacks
    private var timer: DispatchSourceTimer?
    private var capture: MicrophoneCapture?
    private var pipeline: DetectionPipeline?
    private var calibration = CalibrationData.uncalibrated
    private var config = DetectorConfig()
    private var buffer: [Float] = []
    private var lastSnapshot = 0.0
    private var lastFrame: FrameInfo?
    private var currentNote: Int?
    private var attackCount = 0
    /// Ring-buffer index of the pipeline's sample 0. The audio clock reports ring indices;
    /// the pipeline counts from its own start, so every conversion subtracts this.
    private var sampleBase: Int64 = 0

    private var session: Phase0Session?
    private var mapper: MicEventMapper?
    private var calibrationTask: CalibrationTask?

    private enum CalibrationTask {
        case noise(samples: [Float], needed: Int, done: @Sendable (Double) -> Void)
        case tuning(target: Int, readings: [Double], firstAt: Int64?, until: Int64, window: Int64, done: @Sendable ([Double]) -> Void)
        case latency(beats: [Int64], attacks: [Int64], until: Int64, done: @Sendable (LatencyResult) -> Void)
    }

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
        buffer.reserveCapacity(96000)
    }

    // MARK: Lifecycle

    func start(capture: MicrophoneCapture, calibration: CalibrationData) {
        queue.async { [self] in
            self.capture = capture
            self.calibration = calibration
            let p = DetectionPipeline(sampleRate: capture.sampleRate, config: config,
                                      noiseFloorRMS: calibration.noiseFloorRMS, tuningCents: calibration.tuningCents)
            pipeline = p
            var drop: [Float] = []
            capture.ring.readAll(into: &drop) // discard anything stale
            sampleBase = Int64(capture.ring.totalRead)
            attackCount = 0
            if let session, session.isRunning { session.start(at: session.stepIndex, pipeline: p) }
            if let mapper { // new pipeline after a pause: same expectation, new clock base
                mapper.expect(mapper.expected, pipeline: p)
                let base = sampleBase, clock = capture.clock, sr = p.sampleRate
                mapper.clock = { s in clock.hostSeconds(forSampleIndex: s + base, sampleRate: sr) ?? Double(s) / sr }
            }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            calibrationTask = nil
        }
    }

    func setCalibration(_ c: CalibrationData) {
        queue.async { [self] in
            calibration = c
            pipeline?.setCalibration(noiseFloorRMS: c.noiseFloorRMS, tuningCents: c.tuningCents)
        }
    }

    // MARK: Calibration

    func measureNoise(seconds: Double, done: @escaping @Sendable (Double) -> Void) {
        queue.async { [self] in
            let needed = Int(seconds * (capture?.sampleRate ?? 48000))
            calibrationTask = .noise(samples: [], needed: needed, done: done)
        }
    }

    /// Collects frequency readings near `target` for `seconds` after the note is first heard.
    func measureTuning(target: Int, seconds: Double, timeout: Double = 15, done: @escaping @Sendable ([Double]) -> Void) {
        queue.async { [self] in
            guard let p = pipeline else { done([]); return }
            let sr = p.sampleRate
            calibrationTask = .tuning(target: target, readings: [], firstAt: nil, until: p.totalSamples + Int64(timeout * sr),
                                      window: Int64(seconds * sr), done: done)
        }
    }

    /// `beatHostSeconds` are display-clock times (CACurrentMediaTime) of the visual beats.
    func measureLatency(beatHostSeconds: [Double], done: @escaping @Sendable (LatencyResult) -> Void) {
        queue.async { [self] in
            let failed = LatencyResult(medianSeconds: nil, matched: 0, beats: beatHostSeconds.count, attacksHeard: 0, offsetsMs: [])
            guard let p = pipeline, let capture else { done(failed); return }
            let beats = beatHostSeconds.compactMap { capture.clock.sampleIndex(forHostSeconds: $0, sampleRate: p.sampleRate).map { $0 - sampleBase } }
            guard beats.count == beatHostSeconds.count, let last = beats.last else { done(failed); return }
            calibrationTask = .latency(beats: beats, attacks: [], until: last + Int64(1.0 * p.sampleRate), done: done)
        }
    }

    func cancelCalibration() { queue.async { [self] in calibrationTask = nil } }

    // MARK: Play mode (microphone input source)

    func startPlay(expected: [Int]) {
        queue.async { [self] in
            let m = MicEventMapper(latency: calibration.latency, config: config)
            // Events in host time, the clock the transport and the touch keys use.
            if let capture, let sr = pipeline?.sampleRate {
                let base = sampleBase, clock = capture.clock
                m.clock = { s in clock.hostSeconds(forSampleIndex: s + base, sampleRate: sr) ?? Double(s) / sr }
            }
            mapper = m
            if let p = pipeline { m.expect(expected, pipeline: p) }
        }
    }

    func expect(_ notes: [Int]) {
        queue.async { [self] in
            guard let m = mapper, let p = pipeline else { return }
            m.expect(notes, pipeline: p)
        }
    }

    func stopPlay() {
        queue.async { [self] in
            mapper = nil
            pipeline?.expect([])
        }
    }

    // MARK: Phase 0 session

    func startTest(plan: [TestStep], at index: Int) {
        queue.async { [self] in
            let s = session?.plan == plan ? session! : Phase0Session(plan: plan)
            session = s
            if let p = pipeline { s.start(at: index, pipeline: p) }
        }
    }

    func stopTest() { queue.async { [self] in session?.stop() } }

    func skipStep() {
        queue.async { [self] in
            guard let s = session, let p = pipeline else { return }
            let out = s.skip(pipeline: p)
            if !out.isEmpty { callbacks.test(out) }
        }
    }

    // MARK: Processing

    private func tick() {
        guard let capture, let p = pipeline else { return }
        buffer.removeAll(keepingCapacity: true)
        guard capture.ring.readAll(into: &buffer) > 0 else { return }
        let step = p.process(buffer)
        if let f = step.lastFrame { lastFrame = f }
        attackCount += step.attacks.count

        if !step.notes.isEmpty {
            for n in step.notes { currentNote = n.kind == .on ? n.midi : (currentNote == n.midi ? nil : currentNote) }
            let sr = p.sampleRate
            callbacks.notes(step.notes.map { n in
                LiveNote(kind: n.kind, midi: n.midi, cents: n.cents, clarity: n.clarity,
                         time: Double(n.noteSample) / sr - calibration.latency,
                         delayMs: n.attackSample.map { Double(n.decisionSample - $0) / sr * 1000 },
                         octaveGuard: n.octaveGuardApplied)
            })
        }

        if let m = mapper {
            m.latency = calibration.latency
            let events = m.map(step, pipeline: p)
            if !events.isEmpty { callbacks.play(events) }
        }

        if let s = session, s.isRunning {
            let out = s.consume(step, pipeline: p)
            if !out.isEmpty { callbacks.test(out) }
        }

        runCalibration(step: step, pipeline: p)

        let now = Double(p.totalSamples) / p.sampleRate
        if now - lastSnapshot >= 1.0 / 30 {
            lastSnapshot = now
            callbacks.snapshot(LiveSnapshot(frame: lastFrame, currentNote: currentNote, sampleRate: p.sampleRate,
                                            droppedSamples: capture.ring.overflowedSamples, totalSeconds: now, attackCount: attackCount))
        }
    }

    private func runCalibration(step: PipelineStep, pipeline p: DetectionPipeline) {
        guard let task = calibrationTask else { return }
        switch task {
        case .noise(var samples, let needed, let done):
            samples += buffer
            if samples.count >= needed {
                calibrationTask = nil
                done(CalibrationMath.noiseFloorRMS(samples))
            } else {
                calibrationTask = .noise(samples: samples, needed: needed, done: done)
            }

        case .tuning(let target, var readings, var firstAt, let until, let window, let done):
            if let f = step.lastFrame, let est = f.estimate, est.frequency > 0, est.clarity >= 0.85, !f.gated {
                // Uncalibrated reading: accept anything within a semitone of the target.
                let m = Pitch.midi(frequency: est.frequency)
                if abs(m - Double(target)) < 1 {
                    readings.append(est.frequency)
                    if firstAt == nil { firstAt = p.totalSamples }
                }
            }
            if let first = firstAt, p.totalSamples - first >= window {
                calibrationTask = nil
                done(readings)
            } else if p.totalSamples > until {
                calibrationTask = nil
                done(readings)
            } else {
                calibrationTask = .tuning(target: target, readings: readings, firstAt: firstAt, until: until, window: window, done: done)
            }

        case .latency(let beats, var attacks, let until, let done):
            attacks += step.attacks
            if p.totalSamples >= until {
                calibrationTask = nil
                let sr = p.sampleRate
                let beatTimes = beats.map { Double($0) / sr }, attackTimes = attacks.map { Double($0) / sr }
                let offsets: [Double?] = beatTimes.map { b in
                    attackTimes.filter { $0 >= b - 0.15 && $0 <= b + 0.5 }.min { abs($0 - b) < abs($1 - b) }.map { ($0 - b) * 1000 }
                }
                let m = CalibrationMath.latency(beatTimes: beatTimes, attackTimes: attackTimes)
                done(LatencyResult(medianSeconds: m?.median, matched: m?.matched ?? 0, beats: beats.count, attacksHeard: attacks.count, offsetsMs: offsets))
            } else {
                calibrationTask = .latency(beats: beats, attacks: attacks, until: until, done: done)
            }
        }
    }
}
