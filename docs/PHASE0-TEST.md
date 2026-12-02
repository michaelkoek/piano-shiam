# Phase 0: run it on your iPhone and test at the piano

## 1. Install from Xcode

1. On the Mac: `cd simple-piano && xcodegen generate && open PianoTrainer.xcodeproj`
2. On the iPhone: Settings › Privacy & Security › **Developer Mode** › On (the phone restarts). This only appears after the phone has been connected to Xcode once.
3. Connect the iPhone by cable and unlock it. Trust the computer if asked.
4. In Xcode: select the **PianoTrainer** target › *Signing & Capabilities*.
   - Tick *Automatically manage signing*.
   - *Team*: choose your Apple ID. If it isn't listed: Xcode › Settings › Accounts › + › Apple ID.
   - *Bundle Identifier*: change `com.example.pianotrainer` to something unique, such as `com.<yourname>.pianotrainer`.
5. At the top of the window, choose your iPhone as the run destination, then press **⌘R**.
6. The first time with a free account, the phone refuses to open the app. Go to Settings › General › VPN & Device Management › your Apple ID › **Trust**, then run again.
7. Free account: the app stops opening after 7 days. Run ⌘R again to reinstall.

## 2. Set up

- Put the phone on the music stand in landscape, with the microphone end (bottom edge) toward the strings or speaker.
- Quiet room. No headphones for this test.
- Open the app › **Start** › allow the microphone.

## 3. Checklist

### Calibration
- [ ] Calibration › Start. Stay quiet for 3 s, play A4 and let it ring, then play middle C and let it ring. Then play any note on each of 8 flashes.
- [ ] Write down: noise ____ dBFS, tuning ____ cents, latency ____ ms, beats matched __/8.

### Live check (2 minutes)
- [ ] Live detector: play a few notes low, middle and high. The big name follows, and the cents needle sits near 0.
- [ ] Hit one key 4 times quickly. The event list shows 4 entries.

### Test protocol (about 15 minutes)
- [ ] Test protocol › Start. Play what it shows, one key at a time, medium loud. It advances by itself.
- [ ] **Singles:** every white key C2–C6, 3 passes (87 notes). Target: **≥ 95% correct** and **median delay < 120 ms**.
- [ ] **Pedal:** hold the sustain pedal for the 10 stepwise notes. Record only; no target.
- [ ] **Chords:** 10 two-note and 10 three-note chords, all keys together. Record the hit rate and delay for both methods; no target yet.
- [ ] If you misplay, tap *Back one step* and continue.

### Report
- [ ] Results: write down or screenshot the numbers.
- [ ] Results › Prepare CSV › Share › AirDrop to the Mac (or save to Files).
- [ ] Optional but very useful: copy the clips folder. Files app › On My iPhone › Piano Trainer › Phase0 › current › clips, or Finder › iPhone › Files › Piano Trainer. These become test fixtures.

Send me the CSV (or the numbers) and say:
- acoustic piano or keyboard, and which model
- your iPhone model
- anything that felt wrong, such as notes not heard, wrong names, or a slow response

I will write the measured numbers into SPEC.md, as Phase 0 requires, and adjust the Phase 1 plan to them.

## What the numbers decide (from SPEC)

| Result | Decides |
|--------|---------|
| Singles hit rate per key (CSV `singlesPerNote`) | The scored note range for v1 (C2–C7 is the plan) |
| Chord hit rates, verifier vs Basic Pitch | Whether block chords get any verdict at all, and which method |
| Median delays | The default Perfect/Good/Late hit windows |
