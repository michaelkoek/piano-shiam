import PianoCore
import QuartzCore
import SwiftUI

/// SPEC "Calibration": 1. noise floor (3 s silence), 2. tuning (A4 and middle C),
/// 3. latency (8 notes on a visual beat; median delay is subtracted from every event).
struct CalibrationView: View {
    @Environment(AppModel.self) private var model

    enum Phase: Equatable {
        case idle, noise, tuningA4, tuningC4, latency, done
    }

    @State private var phase: Phase = .idle
    @State private var noise: Double?
    @State private var tuningA4: [Double] = []
    @State private var tuningC4: [Double] = []
    @State private var latency: LatencyResult?
    @State private var attacksAtStart = 0
    @State private var beats: [Double] = []
    @State private var message = ""

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 16) {
                StepRow(number: 1, title: "Noise floor", detail: noise.map { String(format: "%.5f RMS (%.0f dBFS)", $0, 20 * log10(max($0, 1e-9))) },
                        active: phase == .noise)
                StepRow(number: 2, title: "Tuning: A4, then middle C", detail: tuningDetail, active: phase == .tuningA4 || phase == .tuningC4,
                        failed: tuningDetail?.hasPrefix("Did not") == true)
                StepRow(number: 3, title: "Latency: 8 notes on the blue flash", detail: latencyDetail,
                        active: phase == .latency, failed: latency != nil && latency?.medianSeconds == nil)
                Divider()
                Text("Saved: noise \(String(format: "%.5f", model.calibration.noiseFloorRMS)) · tuning \(String(format: "%+.1f", model.calibration.tuningCents))¢ · latency \(String(format: "%.0f", model.calibration.latency * 1000)) ms")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 380)

            VStack(spacing: 20) {
                Text(message).font(.title2).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 80)
                if phase == .latency { BeatView(beats: beats, heard: model.snapshot.attackCount - attacksAtStart) }
                if phase == .tuningA4 || phase == .tuningC4 {
                    Text(model.snapshot.currentNote.map(Pitch.name(midi:)) ?? "–").font(.system(size: 72, weight: .bold, design: .rounded))
                }
                HStack {
                    if phase == .idle || phase == .done {
                        Button(phase == .done ? "Run again" : "Start calibration") { Task { await run() } }
                            .buttonStyle(.borderedProminent).disabled(!model.isRunning)
                    } else {
                        Button("Cancel", role: .cancel) { model.cancelCalibration(); phase = .idle; message = "" }
                    }
                }
                if !model.isRunning { Text("Start the microphone first.").foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity)
        }
        .padding()
        .safeAreaInset(edge: .top) { AudioStatusRow().padding(.horizontal) }
        .navigationTitle("Calibration")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var latencyDetail: String? {
        guard let l = latency else { return nil }
        let offsets = l.offsetsMs.map { $0.map { String(format: "%.0f", $0) } ?? "–" }.joined(separator: " ")
        guard let m = l.medianSeconds else {
            return "No beat matched. Heard \(l.attacksHeard) notes. Offsets ms: \(offsets)"
        }
        return String(format: "%.0f ms (%d of %d beats matched, %d notes heard)\nOffsets ms: %@", m * 1000, l.matched, l.beats, l.attacksHeard, offsets)
    }

    private var tuningDetail: String? {
        if phase == .tuningC4 || phase == .latency || phase == .done, tuningA4.isEmpty, tuningC4.isEmpty {
            return "Did not hear A4 or C4 clearly. Tuning left at 0."
        }
        guard !tuningA4.isEmpty || !tuningC4.isEmpty else { return nil }
        let t = CalibrationMath.tuningCents(readings: [(69, tuningA4), (60, tuningC4)].filter { !$0.1.isEmpty })
        return "\(tuningA4.count) + \(tuningC4.count) readings → " + (t.map { String(format: "%+.1f cents", $0) } ?? "–")
    }

    private func run() async {
        noise = nil; tuningA4 = []; tuningC4 = []; latency = nil

        phase = .noise
        message = "Stay quiet for 3 seconds…"
        // Temporarily uncalibrated so the gate does not hide quiet notes during tuning.
        let n = await model.measureNoise()
        guard phase == .noise else { return }
        noise = n
        model.save(calibration: CalibrationData(noiseFloorRMS: n, tuningCents: 0, latency: 0))

        phase = .tuningA4
        message = "Play A4 (the A above middle C) and let it ring."
        tuningA4 = await model.measureTuning(target: 69)
        guard phase == .tuningA4 else { return }

        phase = .tuningC4
        message = "Now play middle C (C4) and let it ring."
        tuningC4 = await model.measureTuning(target: 60)
        guard phase == .tuningC4 else { return }
        let tuning = CalibrationMath.tuningCents(readings: [(69, tuningA4), (60, tuningC4)].filter { !$0.1.isEmpty }) ?? 0

        phase = .latency
        message = "Watch the ring close in. Play any key the moment the circle turns BLUE. 8 times."
        attacksAtStart = model.snapshot.attackCount
        let start = CACurrentMediaTime() + 3
        beats = (0..<8).map { start + Double($0) * 1.0 }
        latency = await model.measureLatency(beats: beats)
        guard phase == .latency else { return }

        let result = CalibrationData(noiseFloorRMS: n, tuningCents: tuning, latency: max(0, latency?.medianSeconds ?? 0))
        model.save(calibration: result)
        phase = .done
        message = (latency?.matched ?? 0) < 6
            ? "Saved, but only \(latency?.matched ?? 0) of 8 beats were matched. Run it again."
            : "Calibration saved."
    }
}

private struct StepRow: View {
    var number: Int
    var title: String
    var detail: String?
    var active: Bool
    var failed = false

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: failed ? "exclamationmark.triangle.fill" : (detail != nil ? "checkmark.circle.fill" : (active ? "circle.dotted" : "\(number).circle")))
                .foregroundStyle(failed ? .orange : (detail != nil ? .green : (active ? .blue : .secondary)))
                .font(.title2)
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

/// Shows each beat coming: a ring closes in on the circle and lands exactly on the beat,
/// when the circle turns blue and says PLAY. Timed from the display clock, which the audio
/// side maps to sample positions.
private struct BeatView: View {
    var beats: [Double]
    var heard: Int

    var body: some View {
        TimelineView(.animation) { _ in
            let now = CACurrentMediaTime()
            let done = beats.filter { $0 <= now }.count
            let onBeat = beats.contains { now >= $0 && now - $0 < 0.18 }
            let next = beats.first { $0 > now }
            // 0 = a full beat away, 1 = on the beat
            let approach = next.map { max(0, min(1, 1 - ($0 - now))) } ?? 0
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(onBeat ? Color.blue : Color.secondary.opacity(0.15))
                        .frame(width: 120, height: 120)
                    if next != nil, !onBeat {
                        Circle()
                            .stroke(Color.blue.opacity(0.4 + 0.6 * approach), lineWidth: 4)
                            .frame(width: 120 + 120 * (1 - approach), height: 120 + 120 * (1 - approach))
                    }
                    Text(onBeat ? "PLAY" : (done == 0 ? "\(Int(((beats.first ?? now) - now).rounded(.up)))" : ""))
                        .font(.title.bold())
                        .foregroundStyle(onBeat ? .white : .secondary)
                }
                .frame(width: 240, height: 240)
                Text(done == 0 ? "Get ready…" : "Beat \(done) of \(beats.count) · heard \(max(0, heard)) notes")
                    .font(.headline)
                    .monospacedDigit()
            }
        }
    }
}
