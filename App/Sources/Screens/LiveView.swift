import PianoCore
import SwiftUI

/// Large readout of the detected note and cents, plus a log of note events.
struct LiveView: View {
    @Environment(AppModel.self) private var model
    @State private var exportURL: URL?

    var body: some View {
        let frame = model.snapshot.frame
        let est = frame?.estimate
        let clear = (est?.clarity ?? 0) >= 0.85 && !(frame?.gated ?? true)
        HStack(spacing: 24) {
            VStack(spacing: 12) {
                Text(model.snapshot.currentNote.map(Pitch.name(midi:)) ?? "–")
                    .font(.system(size: 120, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .frame(minWidth: 260)
                Text(clear ? "\(frame?.nearestMidi.map(Pitch.name(midi:)) ?? "") · \(String(format: "%.1f Hz", est?.frequency ?? 0))" : "no clear pitch")
                    .font(.title3).foregroundStyle(.secondary)
                CentsNeedle(cents: clear ? frame?.cents ?? 0 : nil)
                    .frame(height: 44)
                Meter(label: "Clarity", value: est?.clarity ?? 0, mark: 0.85)
                Meter(label: "Level", value: min(1, (log10(max(est?.rms ?? 1e-6, 1e-6)) + 5) / 5), mark: nil)
                if model.snapshot.droppedSamples > 0 {
                    Text("Dropped samples: \(model.snapshot.droppedSamples)").font(.caption).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading) {
                HStack {
                    Text("Note events").font(.headline)
                    Spacer()
                    Button("Clear") { model.liveNotes.removeAll() }
                    if let exportURL {
                        ShareLink(item: exportURL) { Label("Export", systemImage: "square.and.arrow.up") }
                    } else {
                        Button("Prepare CSV") { exportURL = model.liveLogURL() }
                    }
                }
                List(model.liveNotes.filter { $0.kind == .on }.suffix(200).reversed()) { n in
                    HStack {
                        Text(Pitch.name(midi: n.midi)).font(.title3.bold()).frame(width: 60, alignment: .leading)
                        Text(String(format: "%+.0f¢", n.cents)).frame(width: 50)
                        Text(n.delayMs.map { String(format: "%.0f ms", $0) } ?? "no attack").foregroundStyle(.secondary)
                        if n.octaveGuard { Image(systemName: "arrow.up.arrow.down").foregroundStyle(.orange) }
                        Spacer()
                        Text(String(format: "%.2f s", n.time)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .listStyle(.plain)
            }
            .frame(width: 340)
        }
        .padding()
        .safeAreaInset(edge: .top) { AudioStatusRow().padding(.horizontal) }
        .navigationTitle("Live detector")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: model.liveNotes.count) { exportURL = nil }
    }
}

struct CentsNeedle: View {
    var cents: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Rectangle().fill(.green.opacity(0.35)).frame(width: w * 0.2).offset(x: w * 0.4)
                Rectangle().fill(.primary).frame(width: 2).offset(x: w / 2 - 1)
                if let cents {
                    Circle().fill(abs(cents) <= 10 ? .green : .orange)
                        .frame(width: 22, height: 22)
                        .offset(x: w / 2 + CGFloat(max(-50, min(50, cents)) / 50) * (w / 2 - 11) - 11)
                        .animation(.easeOut(duration: 0.08), value: cents)
                }
            }
        }
        .overlay(alignment: .bottom) {
            HStack { Text("−50¢"); Spacer(); Text("0"); Spacer(); Text("+50¢") }.font(.caption2).foregroundStyle(.secondary).offset(y: 16)
        }
    }
}

struct Meter: View {
    var label: String
    var value: Double
    var mark: Double?

    var body: some View {
        HStack {
            Text(label).font(.caption).frame(width: 56, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.tint).frame(width: geo.size.width * max(0, min(1, value)))
                    if let mark { Rectangle().fill(.red).frame(width: 2).offset(x: geo.size.width * mark) }
                }
            }
            .frame(height: 10)
        }
    }
}
