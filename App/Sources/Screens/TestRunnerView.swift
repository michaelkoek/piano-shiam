import PianoCore
import SwiftUI

/// Guides the Phase 0 protocol: shows the note(s) to play, records each attempt, advances.
struct TestRunnerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(spacing: 16) {
                if let step = model.currentStep, !model.testCompleted {
                    Text("\(step.section.title)\(step.section == .singles ? " · pass \(step.pass) of 3" : "")")
                        .font(.headline).foregroundStyle(.secondary)
                    Text(step.expected.map(Pitch.name(midi:)).joined(separator: " + "))
                        .font(.system(size: step.expected.count > 1 ? 72 : 110, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.5)
                    Text(Self.whereIs(step.expected)).font(.headline)
                    Text(instruction(for: step)).font(.title3).foregroundStyle(.secondary)
                    MiniKeyboard(highlighted: Set(step.expected), heard: model.snapshot.currentNote)
                        .frame(height: 80)
                } else if model.testCompleted {
                    Text("Protocol complete").font(.largeTitle.bold())
                    Text("Open Results to see the numbers and export the CSV.").foregroundStyle(.secondary)
                }
                ProgressView(value: Double(model.stepIndex), total: Double(model.plan.count - 1))
                Text("Step \(model.stepIndex + 1) of \(model.plan.count)").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 12) {
                LastResultView(record: model.lastStepResult)
                Divider()
                if model.testRunning {
                    Button("Pause") { model.pauseTest() }.buttonStyle(.bordered)
                    Button("Skip this step") { model.skipStep() }.buttonStyle(.bordered)
                    Button("Redo previous step") { Task { await model.redoPrevious() } }
                        .buttonStyle(.bordered).disabled(model.stepIndex == 0)
                } else {
                    Button(model.records.isEmpty ? "Start" : "Continue from step \(model.stepIndex + 1)") {
                        Task { await model.startTest() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.testCompleted || model.permission == .denied)
                    if let e = model.errorMessage { Text(e).font(.caption).foregroundStyle(.red) }
                    if model.testCompleted {
                        Text("All steps done. Use Back one step or Jump to section to redo part of it.").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Back one step") { model.jump(to: model.stepIndex - 1) }.disabled(model.stepIndex == 0)
                    Menu("Jump to section") {
                        ForEach(TestStep.Section.allCases, id: \.self) { s in
                            Button(s.title) { model.jump(to: model.plan.firstIndex { $0.section == s } ?? 0) }
                        }
                    }
                    Text("Continuing replaces results from that step on.").font(.caption).foregroundStyle(.secondary)
                }
                if !model.calibration.isCalibrated {
                    Label("Not calibrated yet", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if model.pendingBasicPitch > 0 {
                    Text("Basic Pitch running (\(model.pendingBasicPitch))…").font(.caption)
                }
                Spacer()
            }
            .frame(width: 280)
        }
        .padding()
        .safeAreaInset(edge: .top) { AudioStatusRow().padding(.horizontal) }
        .navigationTitle("Test protocol")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Names the key relative to middle C, so the octave cannot be mistaken.
    static func whereIs(_ notes: [Int]) -> String {
        guard let low = notes.min() else { return "" }
        let octaves = Int((Double(low - 60) / 12).rounded(.down))
        let place: String
        switch octaves {
        case 0: place = low == 60 ? "Middle C itself" : "In the octave starting at middle C"
        case 1...: place = "\(octaves) octave\(octaves == 1 ? "" : "s") above middle C"
        default: place = "\(-octaves) octave\(octaves == -1 ? "" : "s") below middle C"
        }
        return notes.count > 1 ? "Lowest key: \(place.prefix(1).lowercased() + place.dropFirst())" : place
    }

    private func instruction(for step: TestStep) -> String {
        switch step.section {
        case .singles: "Play this key once, medium loud."
        case .pedal: "Hold the sustain pedal down the whole time. Play this key."
        case .chords2, .chords3: "Play these keys together, as one chord."
        }
    }
}

private struct LastResultView: View {
    var record: AttemptRecord?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Last attempt").font(.headline)
            if let r = record {
                HStack {
                    Image(systemName: r.isHit ? "checkmark.circle.fill" : (r.verdict == .skipped ? "forward.fill" : "xmark.circle.fill"))
                        .foregroundStyle(r.isHit ? .green : (r.verdict == .wrong ? .red : .secondary))
                    Text(r.expected.map(Pitch.name(midi:)).joined(separator: "+"))
                    Text("→ \(r.verdict.rawValue)")
                }
                .font(.title3)
                if !r.detected.isEmpty, !r.isHit || r.section.isChord {
                    Text("Heard: \(r.detected.map(Pitch.name(midi:)).joined(separator: " "))").font(.caption)
                }
                if let d = r.delayMs { Text(String(format: "Delay %.0f ms%@", d, r.delayFromFrame ? " (no attack seen)" : "")).font(.caption) }
                if !r.noteScores.isEmpty { Text(r.noteScores.joined(separator: "  ")).font(.caption2).foregroundStyle(.secondary) }
            } else {
                Text("–").foregroundStyle(.secondary)
            }
        }
    }
}

/// The full 88-key keyboard (A0...C8) with the expected keys lit, the heard key outlined
/// and middle C marked with a dot. Keys outside the detector range are dimmed.
struct MiniKeyboard: View {
    var highlighted: Set<Int>
    var heard: Int?
    var range = 21...108
    var detectable = Pitch.supportedRange

    var body: some View {
        Canvas { ctx, size in
            let whites = range.filter(Pitch.isWhiteKey)
            let w = size.width / CGFloat(whites.count)
            for (i, m) in whites.enumerated() {
                let r = CGRect(x: CGFloat(i) * w, y: 0, width: w - 1, height: size.height)
                let fill: Color = highlighted.contains(m) ? .blue : (detectable.contains(m) ? .white : Color(white: 0.82))
                ctx.fill(Path(r), with: .color(fill))
                ctx.stroke(Path(r), with: .color(.gray), lineWidth: 0.5)
                if heard == m { ctx.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: .color(.green), lineWidth: 3) }
                if m == 60 {
                    let d = min(w * 0.6, 7)
                    ctx.fill(Path(ellipseIn: CGRect(x: r.midX - d / 2, y: size.height * 0.68, width: d, height: d)),
                             with: .color(highlighted.contains(m) ? .white : .red))
                }
                if m % 12 == 0 {
                    ctx.draw(Text(Pitch.name(midi: m)).font(.system(size: 7)), at: CGPoint(x: r.midX, y: size.height - 7))
                }
            }
            for m in range where !Pitch.isWhiteKey(m) {
                guard let left = whites.firstIndex(of: m - 1) else { continue }
                let r = CGRect(x: CGFloat(left + 1) * w - w * 0.3, y: 0, width: w * 0.6, height: size.height * 0.6)
                ctx.fill(Path(r), with: .color(highlighted.contains(m) ? .blue : .black))
                if heard == m { ctx.stroke(Path(r), with: .color(.green), lineWidth: 3) }
            }
        }
    }
}
