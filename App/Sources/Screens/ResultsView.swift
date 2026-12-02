import PianoCore
import SwiftUI

/// Phase 0 numbers against the SPEC targets, per-note misses, and CSV export.
struct ResultsView: View {
    @Environment(AppModel.self) private var model
    @State private var exportURL: URL?
    @State private var confirmNewRun = false

    var body: some View {
        let s = model.summary
        List {
            Section("Single notes, C2–C6 (target: ≥ 95% correct, median delay < 120 ms)") {
                GroupRow(title: "White keys", group: s.singles, pass: s.singlesPass)
                GroupRow(title: "With pedal held", group: s.pedal, pass: nil)
                Text("Delay is decision − attack, measured on the audio clock. Add the input latency from the header row (\(model.route.map { String(format: "%.1f ms", $0.inputLatency * 1000) } ?? "–")) for the full figure.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Chords (no target yet: record hit rate and delay)") {
                ForEach(s.chords.keys.sorted(), id: \.self) { key in
                    GroupRow(title: key, group: s.chords[key]!, pass: nil)
                }
                Text("verifier = expected-chord check (Goertzel). basic-pitch@N ms = model run on N ms of audio after the attack; its delay includes inference time.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Single-note misses by key") {
                let misses = s.singlesPerNote.filter { $0.value.hits < $0.value.attempts }.sorted { $0.key < $1.key }
                if misses.isEmpty { Text("None").foregroundStyle(.secondary) }
                ForEach(misses, id: \.key) { midi, g in
                    LabeledContent(Pitch.name(midi: midi), value: "\(g.hits)/\(g.attempts)")
                }
            }
            Section("Export") {
                if let exportURL {
                    ShareLink(item: exportURL) { Label("Share phase0-log.csv", systemImage: "square.and.arrow.up") }
                } else {
                    Button("Prepare CSV") { exportURL = model.exportURL() }
                }
                Text("Audio clips of every attempt are in the Files app: On My iPhone › Piano Trainer › Phase0 › current › clips. With the phone connected, Finder shows the same folder under Files.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Start a new run (archives this one)", role: .destructive) { confirmNewRun = true }
            }
        }
        .navigationTitle("Results")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: model.records.count) { exportURL = nil }
        .confirmationDialog("Archive the current results and start over?", isPresented: $confirmNewRun) {
            Button("Archive and start over", role: .destructive) { model.newRun(); exportURL = nil }
        }
    }
}

private struct GroupRow: View {
    var title: String
    var group: Phase0Summary.Group
    var pass: Bool?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(String(format: "%.1f%% (%d/%d)", group.hitRate * 100, group.hits, group.attempts)).monospacedDigit()
            Text(group.medianDelayMs.map { String(format: "%.0f ms", $0) } ?? "–").monospacedDigit().frame(width: 70, alignment: .trailing)
            if let pass {
                Image(systemName: pass ? "checkmark.seal.fill" : "xmark.seal").foregroundStyle(pass ? .green : .orange)
            }
        }
    }
}
