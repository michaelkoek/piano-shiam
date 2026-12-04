import PianoCore
import SwiftUI

/// Home: the songs, and the Phase 0 tools under Diagnostics.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    private let songs = SongLibrary.builtIn()
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Piano \(Text("Shiam").italic().foregroundStyle(Theme.brass))")
                            .font(Theme.serif(34, weight: .bold)).foregroundStyle(Theme.ink)
                        Text("Pick a song and learn it in three stages. Each one waits for you on every note.")
                            .font(.system(size: 15)).foregroundStyle(Theme.ink2)
                    }
                    if !model.calibration.isCalibrated {
                        NavigationLink { CalibrationView() } label: {
                            Label("Calibrate the microphone first: 1 minute at the piano", systemImage: "tuningfork")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.late.opacity(0.18)))
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14)], spacing: 14) {
                        ForEach(songs) { song in
                            NavigationLink { SongStagesView(song: song) } label: { SongCard(song: song) }
                                .buttonStyle(.plain)
                        }
                    }
                    NavigationLink { DiagnosticsView() } label: {
                        Label("Diagnostics: live detector, calibration, Phase 0 test", systemImage: "waveform")
                            .font(.system(size: 14)).foregroundStyle(Theme.ink2)
                    }
                }
                .padding(24)
            }
            .background(Theme.paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                if let song = songs.first(where: { $0.id == id }) {
                    // `-openMode` (Listen/Practice screenshots) goes to the play screen; otherwise the stages.
                    if UserDefaults.standard.string(forKey: "openMode") != nil { PlayView(song: song) } else { SongStagesView(song: song) }
                }
            }
        }
        .tint(Theme.ink)
        .onAppear {
            // Debug/screenshot hook: launch with `-openSong <id>` to go straight to a song.
            if path.isEmpty, let id = UserDefaults.standard.string(forKey: "openSong") { path.append(id) }
        }
    }
}

private struct SongCard: View {
    let song: Song

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Level \(song.level)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.brass)
                Spacer()
                Text(song.tracks.map(\.hand).contains(.left) ? "Both hands" : "Right hand").font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
            Text(song.title).font(Theme.serif(22)).foregroundStyle(Theme.ink)
            Text(song.composer).font(Theme.serif(14, weight: .regular).italic()).foregroundStyle(Theme.ink2)
            Text("\(song.steps().count) notes · \(Int((song.lengthInBeats / song.beatsPerBar).rounded(.up))) bars")
                .font(Theme.rounded(12, weight: .medium)).foregroundStyle(Theme.ink3)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.card).shadow(color: .black.opacity(0.08), radius: 8, y: 3))
    }
}

/// The Phase 0 screens, kept for checking detection at the piano.
struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                AudioStatusRow()
            }
            Section("Detection") {
                NavigationLink { LiveView() } label: {
                    Label("Live detector", systemImage: "waveform")
                }
                NavigationLink { CalibrationView() } label: {
                    LabeledContent {
                        Text(model.calibration.isCalibrated ? "Done" : "Not done").foregroundStyle(model.calibration.isCalibrated ? .green : .orange)
                    } label: {
                        Label("Calibration", systemImage: "tuningfork")
                    }
                }
            }
            Section("Phase 0 test protocol") {
                NavigationLink { TestRunnerView() } label: {
                    LabeledContent {
                        Text(model.testCompleted ? "Complete" : "Step \(model.stepIndex + 1) of \(model.plan.count)")
                    } label: {
                        Label("Test protocol", systemImage: "checklist")
                    }
                }
                NavigationLink { ResultsView() } label: {
                    LabeledContent {
                        Text("\(model.records.count) rows")
                    } label: {
                        Label("Results and export", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .navigationTitle("Diagnostics")
        .toolbar(.visible, for: .navigationBar)
    }
}

/// Microphone state, start/stop, and the pause banner. Shown on every screen.
struct AudioStatusRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: model.isRunning ? "mic.fill" : "mic.slash")
                .font(.title2)
                .foregroundStyle(model.isRunning ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                if model.permission == .denied {
                    Text("Microphone access is off").font(.headline)
                    Text("Turn it on in Settings › Privacy & Security › Microphone. The app cannot hear the piano without it.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let reason = model.pausedReason {
                    Text("Paused: \(reason)").font(.headline)
                    Text("Tap Resume when ready.").font(.caption).foregroundStyle(.secondary)
                } else if model.isRunning {
                    Text("Listening").font(.headline)
                    if let r = model.route {
                        Text("\(Int(r.sampleRate)) Hz · buffer \(String(format: "%.1f", r.ioBufferDuration * 1000)) ms · input latency \(String(format: "%.1f", r.inputLatency * 1000)) ms\(r.headphones ? " · headphones" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Microphone off").font(.headline)
                }
                if let e = model.errorMessage { Text(e).font(.caption).foregroundStyle(.red) }
            }
            Spacer()
            if model.permission == .denied {
                Button("Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } else if model.isRunning {
                Button("Stop") { model.stopAudio() }
            } else {
                Button(model.pausedReason == nil ? "Start" : "Resume") { Task { await model.startAudio() } }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
