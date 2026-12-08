# Round 2 performance

Baseline `a46d57d` and candidate `32dc4ba` use Flutter 3.50.2 in profile mode.
The [benchmark fixture](HOWTO.md) seeds 300 notes in 20 folders, including a long note
with photos. Both builds run on box `bx_q5gv7hca` with four vCPUs and 8 GiB RAM.
Android alternates baseline then candidate on one API 35 x86-64 AVD, with a fresh seed
and cold process for each of three launches per build. The emulator uses two cores, 2 GiB RAM,
720 × 1600 at 280 dpi, SwiftShader and disabled Vulkan. Flutter logs Impeller OpenGLES.
Web alternates the two builds for two fresh Chrome sessions each, at 6× CPU throttle,
390 × 844 and DPR 2. A setup process
seeds each database before timing. The Android runner accepts a launch only when
`am start -W` reports a cold start and a drawn window. The first baseline attempt
timed out before drawing. The measured batch checks wakefulness between launches.

Frame cells use the median of each run's p90. Total span includes time waiting for raster.
The last column gives the share of frames above 33 ms. Startup elapsed time includes
the first raster callback. The Web editor-open scenario waits for the document as well
as the route, so moving the document after the slide keeps that work in the measurement.

## Changes

- The editor paints its top and bottom controls with the first route frame. The store delivers
  the note during entry. Document conversion and the lazy block viewport wait for the slide
  to finish. An empty new note can still focus immediately. Locked notes check that the
  unlock session has stayed current before showing the document.
- The List More platter already uses the vector frosted surface. Its shadow used a blurred
  superellipse path. The candidate paints the shadow as a rounded box and retains the
  superellipse for the visible fill, rim and clip. The list viewport keeps its paint layer
  when the header redraws.
- The long-press preview uses rounded-box shadows and clips the vector platter once.
  Editor More and Share fade their border by changing paint alpha. Their shadow uses a
  separate rounded box.
- Search separates the input paint from its glass surround. Saving a glass tier no longer
  rebuilds the app theme and current route. On Android, the first Lightweight Liquid Glass
  widget waits for the first raster before requesting the shader.
- A saved frosted tier samples up to 600 existing frames on a later launch. After 120
  consecutive frames at or below 12 ms raster, it tries live glass once. The saved tier
  changes only if live glass passes 120 frames. A slow trial returns to frosted. The probe
  schedules zero frames while idle.

## Android

| Startup, ms | Baseline | Candidate |
| --- | ---: | ---: |
| Activity launch | 4570.0 (6391.0, 4570.0, 3909.0) | 2154.0 (2154.0, 1875.0, 2191.0) |
| Dart to first frame | 2819.1 (3389.7, 2819.1, 2282.7) | 760.3 (760.3, 628.0, 779.8) |
| Dart to interactive | 2819.5 (4115.6, 2819.5, 2283.1) | 760.9 (760.9, 628.6, 785.3) |
| Dart to framework frame | 343.7 (574.8, 343.7, 267.9) | 302.8 (306.9, 272.2, 302.8) |
| First raster | 2472.8 (2821.3, 2472.8, 2020.7) | 447.8 (454.2, 355.3, 447.8) |

| Scenario | Total p90, ms | Build p90, ms | Raster p90, ms | Over 33 ms, % |
| --- | ---: | ---: | ---: | ---: |
| cold_start_first_frame | 2478.3 → 447.9 | 0.0 → 0.0 | 2472.8 → 447.8 | 100.0 → 100.0 |
| cold_start_interactive | 3031.2 → 521.8 | 23.8 → 15.9 | 2472.8 → 447.8 | 100.0 → 100.0 |
| folders_list_push_pop | 707.1 → 755.3 | 7.7 → 5.8 | 113.6 → 349.6 | 99.1 → 98.9 |
| note_list_fling | 70.6 → 84.1 | 7.1 → 5.9 | 40.3 → 43.0 | 100.0 → 100.0 |
| note_list_more | 481.7 → 424.1 | 1.8 → 4.1 | 429.5 → 387.4 | 90.9 → 95.0 |
| note_context_menu | 198.6 → 186.0 | 6.8 → 4.9 | 74.8 → 65.3 | 89.7 → 90.3 |
| open_long_note | 91.1 → 74.4 | 4.2 → 2.4 | 45.5 → 45.0 | 92.3 → 85.7 |
| type_long_note | 104.6 → 111.5 | 4.5 → 5.9 | 59.6 → 63.6 | 98.5 → 98.5 |
| editor_more | 82.1 → 89.7 | 6.3 → 5.0 | 40.7 → 47.8 | 95.8 → 88.5 |
| editor_share | 57.8 → 65.0 | 2.9 → 3.5 | 36.3 → 35.6 | 78.8 → 80.0 |
| search_typing | 122.2 → 137.2 | 5.8 → 5.9 | 74.9 → 65.1 | 100.0 → 100.0 |
| settings_popup | 74.0 → 84.3 | 3.2 → 2.9 | 47.8 → 47.7 | 90.0 → 95.0 |
| glass_dialog | 145.9 → 196.2 | 12.3 → 8.0 | 67.6 → 91.0 | 100.0 → 100.0 |
| settings_scroll | 61.6 → 77.2 | 3.5 → 2.2 | 39.9 → 40.1 | 75.0 → 88.5 |

Candidate Dart startup lands at 628–780 ms across the three launches. The first
raster falls from 2473 to 448 ms at the median. Host CPU pressure before each
trial ranged from 12.8% to 45.0% over the preceding 10 seconds. Every timed
launch reports `COLD`.

List More raster p90 is 468, 429 and 347 ms on baseline and 387, 414 and 41 ms on
candidate. The third candidate run still has a 544 ms raster maximum and a 381 ms
total p90. List More remains slower than Editor More. Both call the vendor menu
at its default 250-point width. List More has fewer rows. On the frosted tier it
paints a gradient and superellipse clip without sampling the backdrop. Editor
More uses an opaque fill, a rounded content clip and a single 16-point shadow.

Android long-press improves at the median and stays above the 135.8 ms target
from [STARTUP2](STARTUP2.md#interaction-timings). Editor More stays above its
81.0 ms target. Editor Share reaches 65.0 ms against that report's interleaved
65.7 ms target. Both editor menus are slower than the matched round 2 baseline.

Search raster p90 falls in all three pairs, while total p90 rises in two.
The search target remains open, as does broad interaction jank. Across candidate
scenarios, 80–100% of frames exceed 33 ms at the median. Folder navigation, list
fling, typing in the editor and two Settings scenarios also have higher total p90.
The emulator numbers compare builds on this box and cannot establish handset speed.

The Android note-open window drops from 91 to 74 ms at frame p90. Its elapsed
time rises from 0.48 to 1.01 s at the median because the document is now mounted
after the slide. This window includes the same 380 ms pause in both builds.

## Web at 6×

| Startup, ms | Baseline | Candidate |
| --- | ---: | ---: |
| Navigation to first frame | 9985.2 (12987.8, 6982.7) | 9536.9 (9073.2, 10000.7) |
| Navigation to interactive | 10830.3 (14173.3, 7487.3) | 9561.9 (9101.7, 10022.1) |
| Dart to first frame | 5164.9 (7039.3, 3290.6) | 4849.3 (4086.0, 5612.6) |
| Dart to interactive | 6009.7 (8224.8, 3794.6) | 4874.2 (4114.4, 5634.0) |
| Dart to framework frame | 4937.0 (7079.4, 2794.6) | 3933.3 (3340.1, 4526.5) |
| First raster | 1374.0 (1827.9, 920.1) | 1071.5 (1025.9, 1117.0) |

| Scenario | Total p90, ms | Build p90, ms | Raster p90, ms | Over 33 ms, % |
| --- | ---: | ---: | ---: | ---: |
| cold_start_first_frame | 1644.5 → 1341.3 | 206.7 → 218.9 | 1374.0 → 1071.5 | 100.0 → 100.0 |
| cold_start_interactive | 1644.5 → 1341.3 | 749.3 → 813.5 | 1374.0 → 1071.5 | 100.0 → 100.0 |
| folders_list_push_pop | 678.5 → 361.1 | 605.2 → 314.4 | 111.9 → 62.1 | 100.0 → 100.0 |
| note_list_fling | 166.6 → 163.7 | 126.2 → 131.1 | 35.5 → 33.6 | 100.0 → 96.9 |
| note_list_more | 276.7 → 230.4 | 238.1 → 178.9 | 41.3 → 45.2 | 100.0 → 100.0 |
| note_context_menu | 426.9 → 389.9 | 285.5 → 205.5 | 185.5 → 219.5 | 100.0 → 95.5 |
| open_long_note | 713.2 → 687.3 | 625.2 → 616.5 | 48.1 → 46.6 | 100.0 → 100.0 |
| type_long_note | 153.7 → 102.5 | 72.1 → 47.7 | 59.8 → 40.0 | 100.0 → 99.5 |
| editor_more | 496.2 → 180.8 | 407.6 → 128.0 | 72.1 → 34.3 | 94.4 → 81.2 |
| editor_share | 341.2 → 116.7 | 266.8 → 88.6 | 74.5 → 27.8 | 100.0 → 84.6 |
| search_typing | 135.8 → 100.0 | 91.0 → 64.5 | 35.1 → 24.1 | 70.5 → 74.4 |
| settings_popup | 250.9 → 183.0 | 165.0 → 118.2 | 35.8 → 18.1 | 91.7 → 85.2 |
| glass_dialog | 176.8 → 132.1 | 114.8 → 88.0 | 35.9 → 27.1 | 81.6 → 59.7 |
| settings_scroll | 58.5 → 45.1 | 35.5 → 24.4 | 20.8 → 15.2 | 83.2 → 54.1 |

The full note-open window takes 1.31 s and 1.46 s on baseline, and 1.48 s and 1.37 s
on candidate. It includes the document mount and a 380 ms pause. Frame p90 falls
26 ms at the median. Every captured frame exceeds 33 ms in both builds.

List More total p90 falls in both Web trials. Its raster p90 falls in the first
trial and rises in the second. Both More and Share improve in both editor trials.
Search total p90 falls in the first trial and rises in the second.

## Profiles

The separate Android baseline trace contains 91,690 Dart and engine events. It shows
three places where work backed up. Timings from nested events overlap.

| Work | Baseline evidence | Candidate change |
| --- | --- | --- |
| Shader compilation | `PendingProgram::Compile` uses 9.87 s across the suite, with a 3.38 s maximum. First raster takes 2.02–2.82 s in the timed Android batch. | Requests the first lightweight shader after the first Android raster. |
| Menu render passes | `RenderPassGLES::EncodeCommandsInReactor` totals 1020 ms across 33 calls for List More, versus 219 ms across 35 calls for Editor More. Long-press totals 564 ms across 57 calls. | Paints rounded-box shadows, clips the frosted context menu once, draws the editor menu border with paint alpha and isolates the list viewport. |
| Editor document and input build | The Web note-open window has 625 ms build p90 at the baseline median. Android Search has 153 ms of `BUILD` for 32 frames, alongside 1494 ms of `GPURasterizer::Draw`. | Moves document work out of the slide, isolates search input painting, and skips the theme rebuild when only the glass tier changes. |

The Android trace counts 12 `Canvas::saveLayer` calls in List More and 18 in
Editor More. It assigns the slow work to render passes. It gives no timings for
individual clip, blur or shadow operations inside those passes.

A focused Web trace through note opening records four animation callbacks in
the baseline window. The longest callback takes 841 ms at 6×. JavaScript stack
samples include widget mount and build work.

A separate Android pair swapped List More to the same solid fill path as Editor
More. Its raster p90 fell from 468 to 46 ms, while its maximum fell from 473 to
403 ms. Total p90 fell from 497 to 408 ms. The single pair shows a lower percentile
and a remaining long frame. The measured candidate retains the frosted platter.

## Verification

`mise run check` passed in the candidate checkout with 148 tests passed and four
Worker tests skipped by their environment guard. The locked-note test passed.

| Behavior | Baseline | Candidate |
| --- | --- | --- |
| Editor entrance | Share, More and Compose arrived with the editor | A widget probe found all three mounted at 100 ms during the slide |
| Document mount | Starts as soon as the cached note arrives | The same probe found the document after the slide completed |
| Saved frosted tier launches again | Stops sampling with the stored tier | A synthetic timing probe restored live glass after a fast streak and a passing trial |
| Live trial runs slowly | Saved frosted tier cannot start a trial | A synthetic timing probe returned to frosted and kept the saved decision |

The light and dark Web captures match in layout, color and content. The folders,
list, List More, long-press, editor, Editor More, Share and search states are in
`build/bench/round2/screens-light.jpg` and `screens-dark.jpg`. In each pair, at most
0.14% of pixels differ by more than five RGB values on a 0–255 scale. Differences
at that threshold come from demo timestamps and the blinking search caret.

The 6× motion capture (`screens-motion.jpg`) shows Share, More and Compose on
the sliding route before any document blocks. It also shows the empty document
area between the slide and the first document frame. The capture samples rendered
frames and the widget probe checks the order within the route animation.

The comparison uses the fixed lane base. Later integration commits change draft
recovery and the editor toolbar in the same file. The merged editor needs the
entrance probe and locked-note regression tests run together.

## After rebase

The lane was rebased onto `overnight` at `fe42e9b`. The measured revision is
`9de1709`. The editor keeps the version checks, lock checks and draft recovery.
Existing notes paint their controls during the slide and mount the document
after its final frame. Widget tests exercise concurrent sync during the slide
and during key loading, a quick pop with auto-save off, and recovery of a pending
locked draft as a sealed copy. `mise run check` passed with 159 tests. Four
Worker tests skipped because `RAYNOTES_SYNC_URL` was unset.

The reruns use the same prepared image and profile fixture on a fresh box.
The earlier candidate ran on a different box. Each cell gives the median
followed by the individual trials in milliseconds.

| Android | Before rebase | After rebase |
| --- | ---: | ---: |
| Activity launch | 2154.0 (2154.0, 1875.0, 2191.0) | 4309.0 (5529.0, 4309.0, 4127.0) |
| Dart to first frame | 760.3 (760.3, 628.0, 779.8) | 1457.0 (1690.7, 1457.0, 1419.2) |
| Dart to interactive | 760.9 (760.9, 628.6, 785.3) | 1486.3 (1691.4, 1486.3, 1420.0) |
| Dart entry to database open | 251.6 (260.0, 233.4, 251.6) | 516.5 (670.5, 516.5, 453.0) |
| Note-open window | 1005.6 (1005.6, 994.2, 1049.4) | 1108.5 (1070.0, 1132.6, 1108.5) |
| Note-open frame p90 | 74.4 (67.0, 74.4, 88.7) | 119.9 (354.7, 119.9, 106.2) |

Android startup and note opening took longer in all three trials. The time to
open the database roughly doubled at the median. CPU pressure before the trials
ranged from 18.6% to 49.8% over the preceding 10 seconds. This comparison leaves
the cause of the slowdown unresolved.

The first Android batch contained a repeated scenario sequence and failed
validation. The retry used the same APK and benchmark settings with the guest
screen kept awake and raw logs retained. All three activity launches reported
`COLD` and all three scenario sequences passed validation.

| Web at 6× | Before rebase | After rebase |
| --- | ---: | ---: |
| Navigation to first frame | 9536.9 (9073.2, 10000.7) | 9662.0 (8770.4, 10553.5) |
| Navigation to interactive | 9561.9 (9101.7, 10022.1) | 9907.9 (9237.3, 10578.4) |
| Dart to first frame | 4849.3 (4086.0, 5612.6) | 4661.0 (3980.6, 5341.4) |
| Note-open window | 1426.5 (1479.5, 1373.4) | 1493.9 (1507.4, 1480.3) |
| Note-open frame p90 | 687.3 (716.9, 657.7) | 249.4 (362.5, 136.2) |

The full Web note-open window takes about 67 ms longer at the median. Frame p90
falls in both trials. That window ends after the document mounts and includes
the same 380 ms pause.

The Web demo captures are `build/bench/round2/after-rebase/normal-note.png`
and `build/bench/round2/after-rebase/locked-note.png`. The normal note shows the
checklist. After Lock Now, the locked note shows View Note and hides its contents.
