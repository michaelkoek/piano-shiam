import Foundation

/// The Phase 0 test protocol from SPEC "Build phases":
/// every white key C2...C6 three times, 10 single notes with the pedal held,
/// then 10 two-note and 10 three-note chords through both chord methods.
public struct TestStep: Sendable, Identifiable, Equatable, Codable {
    public enum Section: String, Sendable, Codable, CaseIterable {
        case singles, pedal, chords2, chords3

        public var title: String {
            switch self {
            case .singles: "White keys C2–C6"
            case .pedal: "Single notes, pedal held"
            case .chords2: "Two-note chords"
            case .chords3: "Three-note chords"
            }
        }

        public var isChord: Bool { self == .chords2 || self == .chords3 }
    }

    public var id: Int
    public var section: Section
    public var expected: [Int]
    /// 1-based pass number within the section (singles run three passes).
    public var pass: Int

    public var expectedNames: String { expected.map(Pitch.name(midi:)).joined(separator: "+") }
}

public enum TestPlan {
    public static let twoNoteChords: [[String]] = [
        ["C4", "E4"], ["D4", "F4"], ["E4", "G4"], ["F4", "A4"], ["G4", "B4"],
        ["A3", "C4"], ["C3", "E3"], ["F3", "A3"], ["G3", "E4"], ["C4", "A4"],
    ]
    public static let threeNoteChords: [[String]] = [
        ["C4", "E4", "G4"], ["F4", "A4", "C5"], ["G3", "B3", "D4"], ["A3", "C4", "E4"], ["D4", "F4", "A4"],
        ["E4", "G4", "B4"], ["C4", "F4", "A4"], ["B3", "D4", "G4"], ["C3", "E3", "G3"], ["G4", "B4", "D5"],
    ]
    /// Stepwise with the pedal held, so earlier notes keep ringing under each new one.
    public static let pedalNotes = ["C4", "D4", "E4", "F4", "G4", "A4", "G4", "F4", "E4", "D4"]

    public static func standard(passes: Int = 3, includePedal: Bool = true) -> [TestStep] {
        var steps: [TestStep] = []
        func add(_ section: TestStep.Section, _ notes: [Int], pass: Int = 1) {
            steps.append(TestStep(id: steps.count, section: section, expected: notes, pass: pass))
        }
        let whiteKeys = (36...84).filter(Pitch.isWhiteKey) // C2...C6
        for p in 1...passes { for k in whiteKeys { add(.singles, [k], pass: p) } }
        if includePedal { for n in pedalNotes { add(.pedal, [Pitch.midi(name: n)!]) } }
        for c in twoNoteChords { add(.chords2, c.map { Pitch.midi(name: $0)! }) }
        for c in threeNoteChords { add(.chords3, c.map { Pitch.midi(name: $0)! }) }
        return steps
    }
}
