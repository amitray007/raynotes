# Editor performance

The comparison starts at `775068a`, with the editor rework and the adaptive glass gate already
in place. The candidate is `aecde41`. Both revisions use profile builds, the same 300-note
fixture, and a 200-character edit in an approximately 2,000-word note. Web uses headless Chrome
at 1× and at 6× CPU throttling. Android uses the API 35 x86-64 emulator with two cores, 2 GiB RAM,
and software rendering.

## Measurements

Each pair is baseline → candidate. All times are in milliseconds. The four p90 columns measure
the typing scenario.

| Device | Run | Transaction p90 | Frame p90 | Build p90 | Raster p90 | First text layout | Open action |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Android | 1 | 205.7 → 130.4 | 306.2 → 210.8 | 26.4 → 5.7 | 156.0 → 116.8 | 1364.2 → 876.3 | 1759.8 → 1257.8 |
| Android | 2 | 325.0 → 86.7 | 559.5 → 132.7 | 37.9 → 3.6 | 311.1 → 71.8 | 1472.5 → 766.0 | 1876.4 → 1147.0 |
| Web 1× | 1 | 77.8 → 65.5 | 18.2 → 28.9 | 8.7 → 14.5 | 8.5 → 11.8 | 159.7 → 495.5 | 540.2 → 880.6 |
| Web 1× | 2 | 75.3 → 48.1 | 18.3 → 23.6 | 9.5 → 12.4 | 8.2 → 10.6 | 206.1 → 520.3 | 586.5 → 900.9 |
| Web 6× | 1 | 89.6 → 168.7 | 70.9 → 139.8 | 34.8 → 70.2 | 27.1 → 56.3 | 1119.5 → 1664.4 | 1541.0 → 2056.0 |
| Web 6× | 2 | 100.4 → 149.4 | 81.3 → 127.3 | 39.4 → 60.9 | 31.2 → 47.3 | 1105.1 → 1800.4 | 1492.5 → 2205.9 |

On Android, average typing transaction p90 dropped 59%, total frame p90 dropped 60%, and first
text layout took 42% less time. Typing RSS was 221–264 MiB before and 241–248 MiB after.
PSS after the editor cases was 152–174 MiB before and 148–173 MiB after. These runs used an
emulator. Physical-device input latency remains unmeasured.

The adaptive gate selected frosted chrome during typing in all four Android trials.

Both original 6× web trials took longer during typing and opening. The candidate also took
longer to reach the Folders screen, before the editor opened. The recheck reused one profile
build per revision and alternated their order.

| Device | Pair | Transaction p90 | Frame p90 | Build p90 | Raster p90 | First text layout | Open action |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Web 1× | 1 | 76.3 → 43.9 | 22.4 → 18.3 | 10.4 → 9.4 | 11.3 → 7.6 | 193.7 → 180.8 | 574.3 → 564.1 |
| Web 1× | 2 | 83.2 → 48.0 | 21.1 → 21.2 | 10.3 → 11.3 | 9.4 → 9.9 | 247.7 → 283.8 | 633.8 → 664.3 |
| Web 6× | 1 | 130.5 → 99.4 | 107.2 → 78.1 | 50.4 → 37.0 | 40.2 → 29.7 | 2074.6 → 1044.3 | 2457.2 → 1427.1 |
| Web 6× | 2 | 117.6 → 91.1 | 97.2 → 67.7 | 49.4 → 35.4 | 34.9 → 24.5 | 1308.1 → 922.5 | 1800.1 → 1305.0 |

Both 6× recheck pairs improved during typing and opening. Both revisions selected frosted chrome
while typing in those pairs. Web 1× transaction latency improved in all four candidate runs.
The 6× effect varied across passes.

The original runners timed out with All Notes below the fold. A box-local driver opens the same
fixture note through the Notes folder on both revisions. The session ends after the last editor
case. The first text layout metric ends when the first text block has a laid-out box. The open
action metric includes the runner's fixed 380 ms settling wait.

Transaction latency runs from submitting one edit transaction to Flutter's end-of-frame callback.
It excludes keyboard input dispatch and raster. Frame p90 uses Flutter's total frame span, which
includes raster. Android renders in software. Use its numbers to compare these builds on this
fixture.

The Android runner starts `adb logcat` directly so each trial ends its own capture. The first
baseline invocation mixed both trials in one log and was discarded. The corrected run reused
the verified profile APK.

The lane evidence under `build/editor-perf/` contains the JSON, raw Android logs, and
`benchmark-driver.tgz` with the comparison driver.

The menu fixes in `854b233` followed the benchmark. The tables measure opening and typing,
which precede the menu interactions in the driver.

## Changes

- A collapsed caret updates geometry in its own block. Moving the caret between blocks clears
  the previous block. Caret blink repaints its own layer. Android skips handle work on typing
  transactions while the handle is hidden.
- Opening a note still parses one document. The editor mounts the first viewport and loads
  visible photos after layout. The image decoder uses their display width on Android.
- The accessory listens to editing mode and individual control states. The top bar listens to
  editing mode and undo availability. Math suggestions inspect the active block, Find refreshes
  after a short debounce, and Overview counts on demand.
- Editor bars use a solid base with a visible edge. Editor menus paint an opaque tint
  inside their existing shape. Reduce Transparency uses the solid accessibility fill.
  The link sheet already has a solid background.
- List Style keeps editor focus while its menu is open, so the keyboard bar stays mounted.

## Android overlay evidence

The box-local QA build seeds the same fixture and selects the app's glass, frosted, and
Reduce Transparency scopes before opening the note. Captures use the light theme on the
Android emulator at 720 × 1600.

In the baseline, note text shows through Attach and Find in Glass and frosted modes.
Both surfaces have visible fills in the baseline Reduce Transparency captures.

All eight candidate overlays show a distinct surface in Glass, frosted, and Reduce Transparency.
List Style stays above the visible keyboard. Attach and Find cover the note text under their
controls.

| Revision | Glass | Frosted | Reduce Transparency |
| --- | ---: | ---: | ---: |
| Baseline | 2 | 2 | 2 |
| Candidate | 8 | 8 | 8 |

The baseline captures cover Attach and Find. Each candidate set covers Attach, List Style,
the Aa strip, Find, the selection menu, More, Note Options, and Add Link. Original PNGs are under
`build/editor-perf/screenshots/`. The `*-overlays.png` contact sheets sit in `build/editor-perf/`.

## Checks

`mise run check` passed with 115 tests. Three Worker integration tests skipped because no Worker
URL was configured. The editor regression test checks that the last block is outside the initial
mount and that typing rebuilds just the active block among the mounted paragraphs and selection
areas.
