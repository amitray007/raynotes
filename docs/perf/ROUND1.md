# Round 1 performance changes

The comparison starts from `1d40804` and uses the 300-note, 20-folder fixture from
[HOWTO](HOWTO.md). The timed sessions open the seeded database in a fresh process or page
on box `bx_b4ef9dta`. Web uses the 390 × 844 mobile viewport at DPR 2 and Chrome CPU
throttle at 1× and 6×. Android uses the two-core, 2 GiB API 35 emulator at 720 × 1600,
with SwiftShader and Vulkan disabled.

The [historical baseline](BASELINE.md) is `7272794`. It used an older Android emulator and Mesa
llvmpipe. The [pre-change round](CURRENT.md) also describes the changes to the Folders,
interactive startup, and Settings scenarios since that baseline.

## Startup path

A separate 6× Chrome trace measured 778 ms of `main.dart.js` evaluation before Dart entry
on the lane head and 804 ms on an earlier candidate. The profile script was 15,820,153 and
15,832,388 bytes, respectively. Neither run fetched a deferred JavaScript chunk before the
first frame. CanvasKit and the icon fonts loaded before Dart entry. All seven Inter files
finished at 1,285 and 1,320 ms from navigation, respectively. The Markdown import, backup,
PDF export, and user guide load on demand. Chrome First Contentful Paint arrived 2,857 ms
from Dart entry on the head and 2,631 ms on the candidate. Flutter reported its first raster
about 350 ms after that paint in both traced runs.

After binding, both platforms open Sembast and check the default folder. The fixture is already
seeded on timed runs. In the full Web profile runs, the database opened 282–312 ms from
Dart entry at 6×. Startup preferences were ready at 304–337 ms. Folders builds its outline
from folder records and counts notes from metadata. App Lock uses the persisted native
preference on its first build.

Android installs the entry channel handler at mount and reads pending entries and widget
selections after the framework frame. Shader warm-up and sync wait for the first raster timing
with a deadline. On Web, CanvasKit can hold the first timing until another frame finishes.
The deadline lets startup finish on an idle page. The Web benchmark requests another frame
when it still needs that timing. The existing frosted chrome fallback can now take effect
after six consecutive raster frames over 80 ms.

Android starts at the existing standard glass tier and can adjust as it collects frame
timings. On the same emulator, the shader-free starting tier reached the first frame at
2,536 and 3,557 ms from Dart entry. The standard tier reached it at 2,155 and 2,305 ms.

A Web experiment deferred the editor and the benchmark driver. It cut the profile entry
script from 15.8 to 12.4 MB. The 6× browser-to-frame times were 4,629 and 5,145 ms, and
Dart-to-frame times were 2,335 and 2,606 ms. Both 1× Dart-to-frame times rose, and the
slower 6× first note open rose from 808 to 857 ms. The branch keeps the
existing editor load path.

## Interaction changes

The note preview renders a bounded excerpt of stored text blocks and sizes to the text and
available screen space. It leaves 20 dp on each side and temporarily hides the bottom bar so
the last menu action stays visible. The excerpt skips media and keeps text and checklist marks.
Editor menus prepare their entries when the user presses the trigger. The editor document sits
in a separate repaint layer.

Search separates the input from the results. It waits 120 ms for typing to pause, reuses the
folded text for each unchanged note, and filters the previous matches when the query grows.
The benchmark waits for the applied query summary before it checks the result row.

The Android runner tracks the actual logcat process and reads benchmark events only from
the current launch. The Settings scroll driver waits for the return transition before it times
the fling.

At 390 × 844 CSS pixels, the Trip preview fits its three blocks and shows all menu actions.
The Groceries preview leaves space between the checklist and the card edge. The Folders and
Share captures match pixel for pixel. The other paired captures cover the note list, editor,
More, and Search. The images are in `build/bench/round1/screens/` in the lane checkout.

## Startup wall time

Times are in milliseconds. Each cell gives the two head trials → the two candidate trials
in run order. For Web startup, both builds used the same benchmark-only frame retry and
alternated head and candidate. The Android runner cycled through head, standard candidate,
and shader-free candidate on the same AVD. The table shows head and standard.

| Measure | Web 1× | Web 6× | Android |
| --- | ---: | ---: | ---: |
| Dart entry to first frame | 879.1, 666.2 → 758.8, 742.0 | 2917.5, 2661.9 → 2561.5, 2143.1 | 2820.4, 2426.4 → 2154.6, 2305.3 |
| Dart entry to interactive | 881.5, 671.8 → 768.0, 746.2 | 3255.5, 2673.8 → 2590.3, 2164.8 | 2820.8, 2427.0 → 2155.8, 3038.2 |
| Browser navigation to Flutter first frame | 1587.7, 1341.7 → 1411.8, 1496.9 | 5959.9, 5575.6 → 5525.7, 5008.0 | n/a |
| Browser navigation to interactive | 1590.1, 1347.3 → 1421.0, 1501.1 | 6297.9, 5587.5 → 5555.2, 5029.7 | n/a |
| Chrome First Contentful Paint | 1444.0, 1336.0 → 1396.0, 1456.0 | 5632.0, 5256.0 → 5348.0, 4928.0 | n/a |
| Activity launch `TotalTime` | n/a | n/a | 5280, 4362 → 4556, 4460 |

## Frame p90 in the full suites

Milliseconds per frame, head trial 1 and 2 → candidate trial 1 and 2. The Web head and
candidate each completed two full suites at each CPU rate. In these full suites, Web 6×
Dart-to-first-frame wall times were 2,130 and 2,144 ms on the head and 2,222 and 2,075 ms
on the candidate. The startup-only trials above form the alternating comparison.

| Scenario | Web 1× | Web 6× | Android |
| --- | ---: | ---: | ---: |
| First frame span | 183.2, 187.2 → 258.1, 188.5 | 689.1, 770.7 → 687.4, 693.0 | 2446.2, 2116.1 → 1859.3, 2020.4 |
| Startup to interactive | 258.0, 252.0 → 258.1, 253.3 | 689.1, 770.7 → 687.4, 693.0 | 2987.1, 2602.8 → 2396.1, 2580.2 |
| Folders → list → Folders, 5× | 23.3, 25.1 → 24.7, 37.5 | 82.1, 73.3 → 63.3, 93.8 | 1450.9, 1499.9 → 137.1, 852.8 |
| List fling | 30.6, 34.7 → 22.6, 35.1 | 27.7, 26.7 → 27.1, 34.8 | 3057.0, n/a → 90.7, 78.5 |
| List More | 67.1, 68.8 → 61.9, 52.2 | 42.2, 46.1 → 58.4, 53.9 | 1780.8, 771.1 → 756.3, 454.2 |
| Note long-press | 123.5, 139.7 → 90.0, 117.3 | 170.3, 165.1 → 123.4, 122.0 | 192.3, 144.4 → 190.7, 244.9 |
| Open long note | 132.7, 124.3 → 91.9, 86.4 | 50.3, 37.2 → 247.6, 46.5 | 230.2, 200.9 → 99.0, 91.6 |
| Type in long note | 8.0, 8.8 → 7.7, 8.4 | 35.4, 23.1 → 33.9, 26.3 | 157.8, 111.5 → 114.6, 121.9 |
| Editor More | 12.0, 9.0 → 9.1, 8.5 | 43.7, 70.5 → 86.1, 76.4 | 82.0, 85.1 → 125.3, 74.0 |
| Editor Share | 8.0, 8.7 → 8.5, 7.4 | 38.8, 38.2 → 50.1, 39.5 | 65.5, 67.2 → 82.6, 64.5 |
| Search typing | 9.2, 9.4 → 8.5, 9.2 | 28.5, 41.0 → 29.2, 30.4 | 196.8, 149.5 → 128.1, 167.4 |
| Settings Appearance | 24.0, 7.9 → 20.3, 10.9 | 25.7, 23.6 → 27.2, 31.0 | 76.1, 438.9 → 85.1, 836.3 |
| Sync Server dialog | 11.7, 8.9 → 7.1, 8.4 | 23.0, 21.8 → 33.9, 40.2 | 159.6, 245.6 → 228.3, 248.4 |
| Settings scroll | 3.4, 1.8 → 4.8, 8.1 | 8.3, 10.3 → 16.7, 18.9 | 75.2, 64.8 → 73.2, 68.7 |

Web 6× long-press p90 improved in both trials. More and Share were slower than the same-box
head and stayed below the historical upper ends of 103 and 87 ms. Search, long-note typing,
and list fling came closest to 33 ms at 6×. On Android, the clearest gains were in the Folders
round trip, List More, and opening a long note.

## Measurement limits

The historical first-frame wall time from Dart entry was 2,389–2,415 ms at Web 6× and
1,355–1,627 ms on Android. On this box the historical build reached 2,170 ms in one Web 6×
run and 2,144–2,316 ms in two Android startup-only runs. The older Android build did not
complete its full suite on this SwiftShader setup.

Both paired 6× Web runs reached the first frame sooner on the candidate. The slower
candidate trial missed the historical 6× target. The two Android candidate trials landed
inside the same-box historical range. Both exceeded the published historical range from
the older emulator and renderer.

One pre-change Android list fling reported zero frames. Its p90 is missing. The other
scenarios in that trial completed. Android Search raster p90 was 74 and 84 ms on the
candidate. Search total frame p90 remained above the historical 112–124 ms range.
Settings Appearance still had a slow second run, and the Android interactive launch and
Activity launch did not improve in both pairs. The emulator uses CPU rendering and the
results describe the emulator.

`mise run check` passed with 129 tests and three live Worker integration skips. The raw
run JSON files and release Web screenshots are under `build/bench/round1/`.

## After rebase

Rebased `a13e47d` onto overnight `71b0147`. The Web 6× column compares one
pre-rebase control and one rebased run on the same box (`bx_3mvfsxc2`). The
Android comparison uses the two earlier trials in this report and one later
trial on the new box with the same emulator settings. Times are in milliseconds,
before → after. Interaction rows show total frame p90.

| Measure | Web 6× | Android |
| --- | ---: | ---: |
| Dart entry to first frame | 4061.4 → 4607.0 | 2154.6, 2305.3 → 5866.5 |
| Dart entry to interactive | 4731.6 → 4647.9 | 2155.8, 3038.2 → 5877.0 |
| Browser navigation to first frame | 9104.1 → 9572.6 | n/a |
| Activity launch TotalTime | n/a | 4556, 4460 → 10578 |
| List More p90 | 236.9 → 110.7 | 756.3, 454.2 → 1746.2 |
| Note long-press p90 | 214.3 → 240.7 | 190.7, 244.9 → 759.7 |
| Editor More p90 | 147.1 → 130.5 | 125.3, 74.0 → 198.7 |
| Editor Share p90 | 88.1 → 84.6 | 82.6, 64.5 → 144.8 |
| Search typing p90 | 56.2 → 46.1 | 128.1, 167.4 → 300.9 |

On the same box, Web list and editor menu p90 and search p90 improved. The first
frame and long-press p90 were slower. Both Web builds ran slower on the new box
than the earlier runs above. The first two Android launches timed out in
`am start -W`. A diagnostic rerun of the same APK reported `Status: ok` and
completed all scenarios. Its Android values exceeded the earlier trials, so
the quick run leaves the previous Android gains unconfirmed.

`mise run check` passed with 147 tests and four Worker integration skips. Raw
JSON and screenshots of the editor cover, More, Share, and the long-press preview
are under `build/bench/round1/after-rebase/` in the lane checkout.
