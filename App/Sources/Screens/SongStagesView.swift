import PianoCore
import SwiftUI

/// A song's three stages (D34): Part 1, Part 2, Full song, each with its best % cleared.
/// "All modes" keeps the full play screen (Listen, Wait, Practice) one tap away.
struct SongStagesView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let song: Song
    @State private var selected: Stage?
    @State private var allModes = false
    @State private var game = false
    private static var openedStageHook = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button { dismiss() } label: { Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)) }
                    .buttonStyle(CapsuleButtonStyle())
                    .accessibilityLabel("Back")
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(Theme.serif(28, weight: .bold)).foregroundStyle(Theme.ink)
                    Text(song.composer).font(Theme.serif(15, weight: .regular).italic()).foregroundStyle(Theme.ink2)
                }
                Spacer()
                Button { allModes = true } label: { Label("All modes", systemImage: "slider.horizontal.3") }
                    .buttonStyle(CapsuleButtonStyle())
            }
            HStack(spacing: 14) {
                ForEach(song.stages()) { stage in
                    Button { selected = stage } label: {
                        StageCard(stage: stage, song: song, progress: app.progress.progress(song: song.id, stage: stage.index))
                    }
                    .buttonStyle(.plain)
                }
            }
            GameRow(score: app.progress.score(song: song.id)) { game = true }
            Text("Each stage waits for you on every note. The % is the share of notes you played right first time.")
                .font(.system(size: 13)).foregroundStyle(Theme.ink3)
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
        .navigationDestination(item: $selected) { StagePlayView(song: song, stage: $0) }
        .navigationDestination(isPresented: $allModes) { PlayView(song: song) }
        .navigationDestination(isPresented: $game) { PlayView(song: song, mode: .game) }
        .onAppear {
            // Debug/screenshot hook: `-openStage <0|1|2>` goes straight into a stage, once.
            guard !Self.openedStageHook, let n = UserDefaults.standard.string(forKey: "openStage").flatMap(Int.init),
                  song.stages().indices.contains(n) else { return }
            Self.openedStageHook = true
            selected = song.stages()[n]
        }
    }
}

private struct StageCard: View {
    let stage: Stage
    let song: Song
    let progress: StageProgress?

    var body: some View {
        let bars = stage.bars(beatsPerBar: song.beatsPerBar)
        let best = progress?.best ?? 0
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Stage \(stage.index + 1)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.brass)
                Spacer()
                Text("bars \(bars.lowerBound)–\(bars.upperBound)").font(Theme.rounded(12, weight: .medium)).foregroundStyle(Theme.ink3)
            }
            Text(stage.name).font(Theme.serif(22)).foregroundStyle(Theme.ink)
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Theme.line, lineWidth: 7)
                    Circle().trim(from: 0, to: best).stroke(Theme.brass, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(progress == nil ? "–" : "\(Int((best * 100).rounded()))%")
                        .font(Theme.rounded(15, weight: .bold)).foregroundStyle(Theme.ink).monospacedDigit()
                }
                .frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 2) {
                    Text(progress == nil ? "Not played yet" : best >= 1 ? "Cleared" : "Best so far")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink2)
                    if let p = progress { Text("\(p.runs) run\(p.runs == 1 ? "" : "s")").font(.system(size: 12)).foregroundStyle(Theme.ink3) }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20).fill(Theme.card).shadow(color: .black.opacity(0.08), radius: 8, y: 3))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(best >= 1 ? Theme.brass.opacity(0.7) : Theme.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(stage.name), bars \(bars.lowerBound) to \(bars.upperBound), \(progress == nil ? "not played yet" : "best \(Int((best * 100).rounded())) percent")")
    }
}

/// The scored run (SPEC "Game"): best stars and accuracy, and a button to play it.
private struct GameRow: View {
    let score: SongScore?
    var onPlay: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Game").font(Theme.serif(20)).foregroundStyle(Theme.ink)
                Text("Falling notes at full tempo. Stars at 70, 85 and 95%.").font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
            Spacer()
            StarRow(stars: score?.bestStars ?? 0, size: 20)
            if let s = score {
                Text("best \(Int((s.bestAccuracy * 100).rounded()))%").font(Theme.rounded(13, weight: .medium)).foregroundStyle(Theme.ink2)
            }
            Button(action: onPlay) { Label("Play", systemImage: "play.fill") }
                .buttonStyle(CapsuleButtonStyle(prominent: true))
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 20).fill(Theme.card).shadow(color: .black.opacity(0.08), radius: 8, y: 3))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke((score?.bestStars ?? 0) == 3 ? Theme.brass.opacity(0.7) : Theme.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}
