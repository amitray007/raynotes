# Startup after the round 1 integrations

## Method

All builds and runs used one Linux box, `bx_wyad34h8` (4 AMD EPYC vCPUs, 8 GiB RAM).
Flutter 3.50.2 built each revision in profile mode. Builds finished before measurement started.
Each Android trial used the existing `tool/bench/android.sh` fixture and a fresh process on
the same API 35 x86-64 AVD. The guest reported two cores and 2,019,400 KiB usable RAM.
Emulator 37.3.10.0 used SwiftShader, disabled Vulkan, and ran at 720 × 1600 with 280 dpi.
The device stayed awake and unlocked during timed launches. The first launch on each
revision was discarded. A fresh seed launch prepared the 300-note database for each trial.

The Web runner used Chrome 151.0.7922.108, a 390 × 844 mobile viewport at DPR 2, and two
fresh sessions per revision at 6× CPU throttle. Android and Web stopped after the startup
scenarios on the first three revisions. The last two revisions and the fix ran the
interaction suite. The runner saved Android launch output and logcat for diagnosis.
The Web runner also recorded Chrome's first contentful paint. `9b79d35` and later
can request another frame on Web while CanvasKit buffers the timing callback.
The first-frame clock includes any delay in delivering that callback. The host's
10-second CPU pressure reading varied from 0.2% to 29.0% before the batches.

## Startup by revision

Times are in milliseconds. Each cell shows the median followed by every measured trial
in run order. Android Activity time includes process and engine startup. Web navigation
also includes work before Dart runs. All historical Activity launches reported `COLD`.

| Revision | Android Activity | Android Dart to frame | Web 6× Dart to frame | Web 6× navigation to frame |
| --- | ---: | ---: | ---: | ---: |
| `1d40804` | 3478 (3478, 3945, 3448) | 2058.0 (2166.3, 2058.0, 1956.9) | 2109.3 (2180.7, 2037.9) | 4713.5 (5016.1, 4410.8) |
| `b250a47` | 3518 (3494, 3518, 3776) | 1974.6 (1960.9, 1974.6, 2065.6) | 2128.6 (2045.3, 2212.0) | 4569.5 (4480.1, 4658.9) |
| `26f353b` | 3532 (3561, 3532, 3192) | 1886.7 (1992.8, 1886.7, 1869.1) | 1891.1 (1831.4, 1950.8) | 4350.1 (4205.0, 4495.3) |
| `71b0147` | 3669 (3760, 3669, 3597) | 2017.9 (2168.6, 2017.9, 2002.9) | 2417.7 (2595.2, 2240.1) | 5247.2 (5396.4, 5098.0) |
| `9b79d35` | 4157 (4157, 4788, 3745) | 2289.4 (2289.4, 2967.4, 2161.0) | 3559.4 (2964.5, 4154.3) | 6378.8 (5833.0, 6924.5) |
| `ce2fd86` | 3971 (4310, 3971, 3619) | 2240.2 (2303.9, 2240.2, 2084.2) | 3296.8 (3034.1, 3559.5) | 6947.0 (6491.3, 7402.7) |
| `2c04636` | 3877 (3773, 3877, 3939) | 2083.5 (2083.5, 2101.5, 1967.3) | 2725.1 (2780.7, 2669.6) | 5800.0 (5793.4, 5806.7) |

The 10.58 s Activity and 5.87 s Dart times from [round 1](ROUND1.md#after-rebase)
did not recur. The first three revisions clustered around 3.5 s per Activity launch.
They span `d6534ff`, which added password sync and stale attachment cleanup.
`71b0147` also includes `48b9662`, which added backups, onboarding, and editor options.
The slower `9b79d35` group includes `b65516d`, which changed preferences, the preview,
editor menus, and search. Opening the seeded Android
database took 184–209 ms, reading startup preferences took 0.8–1.6 ms, and the first
raster took 1.94–2.72 s. `1d40804` rasterized in 1.73–1.92 s. On Web, the same
preferences read took 19–20 ms. The first framework frame ended 2.58–3.67 s from
Dart entry, and browser paint came about 160–235 ms later.

The fixture disables Welcome and automatic backups. It still runs native attachment
cleanup and uses the same first route, display settings, and App Lock initialization as
the regular app. These measurements therefore isolate the first route and startup path.

## Interleaved startup control

A second pass rotated `1d40804`, `9b79d35`, and `ce2fd86` between timed launches
on one running emulator, with a seed launch before each trial. Web ran in forward
and reverse build order, with a fresh browser session for each trial. The Android
Activity and Web Dart-to-frame rankings changed between batches. The startup fix met both Android
baseline medians and both Web baseline medians in the interleaved pass.

| Revision | Android Activity | Android Dart to frame | Web 6× Dart to frame | Web 6× navigation to frame |
| --- | ---: | ---: | ---: | ---: |
| `1d40804` | 4041 (4505, 3421, 4041) | 2057.8 (2153.6, 1858.6, 2057.8) | 2824.2 (3160.8, 2487.7) | 5618.0 (5964.2, 5271.8) |
| `9b79d35` | 3549 (3942, 3403, 3549) | 2004.8 (2222.1, 1837.6, 2004.8) | 2795.0 (2730.0, 2859.9) | 5695.8 (5801.8, 5589.7) |
| `ce2fd86` | 3703 (4394, 3703, 3416) | 2034.3 (2578.8, 2034.3, 1845.0) | 2583.9 (2475.6, 2692.2) | 5538.8 (5530.6, 5547.1) |

The final pass included the older startup baseline, the interaction baseline,
and the build with the menu fixes. Host CPU pressure reached 47% before launches.
The slowest final Android sample spent 277 ms through the framework frame and
3.44 s rasterizing it on the emulator. All nine launches reported `COLD`.

| Revision | Android Activity | Android Dart to frame | Web 6× Dart to frame | Web 6× navigation to frame |
| --- | ---: | ---: | ---: | ---: |
| `1d40804` | 4501 (4786, 4501, 4163) | 2272.4 (2454.7, 2272.4, 2233.6) | 2876.8 (2636.6, 3117.1) | 5986.2 (5792.9, 6179.6) |
| `71b0147` | 4227 (3758, 4227, 4833) | 2517.1 (2095.5, 2517.1, 2903.0) | 3317.7 (3399.6, 3235.8) | 6604.4 (6746.9, 6461.8) |
| `2c04636` | 4275 (4264, 6003, 4275) | 2403.2 (2403.2, 3700.5, 2193.6) | 2574.4 (2271.8, 2877.0) | 5632.2 (5083.6, 6180.8) |

In this pass `2c04636` met the Android Activity and both Web goals. Chrome's
median first contentful paint fell from 5762 to 5408 ms. The Android Dart-to-frame
median was 131 ms above `1d40804`. The sequential sweep put all four `2c04636`
medians above that baseline.

## Activity launch diagnosis

The measured historical runs and the clean startup candidate reached a drawn Activity
with the display awake. Logcat contained no Raynotes launch crash or ANR. The two timeouts
from round 1 did not recur. A separate power-state probe used the same `9b79d35` APK and
seeded data. With the display asleep, `am start -W` returned `UNKNOWN` without `TotalTime`,
and the Activity was stopped with `reportedDrawn=false`. With the display awake and the
keyguard dismissed, it returned `COLD` and 3901 ms, with `firstWindowDrawn=true`. This
reproduces an invalid asleep sample. The logs leave the earlier timeout cause open.

The first candidate APK made by an incremental Gradle build omitted the x86-64 Dart
snapshot. Flutter failed before Dart entry. A clean build from the identical source
packaged the snapshot and started normally. Timings use the clean build.

A separate debug build ran without benchmark flags. Welcome appeared on a fresh install.
Continue opened Folders. A cold relaunch returned to Folders, skipped Welcome, and
removed both the current-format stale export and the legacy attachment cache.

## Interaction timings

Each cell shows the median of the per-run total frame p90 in milliseconds. Android
uses the three launches after warm-up. Web uses two 6× sessions. The search scenario
at `9b79d35` and later waits for the debounced query to reach the results list before
ending its timing window.

| Interaction | Android `71b0147` | Android `9b79d35` | Android `2c04636` | Web `71b0147` | Web `9b79d35` | Web `2c04636` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Note long-press | 125.9 | 184.4 | 172.1 | 390.8 | 131.9 | 173.1 |
| List More | 412.5 | 402.0 | 687.0 | 57.7 | 61.7 | 111.6 |
| Search typing | 123.8 | 128.7 | 103.6 | 44.8 | 35.6 | 54.2 |
| Editor More | 68.5 | 87.6 | 75.7 | 82.8 | 84.7 | 107.1 |
| Editor Share | 59.6 | 60.5 | 59.9 | 57.7 | 56.9 | 75.0 |

Android List More uses the same menu code at `71b0147` and `2c04636`. Its p90 range
widened from 411.9–527.6 ms to 421.5–730.5 ms. The final long-press total p90 fell
by 12.3 ms from the overnight tip. Its raster p90 fell from 68.8 to 63.3 ms.

The interleaved pass lowered the List More median compared with `71b0147` on Android.
Its range was 730.6–1325.8 ms for `71b0147` and 419.8–712.5 ms for `2c04636`.
Long-press remained slower on Android in both comparisons.

| Interaction | Android `71b0147` | Android `2c04636` | Web `71b0147` | Web `2c04636` |
| --- | ---: | ---: | ---: | ---: |
| Note long-press | 135.8 | 215.3 | 496.7 | 168.2 |
| List More | 1195.5 | 514.2 | 158.9 | 110.9 |
| Search typing | 152.9 | 144.3 | 64.8 | 44.3 |
| Editor More | 81.0 | 93.3 | 148.5 | 147.2 |
| Editor Share | 65.7 | 78.5 | 100.3 | 80.2 |

The final pass met all five Web interaction targets and two Android targets.
Android long-press, Editor More, and Editor Share stayed above `71b0147`.
An additional Android A/B test rotated `2c04636` and a build that kept the hidden
bottom bar mounted. Long-press p90 rose from 194.0 ms (179.2, 194.0, 198.4) to
226.3 ms (213.3, 1355.2, 226.3). The branch drops that change.

## Startup changes

- The existing store reads the first screen's display settings and App Lock in one
  lookup. Preference subscriptions start after the first framework frame.
- Shader warm-up, Welcome, automatic backups, attachment cleanup, and sync start in
  idle turns after first paint on Android. Web allows for CanvasKit's buffered timing
  callback after the first framework frame.
- Welcome reads its completion preference before loading its deferred screen.
  Note Lock checks run when a user opens or locks a protected note. App Lock still
  covers notes from the first frame when enabled.
- Android clears stale attachment files and revokes their grants on a worker thread.
  A new export waits for that cleanup to finish before it writes plaintext.
- Backup encoding and record normalization run in a background isolate on Android.
  Trash expiry yields between groups of 32 writes and keeps folder and note changes
  in one transaction. These jobs use the open store.
- Note previews only render content. Opening and dismissing the context menu now controls
  bottom bar visibility. The offscreen layout pass used to start and reverse the bar fade
  before the visible preview mounted.
- Editor More and Share get their menu choices with the header. The opening gesture no
  longer has to build the choices, lay out the trigger, and then open the overlay.

`mise run check` passed with 148 tests and four skipped Worker integration tests.
