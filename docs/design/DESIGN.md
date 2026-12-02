# Design: Recital Stand (Nocturne style)

Chosen by the owner on 2026-12-02 (DECISIONS D18). The reference mockup is `recital-stand.html` in this folder: light and dark play screen, Home, tokens, the shape grammar, and SwiftUI notes. Earlier rounds are in `round-1/` to `round-3/`.

## Principles

1. **The phone belongs to the piano.** Ivory paper, warm ink, a walnut keybed and a brown felt strip above the keys. The look is a printed score, not a game.
2. **Colour carries meaning only.** Chrome on the play screen is ink and neutrals. Saturated colour means a **hand** (blue = right, purple = left) before a note is judged, or a **verdict** after it. Brass (the reward colour) appears only on Home and Results.
3. **Never colour alone.** The left hand always has a 45° hatch. Every verdict has its own glyph: Perfect ✓ on a filled disc, Good ✓ on a ring, Late/early an arrow pointing the direction, Wrong ✕ on the key actually played, Not heard a dash on grey.
4. **One grammar: now, next, later.** It applies the same way on the staff finger row, in the falling lane and on the keys:
   - **Now:** filled (hand colour, hatched for the left hand) with a white finger disc.
   - **Next:** a 3 pt outline in the hand colour, a 16% tint and a ring finger disc.
   - **Later:** a plain ink2 numeral in the finger row only. Nothing in the lane.
5. **A judged note shows its verdict in every band:** note head, finger-row chip, lane bar and key. This includes a single note inside a half-played chord in Wait mode, so exactly the notes still to play stay lit.
6. **Readable at 60–80 cm** on a music stand: 18 pt discs, 34 pt control capsules in 44 pt hit areas, text at least 4.5:1 contrast, about 2 bars visible.

## Layout of the play screen (874 × 402 pt, landscape)

| Band | Height | Content |
|------|-------:|---------|
| Controls | 44 | back · title + mode/bar · tempo · L/Both/R · Loop · Count · Hints · mic meter (level + heard note ± cents) · pause |
| Staff | 168 | RH finger row · grand staff (10 pt staff space), clef column pinned to 124 pt with a fade · LH finger row · `Ped.` lane. Playhead fixed at ⅓ width. Bar numbers 11 pt italic serif at the top-left of each barline. |
| Falling lane | 72 | now/next bars aligned to the keys, with finger numbers. Status chips (Waiting for…, Pedal change in n beats) sit in empty space at the far left or right, never over active columns. |
| Felt | 5 | brown felt strip |
| Keys | 95 | 2–3 octaves scrolled to the section, C labels on plain ivory |
| Lip | 18 | walnut, holds the home indicator |

Safe areas: keep the Dynamic Island side and the home indicator clear. Walnut "cheeks" fill the corners.

## Tokens (light / dark)

| Group | Token | Light | Dark |
|---|---|---|---|
| Neutral | paper | #F7F2E8 | #15120F |
| | sheet | #FDFAF3 | #1B1713 |
| | fall (lane) | #F0E9DC | #110E0C |
| | card | #FFFDF8 | #241E19 |
| | chip | #EDE6D9 | #2A231D |
| | ink | #1E1A17 | #F2EADC |
| | ink2 | #5E544B | #B9AC9B |
| | ink3 | #978B7F | #7A6E62 |
| | line | #E2D9C9 | #362E27 |
| | staff | #26201B | #D8CDBC |
| Wood | walnut | #2E2119 | #0F0B09 |
| | walnut2 | #3D2C21 | #1B140F |
| | felt | #4A2A22 | #3A211B |
| Keys | keyW (ivory) | #FFFDF7 | #E8DECD |
| | keyEdge | #D3C8B7 | #A99D8C |
| | keyB / keyB2 | #1B1613 / #3B322C | #0B0908 / #2A231E |
| | keyLabel (≥ 4.5:1 on keyW) | #6E6257 | #675B50 |
| Hands | rh | #2F6BEA | #6E9BFF |
| | rhSoft | #E2EAFD | #1D2944 |
| | rhKey (on ivory) | #2F6BEA | #4A7BF0 |
| | lh (+ 45° hatch) | #8A43D6 | #B98AF5 |
| | lhSoft | #EFE4FB | #2C2140 |
| | lhKey (on ivory) | #8A43D6 | #9B5BE6 |
| Verdicts | perfect | #1E9E4A | #3DD47F |
| | good / goodInk | #7CB83A / #3F7D16 | #B6E36A / #B6E36A |
| | late (+ arrow) | #E39A00 | #FFC23A |
| | wrong (+ ✕) | #D7372B | #FF5B4C |
| | miss (not heard) | #8F857C | #8A7F75 |
| Reward | brass / brassHi (Home, Results only) | #A8742F / #C99549 | #D9A55B / #E8BC78 |
| Shadow | shadow | rgba(60,40,20,.13) | rgba(0,0,0,.45) |

Keys stay ivory in dark mode (dimmed to #E8DECD); use the `*Key` hand tokens on them.

## Home tiles

Home is the walnut workout card (428 pt) plus a 308 pt column of three tiles: **streak**, **level & badges**, **last run**. They must fit the 312 pt between the header and the home indicator.

- Every tile: `card` fill, 1 pt `line` border, 20 pt radius, 13 × 16 pt padding, `shadow`. Label row is 11 pt caps in ink2 on the left, value in SF Rounded on the right.
- **Level & badges:** `Level n · Badges x of 9` + XP value, a 6 pt ink XP bar, then a row of up to four 28 pt medals (newest first) and one "Next" line. Earned is a brass disc with an ink glyph, next is a dashed brass ring, locked is a `chip` disc. Tap opens the badge list.
- Brass is the only colour on Home tiles besides the last-run heat strip (verdict colours).

## Type

- **Titles and score text:** New York (serif): song titles, Home headline (with an italic accent word), bar numbers and `Ped.` in italic.
- **UI:** SF Pro. Numbers in SF Pro Rounded with monospaced digits (tempo, cents, XP, stats).
- **Sizes and spacing:** the full scale is in the mockup's tokens section. Control labels are 17 pt semibold, finger numerals 12 pt, and the heard note in the mic meter is 16 pt.

## Build notes (SwiftUI)

- Colours go in an Asset Catalog with light and dark variants, using the token names above.
- Staff, lane and keys are each drawn in a `Canvas` inside `TimelineView(.animation)`, driven by the transport clock.
- Most state is styled by one shared `noteStyle(state, hand)`, which returns the head, finger chip, lane bar and key styling together. The waiting chip is the exception.
- The hatch is an `ImagePaint` or a tiled shading, the same on keys, lane bars and LH chips.
- Respect Reduce Motion (no pulsing playhead) and Increase Contrast (thicker outlines).
- Control capsules are `Capsule().frame(height: 34)` with a 44 pt `contentShape`.

## Open

- The app's name: the mockup says "Simple Piano", the build says "Piano Trainer". The owner decides.
- Resolved: SPEC.md said Wait mode shows notes "grey until played", which clashed with grey = Not heard. SPEC.md now says hand colour until played.
