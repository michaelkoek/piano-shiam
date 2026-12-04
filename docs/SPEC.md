Piano trainer — build spec for Claude Code

Summary
A personal native iPhone app, written in Swift, that listens through the microphone while you play an acoustic piano or a keyboard without MIDI, checks each note, and teaches sight-reading, chords and pedalling through progressively harder public-domain pieces.
Decisions already made:
Topic
Decision
Consequence
Device
iPhone only, landscape, on the music stand
Native app. No web version.
Stack
Swift: SwiftUI, AVAudioEngine, Accelerate, Core ML, CoreMIDI
Best audio latency and control. MIDI becomes possible on the phone.
Instrument
Acoustic piano or keyboard without MIDI
Microphone is the main input. Detection quality is the whole product.
Starting level
Reads some notes
Course starts with a short refresher, then hands together and rhythm.
Who builds it
Claude Code on your Mac, from this spec
It can compile with Xcode's command-line tools and fix its own build errors.
First build
Phase 0 and Phase 1
Detection test screen, then one playable song in Wait mode.
Install
Xcode to your own iPhone
Free account: reinstall every 7 days. Paid account: about a year, plus TestFlight.
Build order matters more than feature count. Phase 0 is a one-page detection test on your own piano. If that does not reach the targets in the phases section, the rest of the plan changes.
Constraints
Three constraints shape every other section.

1.  The microphone is the only input you have today. A native app can use MIDI through CoreMIDI, so a MIDI input source is built from the start, but it stays untested on real hardware until you own a MIDI instrument.
2.  Microphone detection is strong for one note at a time and weak for several. Commercial apps have the same limit: reviewers report misreads on fast polyphonic passages and with background noise, and Simply's own support page recommends a cable for full accuracy. The spec therefore treats single notes as scored, and chords as verified against what is expected, with a softer verdict.
3.  iOS audio rules. Items for Claude Code to verify against current Apple documentation before writing audio code, since I am writing these from general knowledge:
    ◦ The app needs a microphone usage description in its Info.plist and must handle a denied permission.
    ◦ Use an audio session category that allows input and output together, with the mode that switches off the system's voice processing (measurement mode). Echo cancellation and gain control distort pitch.
    ◦ Sound played by the phone is picked up by its own microphone. In microphone mode the backing track is off by default and the metronome is visual, unless headphones are connected. Detect the audio route to decide.
    ◦ Handle interruptions (calls, Siri) and route changes (headphones plugged in or removed) by pausing the run.
    ◦ Keep the screen awake during a run.
    What this rules out for version 1: scoring note length, scoring pedal, scoring dynamics, and any feedback on hand position or fingering. The app can show finger numbers but cannot check them.
    Architecture
    Everything runs on the phone and stores data on the phone. There is no backend in version 1.
    The code is split in two. PianoCore is a Swift package with no UI and no audio hardware: models, judge, transport and the detection maths. It is tested on the Mac with swift test, using synthesised and recorded tones as fixtures. The app target holds SwiftUI screens, the audio engine and MIDI. This split lets Claude Code verify most logic without a phone.
    Module
    Responsibility
    Apple framework or library (verify current APIs)
    App shell
    SwiftUI app, landscape only, screen kept awake during a run
    SwiftUI
    Input sources
    One protocol, four implementations: microphone, touch keyboard, MIDI, simulated (replays a recorded event log)
    Own code, CoreMIDI
    Audio input
    Audio session setup, engine input tap delivering sample buffers
    AVFoundation (AVAudioSession, AVAudioEngine)
    Detection
    Pitch detection for single notes, expected-chord verification, optional neural model for chords
    Accelerate (vDSP) for FFT; Core ML with the Basic Pitch model
    Transport
    Clock from audio time, tempo, count-in, loop region, wait mode
    Own code in PianoCore
    Judge
    Matches note events to expected notes, produces verdicts and score
    Own code in PianoCore, unit tested
    Sheet view
    Draws staves from song data, playhead, per-note colour
    VexFlow bundled inside a web view, behind a protocol so a native renderer can replace it later
    Key view
    2 to 3 octave keyboard that scrolls to the active range
    SwiftUI Canvas
    Game view
    Falling notes onto the key view
    SwiftUI Canvas with a timeline, or SpriteKit
    Sound
    Demo playback, recording playback, metronome click, generated backing
    AVAudioUnitSampler with a freely licensed piano SoundFont
    Import
    MIDI and MusicXML to the internal song format
    Own parsers (XMLParser for MusicXML)
    Storage
    Progress, scores, recordings, imported songs, calibration
    SwiftData
    The input interface is the key design point. Every source emits the same event, so the judge and all views never know where a note came from:
    struct NoteEvent: Sendable {
    enum Kind { case on, off }
    enum Source { case mic, touch, midi, simulated }
    let kind: Kind
    let midi: Int // 60 = middle C
    let time: TimeInterval // audio-clock seconds, latency-compensated
    let confidence: Double // 1 for touch and MIDI, 0...1 for microphone
    let source: Source
    }

protocol NoteInputSource: AnyObject {
var events: AsyncStream<NoteEvent> { get }
func start() async throws
func stop()
func expect(\_ midiNotes: [Int]) // used by the microphone source only
}
The song format further down is written as a TypeScript type because it doubles as the JSON schema for song files. In the app it is a set of Codable Swift structs with the same fields.
Sync across devices is out of scope for version 1. If you want it later, iCloud through SwiftData is the shortest route.
Note detection engine
The detector answers a narrower question than "what is being played". It answers "is the expected note sounding now". That is far easier and is the reason this is feasible on a phone.
Single notes (scored)
• An AVAudioSinkNode on the audio engine delivers the microphone signal (the input tap is limited to 100–400 ms buffers, see docs/DECISIONS.md D3) in frames of about 2048 to 4096 samples with overlap.
• A pitch method (McLeod or YIN) returns frequency and clarity per frame. Convert to the nearest MIDI note using the calibrated tuning reference.
• An onset detector (rise in energy or spectral flux) marks new attacks, so a repeated note counts twice.
• A note-on event fires when the same pitch holds for 2 consecutive frames with clarity above a threshold.
• Supported range for version 1: C2 to C7. Lower notes need longer windows and are slow to detect.
• Guard against octave errors: when the result is exactly one octave from the expected note, check the energy at the expected fundamental before calling it wrong.
Chords and two hands (verified, softer verdict)
• The judge calls expect() with the notes due next.
• For each expected note, measure energy at its fundamental and first 3 to 4 harmonics (Goertzel or FFT bins) against the noise floor.
• Verdict is "heard" or "not heard" per expected note. The app does not try to name unexpected extra notes inside a chord.
• Notes an octave apart, and notes that share harmonics, cannot be separated reliably. The arrangements avoid these until Phase 0 shows what your piano and phone can do.
Calibration (first run, and from settings)

1.  Noise floor: 3 seconds of silence.
2.  Tuning: play A4 and middle C. Store the offset in cents. An acoustic piano is often flat as a whole.
3.  Latency: play 8 notes on a visual beat. Store the median delay and subtract it from every event.
    False reds are the main risk to enjoyment. Reviews of Simply Piano repeatedly mention correct notes not being heard. Rules:
    • Mark a note wrong (red) only on a confident, stable detection of a different pitch.
    • Otherwise show "not heard" (grey) and do not break the streak in wait mode.
    • Always offer a "skip, I played it" tap in wait mode.
    Second detector for chords, tested in Phase 0: Spotify's open-source Basic Pitch model recognises several notes at once and is published in a Core ML conversion. Phase 0 runs it next to the expected-chord verifier on the same chords and records hit rate and delay for both. Whether it is fast enough for live feedback on your iPhone is unproven. If it is too slow for live use, it still serves for the after-the-run report on a recording.
    Songs and sheet music
    The app never stores sheet music as images or PDFs. A song is note data, and the sheet view, key view and game view are all drawn from the same data.
    type Song = {
    id: string;
    title: string;
    composer: string;
    license: 'public-domain' | 'own-import';
    genre: 'classical' | 'traditional' | 'kids' | 'exercise' | 'pop' | 'film';
    level: 1 | 2 | 3 | 4 | 5 | 6;
    skills: string[]; // e.g. ['hands-together', 'eighth-notes']
    micFriendly: 'high' | 'medium' | 'low';
    bpm: number;
    timeSignature: [number, number];
    keySignature: string; // 'C', 'G', 'F', 'Am' ...
    tracks: {
    hand: 'R' | 'L';
    notes: { midi: number; start: number; dur: number; finger?: 1|2|3|4|5 }[];
    }[]; // start and dur in beats
    chords?: { beat: number; symbol: string }[]; // 'C', 'Am', 'F', 'G7' for lead-sheet mode and backing
    pedal?: { down: number; up: number }[]; // sustain pedal spans in beats
    sections?: { name: string; fromBeat: number; toBeat: number }[];
    };
    Where the music comes from
    Source
    What
    Notes
    Built in
    Scales, exercises and about 25 public-domain pieces, arranged per level
    Claude Code writes these as JSON. Every arrangement gets checked by ear using demo playback.
    Import
    Your own MIDI or MusicXML file
    Public-domain scores are available from IMSLP, Mutopia and the public-domain section of MuseScore.
    Pop songs
    Not bundled
    The melodies are copyrighted and commercial apps license them. Import covers files you have the right to use.
    Import rules
    • MIDI: split hands by track if there are two, otherwise split at middle C and let the user adjust the split point. Quantise to sixteenth notes.
    • MusicXML: read parts, staves, key and time signature directly. Prefer this format, since MIDI loses the notation details.
    • After import, the app computes a difficulty estimate (range, note density, number of simultaneous notes, hand span) and a micFriendly rating, and warns before starting a song rated low.
    Choosing a piece
    • Course tab: fixed order, next lesson unlocks at 2 stars.
    • Library tab: every song, filter by level, skill and microphone rating. Nothing is locked.
    • "Recommended next": the lowest-level song with a skill tag where your recent accuracy is under 85%.
    Screens and play modes
    The play screen is landscape with three stacked areas: sheet (top), falling notes (middle, optional), keyboard (bottom). Each mode switches areas on or off.
    Mode
    Sheet
    Falling notes
    Key hints
    Clock
    Purpose
    Listen
    On, playhead moves
    Off
    Keys light up
    Runs
    Hear the piece before playing
    Wait
    On, notes in hand colour until played (see docs/design/DESIGN.md)
    Off
    Next key highlighted
    Stops until the right note or chord
    First contact with new notes
    Practice (play-along)
    On, scrolling
    Optional
    Optional
    Runs at 50 to 100% tempo, optional backing
    Build up speed, loop a section
    Game
    Small
    On
    Off
    Runs at full tempo
    Scored run, the Guitar Hero mode
    Sheet only
    On, no colour until played
    Off
    Off
    Runs
    The real test of reading
    Lead sheet
    Melody staff with chord symbols above
    Off
    Chord shape shown on keys, optional
    Runs or waits
    Play pop-style: melody right, chords left
    Per song the order is Listen, Wait, Practice, Game, Sheet only. This is a change from your brief, where the game came last. Falling notes are the easiest view to follow and sheet music the hardest, so a reading course has to end on the sheet. The game stays as the scored, fun run in between and is replayable any time.
    Stages (added 2026-12-03, owner request, D34)
    • Each song is learned in three stages: Part 1, Part 2, Full song. With two or more sections the song splits into two halves by section; otherwise at the bar line nearest the middle.
    • A stage is played on the sheet alone (no keys, no falling notes), in Wait mode: the step to play has a coloured band and its notes in hand colour, every other note is plain ink, played notes turn green, a wrong key shows a red chip at the step.
    • The result is the % of steps played right first time. The best % per stage is stored and shown on the song's stage screen. All modes (Listen, Wait, Practice) stay one tap away.
    • This is a waiting version of the Sheet-only view in the table above, which still runs at tempo in a later phase.
    Controls on the play screen
    • Tempo: 50, 60, 75, 90, 100%.
    • Hands: right, left, both. The other hand is played by the app in Practice mode when headphones are on.
    • Loop: tap two bar lines to set a region.
    • Count-in of one bar, with a visual metronome. Click sound only with headphones in microphone mode.
    • Hint level: note names on keys, finger numbers, both, none. Defaults fade out by level.
    • Input indicator: a small live meter showing the note the microphone currently hears. This builds trust and makes detection problems obvious.
    Phone-specific layout
    • The staff scrolls right to left under a fixed vertical playhead at one third of the width, with about 2 bars visible on a phone and 4 on a tablet. Paging by bar is a setting, since some people read better from a still page.
    • The keyboard shows only the octaves the current section uses.
    • The touch keyboard is a development and travel input. Keys are too narrow on a phone for real technique, so it is never the suggested input.
    Visual guidance
    • Hands: right hand blue, left hand purple, on note heads before they are played, on falling notes and on key highlights. Feedback colours (green, yellow, red, grey) replace the hand colour once a note is judged, so the two never mix.
    • Finger numbers 1 to 5 appear above notes on the staff and on the highlighted keys. They fade out per level.
    • Upcoming notes: the next key is fully lit, the one after it is outlined.
    • Pedal: a pedal lane under the bass staff shows each press as a bar and each change as a notch. A foot indicator beside the keyboard counts down to the next press or change. See the pedal part of the curriculum.
    Backing tracks
    • Studio recordings are out of scope: they need licences and a recording per song. The app generates its own accompaniment (bass, light drums, sustained chords) from the song's chord data, so it follows any tempo setting exactly.
    • In microphone mode the backing plays only when headphones are connected. Otherwise the phone's speaker feeds the detector.
    • The click track and the 4-beat count-in follow the same rule: visual always, audible with headphones.
    Other screens: Home (today's workout, streak, continue), Course, Library, Theory, Recordings, Settings (calibration, input source, hints).
    Curriculum
    Two tracks run side by side: a playing track of pieces, and a theory track of short lessons on chords and general musical knowledge. Each playing level unlocks the theory lessons it needs.
    A 2-minute placement check on first run (name 10 notes on both staves, play one five-finger melody) decides whether you start at level 1 or 2.
    Playing track
    Level
    New skill
    Example pieces (all public domain)
    Microphone fit
    1
    Refresher: C position, both staves, quarter, half and whole notes, one hand at a time
    Hot Cross Buns, Ode to Joy (right hand), Aura Lee
    High
    2
    Hands together, left hand holds single notes
    Ode to Joy (both hands), Frère Jacques, Twinkle Twinkle
    Medium
    3
    Rhythm: eighth notes, dotted notes, rests, ties, 3/4 time
    Jingle Bells, Amazing Grace, Scarborough Fair
    Medium
    4
    Leaving the five-finger position: scales with thumb-under, G and F major, first sharps and flats
    C, G, F major scales, Minuet in G (Petzold), Greensleeves
    High to medium
    5
    Chords in the left hand: broken first, then block chords, primary chords, inversions
    Canon in D (simplified), Prelude in C (Bach), The Entertainer (simplified)
    High for broken chords, low for block chords
    6
    Independence, expression, sustain pedal with marked changes
    Für Elise (opening), Gymnopédie No. 1
    Medium
    Arrangements are written for the microphone: left-hand parts use single notes and broken chords wherever the music allows. Bach's Prelude in C is ideal, since it is one note at a time throughout.
    The levels group into four named paths on the course screen: Basics (levels 1 and 2, plus a skippable Middle C, posture and rhythm primer), Essentials (levels 3 and 4), Chords and Lead Sheets (level 5 and the chord units), Intermediate (level 6).
    Every new note, rhythm or technique is introduced by a bite-sized lesson before the piece that uses it: 3 to 5 animated cards with a staff and keyboard diagram, then a 30-second drill on only that element. These are drawn and animated in the app. Recorded video is out of scope.
    Theory track: chords and good-to-know music knowledge
    Each lesson is 2 to 4 minutes: a short explanation with a keyboard and staff diagram, a tap quiz that needs no microphone, then a playing exercise.
    Unit
    Lessons
    Playing exercise
    Keyboard and staff
    Octaves and note names, ledger lines, landmark notes, sharps, flats and naturals
    Find and play named notes
    Rhythm and metre
    Note and rest values, time signatures, counting aloud, tempo markings
    Clap or play one note in rhythm
    Intervals
    Half and whole steps, seconds to octaves, recognising intervals on the staff
    Play the interval from a given note, one note after the other
    Scales and keys
    Major scale pattern (whole, whole, half, whole, whole, whole, half), key signatures, circle of fifths, relative minor
    Scales, hands separate then together
    Chords 1
    Major and minor triads and how they are built (4+3 and 3+4 half steps), chord symbols
    Broken chord, then block chord
    Chords 2
    Inversions, primary chords I, IV and V, moving between them with the least hand movement
    Chord changes in C, G and F
    Chords 3
    Common progressions such as I, V, vi, IV, diminished and augmented triads, seventh chords
    Play a progression with a right-hand melody
    Playing from chords
    Reading a lead sheet: melody plus chord symbols, simple left-hand patterns
    Accompany a known melody
    Expression
    Dynamics, articulation (legato, staccato), common Italian terms, pedal basics
    Explained and demonstrated, not scored
    Practice craft
    Posture and hand shape, slow practice, hands separate, how to break down a hard bar
    Checklist, no scoring
    Chord exercises always start broken (one note after another), which the microphone scores reliably. Block chords come second and use the softer "heard / not heard" verdict.
    Pedal: when to use it
    The sustain pedal (right) gets its own unit at level 5, and from then on pieces carry pedal markings. The microphone cannot tell reliably whether the pedal is down, so pedalling is shown and taught but not scored.
    Lesson
    What you learn
    What the pedals do
    Right: lifts the dampers so notes ring on. Left (una corda): softer tone. Middle: differs per instrument, often a practice mute on uprights
    Reading pedal marks
    "Ped." with a release star, and the bracket line with a notch at each change
    Legato pedalling
    Play the new chord first, then lift and press again straight after it. Hands go down, foot goes up and down. This joins chords without blurring them
    When to change
    At every change of harmony, and usually at the start of a bar or phrase
    When not to pedal
    Fast scale runs and stepwise passages, especially low on the keyboard; staccato notes; written rests; most Baroque music such as Bach, where little or none is the norm
    Good habits
    Learn a piece without pedal first, so the pedal adds colour and does not hide uneven fingers. Heel stays on the floor. Listen for blur and change sooner if you hear it
    How the app supports it:
    • Listen mode plays the piece with the marked pedalling, with a switch to hear it with and without pedal.
    • Wait mode shows a "change pedal" step where the marking has one, confirmed by a tap or simply by playing on.
    • Pieces for this unit: Gymnopédie No. 1, Für Elise, Canon in D. Prelude in C is offered both ways.
    • Holding the pedal makes notes overlap, which is harder for the detector. Phase 0 includes a test with the pedal down.
    • With a MIDI keyboard the pedal sends its own signal, so pedalling could be scored there later.
    Daily 5-minute workout
    Generated from your history: 1 note-reading flash drill (60 seconds), 1 theory quiz or chord drill, the 2 bars you missed most in the last session at 75% tempo, then one full run of the current piece.
    Scoring, feedback and recording
    Verdict per expected note
    Verdict
    Condition (after latency compensation)
    Shown as
    Perfect
    Right pitch within 80 ms of the beat position
    Green key, green note head
    Good
    Right pitch within 160 ms
    Light green
    Late or early
    Right pitch within 300 ms
    Yellow, with an arrow for direction
    Wrong
    Confident detection of a different pitch inside the window
    Red on the key actually played
    Not heard
    Nothing confident inside the window
    Grey note head
    The windows are starting values. Scale them with tempo percentage, and tune them in Phase 3 against your own playing.
    Run result
    • Accuracy: share of expected notes that were Perfect or Good.
    • Timing: median offset in ms, so you can see if you rush or drag.
    • Longest streak, and a per-bar heat strip showing where the mistakes were. Tapping a bar opens it as a loop in Practice mode.
    • Stars: 1 at 70% accuracy, 2 at 85%, 3 at 95%. Stars are earned in Game or Sheet-only mode at 100% tempo.
    • In microphone mode, note length is not scored, and chord notes count as Good when heard.
    Streaks, XP and badges
    • Daily streak: one completed workout or one scored run counts. One "freeze" per week, so a missed day does not reset it.
    • XP: 10 per completed lesson or drill, 20 per star earned for the first time. XP sets a player level shown on the home screen. It unlocks nothing; course progress depends on stars only.
    • Badges for milestones: first piece with both hands, first 3-star run, 7 and 30 day streaks, each path completed, first imported song, first piece with pedal.
    Recording and playback
    • Every run stores its note events (pitch, on-time, verdict) and the run settings. This is small and is kept for all runs.
    • Optional audio recording of the microphone for the same run, kept for the last 20 runs.
    • Playback screen: piano roll of what you played over what was expected, playable as real audio or re-synthesised from the events, with the same tempo control.
    • Free-play recording outside a song: stores detected events and audio, and can be saved as a song for the library. Accuracy of the saved notes is limited to what the microphone detected.
    Build phases
    Give Claude Code one phase at a time, together with this document. Do not start a phase until the previous one passes its check on the actual iPhone at the actual piano.
    Phase
    Build
    Passes when
0.  Detection test
    Xcode project, PianoCore package, microphone permission, audio session, engine tap, pitch detection, calibration, a large readout of the detected note and cents, a log you can export through the share sheet. Basic Pitch model run side by side on chords
    Every white key from C2 to C6 played 3 times: at least 95% correct. Median delay under 120 ms. 10 single notes with the pedal held. Then 10 two-note and 10 three-note chords through both chord methods: record hit rate and delay, no target yet
1.  Engine and first song
    Input protocol with microphone, touch, MIDI and simulated sources, song format, transport, judge with unit tests, key view, Wait mode, two level 1 songs as JSON
    swift test passes. A level 1 song is playable start to finish in Wait mode on the phone with the microphone
2.  Sheet
    Sheet view with scrolling playhead, per-note colour, hand colours, finger numbers, tempo control, count-in, loop, Listen and Practice modes
    The sheet stays in sync with the audio clock for a 32-bar piece at 50% and 100% tempo
3.  Game and scoring
    Falling-notes view, verdicts, result screen, per-bar heat strip, stars
    Two runs of the same piece, one careful and one sloppy, give clearly different scores, and no correct note shows red
4.  Course
    Level 1 to 3 songs, placement check, course and library screens, progress storage, hint fading, lesson cards, daily workout, streak, XP and badges
    You can use it for a week without touching the code
5.  Theory, chords, pedal
    Lesson format, tap quizzes, chord units, lead-sheet mode, generated backing, pedal unit and pedal lane
    A chord lesson can be completed with the microphone alone
6.  Import and recording
    MIDI and MusicXML import with chord symbols and pedal marks, difficulty estimate, recordings screen, playback
    A MusicXML file from a public-domain source imports and plays in all modes
7.  Later
    Levels 4 to 6 and remaining theory units, PDF import, iCloud sync, TestFlight
    As needed
    The first build is Phase 0 and Phase 1. Test Phase 0 at the piano before Claude Code starts Phase 1.
    PDF import (Phase 7, "Later") has two paths. PDFs exported from notation software store each note as a font character at an exact position, so they can be read directly and accurately. Photos and scans need music recognition, which so far only runs on a computer, so that conversion happens on your Mac. Both paths end in a correction screen that shows the app's version beside the original page.
    Each phase ends with a build installed on your iPhone and a short test at the piano. Claude Code cannot hear your piano, so your test results are the only real check on detection.
    Phase 0 decides three things: the scored note range, whether block chords get any verdict at all, and the default hit windows. Write the measured numbers back into this document before Phase 1.
    Phase 0 results (measured 2026-12-02, iPhone 16 Pro, owner's acoustic piano; details in docs/DECISIONS.md D20–D22, recordings in fixtures/)
    • Calibration: noise floor −70.9 dBFS, tuning −0.9 cents, latency (beat to detected attack, incl. display) 157 ms.
    • Single notes C2–C6, run 2 on the phone: 79/87 (90.8%). All 8 misses were the previous note still ringing and changing its apparent pitch before the new key was played (D22). The fix, replayed on the run 2 recordings, leaves 1 real miss, so about 86/87 (99%) is expected; replayed on run 1 (labelled from harmonic analysis of each clip): 77/78 (98.7%). Confirm in the Phase 1 test at the piano.
    • Delay, attack to decision: median 75 ms, p90 101 ms, max 106 ms. Target under 120 ms: met. By octave (median): C2 78, C3 86, C4 51, C5 56 ms. An attack time was found for 72 of 79 correct notes; the rest are timed from the first stable pitch frame.
    • Pedal held: 8/10 on the phone; both misses were the same ringing-note problem.
    • Two- and three-note chords, expected-chord verifier: 20/20 fully heard (run 1: 17/20), median 23 ms after the attack. Basic Pitch: every note heard in run 1 but only 11 of 20 chords in run 2, at 150 ms post-roll + 11–19 ms inference, and 20–36 extra notes per 10 chords (octaves and harmonics). Not usable for live verdicts.
    Decisions from these numbers
    • Scored note range: C2–C6 (MIDI 36–84) for scoring. C6–C7 is detected and shown on the input meter but not scored until tested. A0–B1 and D7–C8 are ignored (D19). Arrangements stay inside C2–C6.
    • Block chords: yes, with the softer verdict already in this spec. The verifier checks that each expected note is present: all present = Good, some missing = the missing ones Not heard. It cannot see an extra wrong note, so chords never show Wrong. Basic Pitch is kept only for the after-the-run report.
    • Hit windows: keep 80 / 160 / 300 ms. Timing uses the attack sample, so detection delay does not move a note's time. A note without a detected attack is timed up to ~85 ms late, so it can earn at most Good. Phase 1 (Wait mode) does not score timing; retune in Phase 3.
    Phase 3 (built 2026-12-04, D36): Game mode with falling notes, verdict pops, result card with stars, timing, streak and per-bar heat strip. Stars only in the Game at 100% tempo, whole song, all hands. Every Practice and Game run is logged in Documents/Runs for retuning the hit windows. At-piano check: docs/PHASE3-TEST.md.
    Phase 1 result (2026-12-02): passed. The owner played Hot Cross Buns and Ode to Joy start to finish in Wait mode with the microphone on the iPhone 16 Pro; both worked without problems. MIDI input is built but untested (no keyboard).
    Notes for Claude Code
    • Keep the Xcode project defined in text (a project generator file or a package-based layout), so it can be created and changed from the command line.
    • PianoCore has no UI and no audio hardware. Test it with swift test. Detection tests use synthesised tones with harmonics, plus recorded samples from the exported Phase 0 logs once they exist.
    • After every change, compile the app target with xcodebuild for a simulator and fix errors before reporting done.
    • Keep the simulated input source that replays a recorded event log. Use it for automated tests of scoring and for debugging detection problems.
    • Check current Apple documentation for every audio, MIDI and Core ML API before using it. Do not rely on memory for signatures or session options.
    • No third-party dependencies in Phases 0 and 1 unless you explain why and I agree.
    Kickoff prompt for Claude Code
    Save this document as docs/SPEC.md in an empty project folder, open the folder in VS Code, and give Claude Code this prompt.
    Read docs/SPEC.md completely before doing anything. It is the spec for a native
    iPhone piano-learning app in Swift.

Build Phase 0 and then Phase 1 from the "Build phases" section. Nothing beyond that.

Rules:

1. Start by listing your plan for Phase 0 and any questions where the spec is
   unclear. Wait for my answers before writing code.
2. Check which tools are installed (Xcode version, xcodebuild, swift, any project
   generator). Ask before installing anything.
3. Structure: a Swift package "PianoCore" (models, judge, transport, detection
   maths, no UI, no audio hardware) and an iOS app target (SwiftUI, audio engine,
   MIDI). Define the project in text so you can create and modify it yourself.
4. Before writing audio, MIDI or Core ML code, look up the current Apple
   documentation for the APIs you use. Do not trust memory for signatures.
5. Write unit tests for PianoCore and run `swift test`. Compile the app target with
   xcodebuild for a simulator after each change and fix all errors.
6. Use a placeholder bundle identifier and leave signing to me. Add the microphone
   usage description. Lock the app to landscape.
7. Songs: only public-domain music. For Phase 1 write "Hot Cross Buns" and
   "Ode to Joy" (right hand) as JSON in the spec's song format.
8. End of Phase 0: stop. Give me step-by-step instructions to run it on my iPhone
   from Xcode, and the test protocol from the spec as a checklist. The app must
   export its log as CSV. I will report the numbers; write them into docs/SPEC.md
   and adjust the Phase 1 plan to them before continuing.
9. Keep a docs/DECISIONS.md with every choice you make that the spec left open.
10. If something in the spec turns out to be wrong or impossible, say so and
    propose a change. Do not silently work around it.
    Feature checklist
    Your feature list checked against this spec. Everything not in the table was already covered as you described it: touch keyboard, colour feedback, wait mode, tempo control, looping, hand isolation, count-in, 5-minute workouts, stars and the post-song summary.
    Feature from your list
    Status
    What the spec does
    MIDI, plug-and-play, USB and Bluetooth
    Added
    Built in Phase 1 through CoreMIDI, now that the app is native. Untested on real hardware until you own a MIDI instrument. Bluetooth MIDI is never truly zero latency
    Microphone detects chords in real time
    Limited
    Single notes scored. Chords checked against the expected notes with a softer verdict. Phase 0 measures how far this goes
    Scrolling sheet with playhead
    Added
    Replaces paging as the default
    Hand colour coding
    Added
    Blue and purple, separate from feedback colours
    Finger numbers on keys and notes
    Added
    Was a hint option, now specified for both places
    Play-along with backing track
    Changed
    Generated accompaniment from chord data, headphones needed in microphone mode
    Full studio backing tracks
    Not planned
    Needs licences and a recording per song
    Tiered learning paths
    Added
    Basics, Essentials, Chords and Lead Sheets, Intermediate
    Bite-sized lessons with video
    Changed
    Animated cards plus a drill. No recorded video
    Library by difficulty and genre
    Changed
    Genre field added. Built in: classical, traditional, kids, exercises. Pop and film themes only through your own imports
    Lead sheet and chord mode
    Added
    Own play mode, chord symbols in the song format
    Streaks, XP, badges, levels
    Added
    Streak was there, XP and badges are new
    Pedal: when to use it
    Added
    Own unit, pedal lane in the sheet, demo with and without pedal. Shown and taught, not scored
    Risks and open questions
    Risk
    Effect
    Mitigation
    Block chords and two hands are not detected well enough
    Levels 5 and 6 and the chord lessons feel unfair
    Phase 0 measures it first. Arrangements favour broken chords. Softer verdict. The Basic Pitch model is the second attempt. A keyboard with USB or Bluetooth MIDI is the real fix
    Acoustic piano is out of tune or the room is noisy
    Wrong-note verdicts on correct notes
    Tuning and noise calibration, the confident-only rule for red, the live input meter
    The app's own sound reaches the microphone
    Detector hears the backing track
    Backing off in microphone mode, visual metronome, headphones detection
    Free signing lasts 7 days
    The app stops opening after a week until it is rebuilt from Xcode
    Start on the free account while building. Move to the paid developer account once you practise daily
    Grand staff on a phone screen is small
    Hard to read at distance
    2 bars at a time, large note heads, landscape only. An iPad works much better if you have one
    The app cannot see your hands
    Bad habits in fingering and posture go unnoticed
    Practice-craft lessons, finger numbers, and an occasional lesson with a teacher if you get serious
    Open questions for you
    [ ] Is it an acoustic piano or a keyboard with speakers? A keyboard's tone is cleaner and steadier in pitch, which makes detection easier.
    [ ] Does the keyboard have a USB port after all? Many models without round MIDI sockets still send MIDI over USB.
    [ ] Does your instrument have a sustain pedal? A keyboard needs a separate pedal plugged in, and the cheap on/off switches feel different from a piano pedal.
    [ ] Do you practise with headphones? Backing tracks and the audible click depend on it in microphone mode.
    [ ] Do you have an iPad? The same app would run on it with a far more readable sheet.
    [ ] Do you want your progress on more than one device? If yes, sync moves from "later" into Phase 4.
    [ ] Which pieces do you actually want to be able to play? Naming 3 to 5 gives the course a goal to build towards.
    Sources
    • Simply Piano on the App Store: courses, 5-minute workouts, touch courses, tempo control in the library
    • Simply Piano MIDI/USB support page: cable recommended for full recognition accuracy
    • Simply blog on note recognition: headphones to keep app audio out of the microphone
    • MusicRadar review: MIDI detection more robust than microphone
    • Stuff comparison of piano apps: wait mode, polyphonic misreads
    • caniuse: Web MIDI: no support in Safari on iOS
    • Basic Pitch on GitHub: polyphonic note detection, Core ML conversion available
    • Apple: Choosing a Membership: free signing expires after 7 days
    • TestFlight: builds available for up to 90 days
    These were read as search-result excerpts, not full pages. The iOS audio details and library choices come from general knowledge and are marked for verification above.
