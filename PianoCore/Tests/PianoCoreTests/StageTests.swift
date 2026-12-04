import Foundation
import Testing
@testable import PianoCore

@Suite struct StageTests {
    @Test func everySongSplitsIntoTwoPartsAndTheFullSong() throws {
        for id in Songs.all {
            let s = try Songs.load(id)
            let st = s.stages()
            #expect(st.map(\.name) == ["Part 1", "Part 2", "Full song"], "\(id)")
            #expect(st[0].range.lowerBound == 0 && st[0].range.upperBound == st[1].range.lowerBound, "\(id)")
            #expect(st[1].range.upperBound == s.lengthInBeats && st[2].range == 0..<s.lengthInBeats, "\(id)")
            // Split on a bar line, with notes on both sides.
            #expect(st[1].range.lowerBound.truncatingRemainder(dividingBy: s.beatsPerBar) == 0, "\(id)")
            let parts = s.steps(in: st[0]).count + s.steps(in: st[1]).count
            #expect(s.steps(in: st[0]).count > 0 && s.steps(in: st[1]).count > 0, "\(id)")
            #expect(parts == s.steps(in: st[2]).count, "\(id)")
        }
    }

    @Test func splitsFollowSectionsOrTheMiddleBar() throws {
        #expect(try Songs.load("minuet-in-g").stages()[1].range.lowerBound == 48)     // sections A | B
        #expect(try Songs.load("gymnopedie-1").stages()[1].range.lowerBound == 117)   // A | A'
        let buns = try Songs.load("hot-cross-buns")                                     // one section: middle bar
        #expect(buns.stages()[1].range.lowerBound == 8)
        #expect(buns.stages()[0].bars(beatsPerBar: 4) == 1...2)
        #expect(buns.stages()[1].bars(beatsPerBar: 4) == 3...4)
    }

    @Test func stageRunGivesPercentCleared() throws {
        let buns = try Songs.load("hot-cross-buns")
        let steps = buns.steps(in: buns.stages()[0])
        #expect(steps.map(\.id) == Array(steps.indices))
        let s = WaitModeSession(steps: steps)
        var t = 0.0
        for (i, step) in steps.enumerated() {
            t += 1
            if i == 1 { _ = s.handle(on(step.midiNotes[0] + 1, t, .touch)) } // one wrong key
            for m in step.midiNotes { _ = s.handle(on(m, t, .touch)) }
        }
        #expect(s.isFinished)
        #expect(s.summary.firstTry == steps.count - 1)
        #expect(abs(s.summary.accuracy - Double(steps.count - 1) / Double(steps.count)) < 1e-9)
    }

    @Test func progressKeepsTheBest() {
        let d0 = Date(timeIntervalSince1970: 0), d1 = Date(timeIntervalSince1970: 100)
        let p = StageProgress(best: 0.9, lastPlayed: d0).merged(with: StageProgress(best: 0.7, lastPlayed: d1))
        #expect(p == StageProgress(best: 0.9, runs: 2, lastPlayed: d1))
        #expect(StageProgress.key(song: "x", stage: 2) == "x#2")
    }
}
