# Startup and list performance

Baseline `0e6cd79ba0c46ba1007695a41eca4f0006032fd5` is the `overnight` revision
from the start of this lane. Measurements use Flutter 3.50.2 profile builds on
the same Linux box, one runner at a time.

## Changes

- Startup opens the database and creates the default folder before mounting
  Folders. Demo seeding, shader warm-up and the first sync start after the first
  rasterized frame. Shader loading and the sample draw get separate idle turns.
  App Lock checks its preference before exposing notes. The note locker
  registers its lifecycle observer on startup and derives keys on demand.
  Flutter loads the bundled Inter fonts for the first layout. Package
  information loads in About.
- Folders reads note metadata for counts, omits duplicate snapshots, and builds
  the outline in groups of four roots. Android uses the grouped page background
  in the launch and activity windows.
- Note lists filter stored rows before creating note models, reuse date
  formatters, retain up to 32 row widgets, and lay out 120 dp beyond the
  viewport. The list already used lazy 80 dp rows, repaint boundaries and
  display-size thumbnail decoding. The Android decoded image cache now caps
  offscreen images at 32 MiB on all Android devices.

## Method

`tool/bench/web.mjs` runs two trials on fresh Chrome pages at each CPU rate.
`tool/bench/android.sh` runs two cold process launches on Android 35, x86_64,
with two cores and 2 GiB RAM. Emulator 36.5.11 uses Mesa llvmpipe to render
OpenGL ES on the CPU. The fixture database is populated in a setup launch for
each trial. Browser navigation and Android activity timings include work
before Dart entry. Flutter frame p90 measures total span.

Both checkouts used the same temporary harness adjustments. The fixture keeps
300 notes in the original 20 folders and adds 30 empty folders. Startup waits
for the populated Notes folder row. The harness scrolls All Notes into view
before the timed route push/pop, and Folders scroll starts at the top. Search
and Settings actions were dropped after their control labels changed. The first
Android attempt reached the typing test but missed the harness's fixed save
deadline. Both sides allow up to 10 extra seconds for the same saved-text check.
The first candidate run entered with the display asleep. Android also
recreated the activity mid-trial on both builds during separate runs. The
reported pair holds the display awake, uses airplane mode and runs the suite
once without recording results to settle the emulator. Each reported trial
requires a cold activity launch and a single Dart startup.

## Web results

Chrome 151, mobile viewport 390 × 844 CSS px, DPR 2. Each cell is the median
and [min–max] of the two trials. All times are milliseconds.

| Startup | Before | After |
| --- | ---: | ---: |
| 1× navigation to Dart | 1195.4 [1154.0–1236.9] | 1190.8 [1149.4–1232.1] |
| 1× navigation to first frame | 2775.4 [2729.1–2821.8] | 2509.7 [2422.8–2596.5] |
| 1× navigation to interactive | 2781.5 [2735.0–2828.1] | 2516.6 [2432.1–2601.1] |
| 1× Dart to first frame | 1579.9 [1492.2–1667.7] | 1319.0 [1273.6–1364.4] |
| 1× Dart to interactive | 1586.1 [1498.2–1674.0] | 1326.0 [1282.9–1369.0] |
| 6× navigation to Dart | 5577.3 [4716.7–6437.9] | 5239.6 [5233.9–5245.2] |
| 6× navigation to first frame | 10600.7 [9068.8–12132.5] | 10061.8 [10030.0–10093.5] |
| 6× navigation to interactive | 12100.6 [10093.8–14107.4] | 10659.0 [10570.3–10747.7] |
| 6× Dart to first frame | 5024.2 [4352.9–5695.6] | 4822.9 [4797.7–4848.2] |
| 6× Dart to interactive | 6523.6 [5377.9–7669.4] | 5419.9 [5337.9–5501.9] |

| Frame total span | Before | After |
| --- | ---: | ---: |
| 1× push/pop p90, five round trips | 69.8 [51.6–88.0] | 64.8 [53.5–76.1] |
| 1× note fling p90 | 32.0 [23.9–40.2] | 23.5 [17.8–29.2] |
| 1× Folders scroll p90 | 13.6 [12.3–14.9] | 16.9 [14.8–18.9] |
| 1× Folders scroll max | 38.4 [38.2–38.6] | 25.4 [20.0–30.7] |
| 6× push/pop p90, five round trips | 346.8 [218.2–475.3] | 291.9 [288.9–294.8] |
| 6× note fling p90 | 99.0 [64.7–133.3] | 83.6 [70.7–96.5] |
| 6× Folders scroll p90 | 53.6 [47.1–60.1] | 69.0 [64.4–73.6] |
| 6× Folders scroll max | 206.2 [172.8–239.6] | 76.4 [69.0–83.8] |

The 6× navigation-to-interactive median dropped 12%. The baseline range is
wide, and includes both candidate runs. The 1× first-frame and interactive
ranges are separate. These absolute launch times are specific to this box and
Chrome build.

At 6×, push/pop build p90 fell from 299.5 to 230.5 ms. Note fling build p90
fell from 75.2 to 59.9 ms, and the share of note fling frames above 33 ms
fell from 94.9% to 78.1%. Both interactions still miss the frame budget.

Folders scroll p90 rose at both rates. At 6×, build p90 rose from 25.9 to
52.2 ms and raster p90 fell from 17.3 to 15.2 ms. The smaller groups spread
row builds across more frames. The share of frames above 33 ms fell from
46.0% to 39.2% at 6× and from 7.7% to 0% at 1×. The longest frame fell in
all four matched trials.

## Android results

Android 35 emulator at 720 × 1600, 280 dpi. Times are milliseconds. Each
cell reports the median and [min–max] across two cold process launches.

| Measurement | Before | After |
| --- | ---: | ---: |
| Activity TotalTime | 6596.5 [5849.0–7344.0] | 5603.5 [4984.0–6223.0] |
| Activity WaitTime | 6796.5 [6064.0–7529.0] | 5850.0 [5312.0–6388.0] |
| Dart to first frame | 2034.4 [1915.5–2153.2] | 2085.3 [1906.8–2263.8] |
| Dart to interactive | 2888.0 [2599.6–3176.5] | 2488.8 [1908.1–3069.5] |
| push/pop (5 round trips) p90 | 1152.6 [1140.3–1164.9] | 1422.7 [1390.1–1455.3] |
| note fling p90 | 97.5 [92.8–102.1] | 112.2 [111.9–112.5] |
| Folders scroll (50 folders) p90 | 100.1 [95.7–104.4] | 105.5 [98.2–112.7] |

Activity launch took 15% less time and the Dart-to-interactive median fell
14%. The Dart-to-first-frame median rose 50.9 ms with overlapping ranges.
Median first-frame raster time rose from 793.1 to 818.0 ms.

Push/pop build p90 fell from 29.8 to 27.2 ms. Raster p90 rose from 652.9
to 777.1 ms. All five round trips took 11.00 s before and 12.17 s
after. Note-fling build p90 rose from 5.5 to 7.2 ms, and raster p90 rose
from 49.1 to 60.3 ms. Raster still dominates both scenarios on this
software renderer. The aggregate data cannot identify the layers responsible
for the increase. Folders scroll p90 rose 5.4 ms with overlapping trial
ranges and little change in build or raster p90. The median of the slowest
Folders frame rose from 108.9 to 141.3 ms. All Android fling and Folders
scroll frames took longer than 33 ms.

Process memory in MiB. RSS includes shared resident pages. PSS apportions
those shared pages across processes.

| Measurement | Before | After |
| --- | ---: | ---: |
| RSS at interactive | 238.2 [237.4–239.0] | 230.4 [229.4–231.4] |
| RSS after push/pop | 250.6 [249.4–251.9] | 246.8 [243.6–250.1] |
| RSS after note fling | 251.7 [250.9–252.6] | 247.9 [244.4–251.4] |
| RSS after opening note | 257.0 [256.3–257.8] | 254.0 [251.8–256.3] |
| RSS after typing | 264.1 [264.0–264.2] | 264.0 [262.7–265.2] |
| RSS after Folders scroll | 269.5 [269.4–269.6] | 266.3 [265.6–267.1] |
| Final PSS | 173.0 [171.2–174.8] | 172.7 [171.9–173.5] |

Startup RSS fell by 7.8 MiB, with both candidate runs below both baseline
runs. The typing and final PSS ranges overlap. At the end of the suite,
median native-heap PSS was 42.3 MiB before and 43.8 MiB after. Median
private-other PSS fell from 74.4 to 72.2 MiB. The fixture uses three
distinct photos, so the result does not show what the 32 MiB cap saves in
a photo-heavy library.

## Verification

- `mise run check` passed on the candidate. The analyzer reported no issues,
  107 tests passed, and the three live Worker tests skipped without a Worker
  URL.
- Chrome demo screenshots match pixel for pixel at 390 × 844 and DPR 2.
  The captures show Folders and the populated Notes list in light and dark
  mode after the same navigation. The comparison sheets are in
  `build/startup-evidence/screenshots-live/`. Raw runner output and the
  temporary harness scripts are in `build/startup-evidence/`.
