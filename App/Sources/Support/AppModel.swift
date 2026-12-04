import Foundation
import Observation
import PianoCore
import QuartzCore
import UIKit

/// App state for Phase 0. Lives on the main actor; the audio work happens in
/// MicrophoneCapture (realtime thread) and AnalysisEngine (analysis queue).
@MainActor
@Observable
final class AppModel {
    // Audio
    var permission: AudioSessionController.Permission = .undetermined
    var isRunning = false
    var pausedReason: String?
    var errorMessage: String?
    var snapshot = LiveSnapshot()
    var route: AudioSessionController.RouteInfo?

    // Calibration
    var calibration: CalibrationData

    // Live log
    var liveNotes: [LiveNote] = []

    // Phase 0 test
    let plan = TestPlan.standard()
    var records: [AttemptRecord] = []
    var stepIndex = 0
    var testRunning = false
    var testCompleted = false
    var lastStepResult: AttemptRecord?
    var basicPitchStatus = "Not loaded"
    var pendingBasicPitch = 0

    @ObservationIgnored private let sessionController = AudioSessionController()
    @ObservationIgnored private let capture = MicrophoneCapture()
    @ObservationIgnored private(set) var engine: AnalysisEngine!
    @ObservationIgnored let micRelay = EventRelay()
    @ObservationIgnored private var basicPitch: BasicPitchModel?
    @ObservationIgnored private let basicPitchQueue = DispatchQueue(label: "piano.basicpitch", qos: .userInitiated)
    @ObservationIgnored let storage = Storage()
    /// Best % per song stage.
    let progress = ProgressStore()

    init() {
        calibration = storage.loadCalibration() ?? .uncalibrated
        let restored = storage.loadRecords()
        records = restored
        stepIndex = min(plan.count - 1, (restored.map(\.stepID).max() ?? -1) + 1)
        testCompleted = !restored.isEmpty && stepIndex >= plan.count - 1 && restored.contains { $0.stepID == plan.count - 1 }
        permission = sessionController.permission

        let relay = micRelay
        engine = AnalysisEngine(callbacks: .init(
            snapshot: { [weak self] s in Task { @MainActor in self?.snapshot = s } },
            notes: { [weak self] n in Task { @MainActor in self?.appendLive(n) } },
            test: { [weak self] out in Task { @MainActor in self?.handle(out) } },
            play: { events in relay.send(events) }
        ))
        sessionController.onPause = { [weak self] reason in self?.pause(reason: reason) }
        sessionController.onMediaServicesReset = { [weak self] in self?.pause(reason: "Audio services were reset") }
        loadBasicPitch()
    }

    // MARK: Audio

    func startAudio() async {
        errorMessage = nil
        if permission != .granted {
            let granted = await sessionController.requestPermission()
            permission = granted ? .granted : .denied
            guard granted else { return }
        }
        do {
            try sessionController.configure()
            try capture.start()
            engine.start(capture: capture, calibration: calibration)
            route = sessionController.route
            isRunning = true
            pausedReason = nil
            UIApplication.shared.isIdleTimerDisabled = true // keep the screen awake during a run
        } catch {
            errorMessage = "Could not start the microphone: \(error.localizedDescription)"
        }
    }

    /// Starts the microphone if needed; true when it is running.
    func ensureAudio() async -> Bool {
        if !isRunning { await startAudio() }
        return isRunning
    }

    func makeMicrophoneSource() -> MicrophoneSource {
        MicrophoneSource(engine: engine, relay: micRelay) { [weak self] in await self?.ensureAudio() ?? false }
    }

    func stopAudio() {
        engine.stop()
        capture.stop()
        isRunning = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func pause(reason: String) {
        guard isRunning else { return }
        if testRunning { engine.stopTest(); testRunning = false }
        stopAudio()
        pausedReason = reason
    }

    // MARK: Calibration

    func measureNoise() async -> Double {
        await withCheckedContinuation { c in engine.measureNoise(seconds: 3) { c.resume(returning: $0) } }
    }

    func measureTuning(target: Int) async -> [Double] {
        await withCheckedContinuation { c in engine.measureTuning(target: target, seconds: 1.5) { c.resume(returning: $0) } }
    }

    func measureLatency(beats: [Double]) async -> LatencyResult {
        await withCheckedContinuation { c in engine.measureLatency(beatHostSeconds: beats) { c.resume(returning: $0) } }
    }

    func cancelCalibration() { engine.cancelCalibration() }

    func save(calibration c: CalibrationData) {
        calibration = c
        storage.save(calibration: c)
        engine.setCalibration(c)
    }

    // MARK: Live log

    private func appendLive(_ notes: [LiveNote]) {
        liveNotes.append(contentsOf: notes)
        if liveNotes.count > 2000 { liveNotes.removeFirst(liveNotes.count - 2000) }
    }

    func liveLogURL() -> URL? {
        storage.writeLiveLog(liveNotes, meta: meta())
    }

    // MARK: Phase 0 test

    var currentStep: TestStep? { plan.indices.contains(stepIndex) ? plan[stepIndex] : nil }

    func startTest() async {
        if !isRunning { await startAudio() }
        guard isRunning else { return } // startAudio set errorMessage or permission state
        guard let step = currentStep else { return }
        records.removeAll { $0.stepID >= step.id } // re-running from here replaces later results
        storage.save(records: records)
        testCompleted = false
        lastStepResult = nil
        engine.startTest(plan: plan, at: stepIndex)
        testRunning = true
    }

    func pauseTest() {
        engine.stopTest()
        testRunning = false
    }

    func skipStep() { engine.skipStep() }

    func jump(to index: Int) {
        pauseTest()
        stepIndex = max(0, min(plan.count - 1, index))
        lastStepResult = nil
    }

    /// Go back one step and, if the test was running, start listening again right away.
    func redoPrevious() async {
        let wasRunning = testRunning
        jump(to: stepIndex - 1)
        if wasRunning { await startTest() }
    }

    func newRun() {
        pauseTest()
        storage.archiveCurrentRun()
        records = []
        stepIndex = 0
        testCompleted = false
        lastStepResult = nil
    }

    private func handle(_ outputs: [Phase0Session.Output]) {
        for out in outputs {
            switch out {
            case .finished(var record, let clip):
                if !clip.isEmpty {
                    record.clipFile = storage.saveClip(clip, sampleRate: Int(snapshot.sampleRate), step: record.stepID)
                }
                records.append(record)
                lastStepResult = record
            case .basicPitch(let request):
                runBasicPitch(request)
            case .advanced(let index):
                stepIndex = index
            case .completed:
                testRunning = false
                testCompleted = true
            }
        }
        storage.save(records: records)
    }

    private func loadBasicPitch() {
        basicPitchStatus = "Loading…"
        basicPitchQueue.async { [weak self] in
            let result = Result { try BasicPitchModel() }
            Task { @MainActor in
                switch result {
                case .success(let m): self?.basicPitch = m; self?.basicPitchStatus = "Ready"
                case .failure(let e): self?.basicPitchStatus = "Unavailable: \(e.localizedDescription)"
                }
            }
        }
    }

    private func runBasicPitch(_ request: BasicPitchRequest) {
        guard let model = basicPitch else { return }
        pendingBasicPitch += 1
        basicPitchQueue.async { [weak self] in
            let results = Phase0Session.evaluateBasicPitch(request) { try model.predict($0) }
            Task { @MainActor in
                guard let self else { return }
                self.pendingBasicPitch -= 1
                self.records.append(contentsOf: results)
                self.storage.save(records: self.records)
            }
        }
    }

    var summary: Phase0Summary { Phase0Summary.compute(records) }

    func exportURL() -> URL? { storage.writeCSV(records: records, meta: meta()) }

    func meta() -> [(String, String)] {
        let r = route ?? sessionController.route
        var m: [(String, String)] = [
            ("app", "PianoTrainer Phase 0"),
            ("date", ISO8601DateFormatter().string(from: Date())),
            ("device", DeviceInfo.model),
            ("ios", UIDevice.current.systemVersion),
            ("sample_rate", String(format: "%.0f", r.sampleRate)),
            ("io_buffer_ms", String(format: "%.2f", r.ioBufferDuration * 1000)),
            ("input_latency_ms", String(format: "%.2f", r.inputLatency * 1000)),
            ("output_latency_ms", String(format: "%.2f", r.outputLatency * 1000)),
            ("input_route", r.inputs.joined(separator: "; ")),
            ("output_route", r.outputs.joined(separator: "; ")),
            ("dropped_samples", String(snapshot.droppedSamples)),
            ("calibration_noise_rms", String(format: "%.6f", calibration.noiseFloorRMS)),
            ("calibration_tuning_cents", String(format: "%.1f", calibration.tuningCents)),
            ("calibration_latency_ms", String(format: "%.1f", calibration.latency * 1000)),
            ("basic_pitch", basicPitchStatus),
        ]
        if let data = try? JSONEncoder().encode(DetectorConfig()), let json = String(data: data, encoding: .utf8) {
            m.append(("detector_config", json))
        }
        let s = summary
        m.append(("singles_hit_rate", String(format: "%.3f (%d/%d)", s.singles.hitRate, s.singles.hits, s.singles.attempts)))
        m.append(("singles_median_delay_ms", s.singles.medianDelayMs.map { String(format: "%.1f", $0) } ?? ""))
        m.append(("pedal_hit_rate", String(format: "%.3f (%d/%d)", s.pedal.hitRate, s.pedal.hits, s.pedal.attempts)))
        for (k, g) in s.chords.sorted(by: { $0.key < $1.key }) {
            m.append(("chords_\(k)", String(format: "hit %.3f (%d/%d), median delay %@ ms", g.hitRate, g.hits, g.attempts,
                                             g.medianDelayMs.map { String(format: "%.0f", $0) } ?? "-")))
        }
        return m
    }
}

@MainActor
enum DeviceInfo {
    static var model: String {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(UIDevice.current.model) \(machine)"
    }
}
