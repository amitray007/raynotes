# Raynotes performance baseline

The profile runs use the Raynotes app code at `7272794` and a fixture of 300 notes in 20 folders. Five
notes are about 2,000 words each and include headings, checklists, and photos. Each runner
invocation first seeds an isolated database. A new browser page or Android process then starts
the timed run with that data already on disk. See [HOWTO.md](HOWTO.md) for commands and metrics.

The Linux host was Ubuntu 24.04.4 LTS on AMD EPYC x86_64 with four vCPUs, 7.8 GiB visible RAM,
and kernel `6.8.0-117-generic`. It ran Flutter 3.50.2 (`7ba05ddf9b`, engine `243fd89367`),
Dart 3.14.2, and Node.js 24.22.1. Each timed run had the box to itself.

- **Web** used headless Chrome 151.0.7922.108, a 390 × 844 CSS pixel mobile viewport at DPR 2,
  light mode, and SwiftShader. CDP throttled the renderer CPU at 1x and 6x. Memory is live
  JavaScript heap, which excludes native and GPU allocations.
- **Android** used the API 35 `rn` x86_64 AVD with KVM, two guest vCPUs, 2 GiB configured RAM,
  and a 720 × 1600 display at 280 dpi. Android Emulator 36.5.11 (build 15261927) used
  `-gpu host` with Mesa 25.2.8 llvmpipe and Vulkan disabled. Flutter used Impeller over OpenGL ES.
  Memory is app process RSS in each scenario and PSS at the end. The software renderer and
  throttled browser provide comparisons on this host. Physical phone timings will differ.

Each platform has two independent profile runner invocations. The ranges show the spread
observed in these trials. Frame pipeline timings can extend past the end of an action. Startup
and short interactions have few frames, so their upper percentiles often equal the maximum.
The raw [web](baseline/web.json) and [Android](baseline/android.json) files retain every trial.

Both Android trials switched to Reduce Transparency during the 200-character typing scenario.
[GlassGate](../../lib/ui/glass_gate.dart#L12) makes this decision after at least 120 frames when
median raster time exceeds 20 ms. Earlier Android interactions use full glass. Later ones use
reduced transparency. The raw rows record the state at the end of each interaction.

## Frame timings

Build, raster, and total are means of each trial’s p50/p90/p99/max in milliseconds.
The final column gives the range of the per-trial total p90. Jank columns are the mean percentages
of frames above 16.7 and 33 ms total span. Memory is the end-of-scenario range in MiB.
The Android first-frame build values round to 0.0 ms. Flutter reported 0.001 and 0.002 ms.

### Web profile, 1x

| Scenario | Wall ms | Frames | Build ms | Raster ms | Total ms | >16.7 / >33 % | Memory MiB | Total p90 range |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Cold start to first frame | 699.9–799.6 | 1 | 51.7/51.7/51.7/51.7 | 182.4/182.4/182.4/182.4 | 238.8/238.8/238.8/238.8 | 100 / 100 | 52.5–53.8 | 230.2–247.3 |
| Cold start to interactive | 702.2–806.8 | 3–4 | 15.8/51.7/51.7/51.7 | 5.5/182.4/182.4/182.4 | 22.4/238.8/238.8/238.8 | 88 / 29 | 52.3–53.9 | 230.2–247.3 |
| Folders → list → Folders, 5× | 6139.2–6381.3 | 107–115 | 7.9/58.9/228.5/281.8 | 3.6/8.5/61.8/71.2 | 14.6/88.0/234.0/300.6 | 41 / 21 | 184.2–205.9 | 82.1–94.0 |
| List fling | 1074.5–1081.4 | 23 | 10.6/14.4/16.2/16.2 | 2.6/21.8/75.6/75.6 | 15.3/33.2/85.6/85.6 | 43 / 11 | 228.5–229.9 | 32.8–33.7 |
| List More menu | 1289.6–1384.2 | 23–28 | 7.0/12.8/27.3/27.3 | 4.9/87.0/95.5/95.5 | 12.6/98.4/111.8/111.8 | 37 / 26 | 233.8–239.9 | 95.9–100.9 |
| Note long-press menu | 1644.7–1757.3 | 27 | 6.2/13.9/44.2/44.2 | 5.1/109.0/193.8/193.8 | 14.1/118.0/199.1/199.1 | 41 / 39 | 228.8–251.1 | 107.7–128.4 |
| Open long note | 547.0–555.3 | 5–6 | 8.9/71.7/71.7/71.7 | 3.7/5.1/5.1/5.1 | 14.8/80.5/80.5/80.5 | 48 / 18 | 242.2–251.7 | 78.4–82.6 |
| Type 200 characters | 8409.2–8470.8 | 204 | 13.6/19.4/31.6/63.2 | 3.8/6.8/8.9/10.7 | 19.1/27.2/38.0/68.1 | 68 / 2 | 254.1–264.0 | 26.3–28.1 |
| Editor More menu | 1265.2–1332.3 | 21–28 | 5.0/13.2/19.0/19.0 | 4.5/34.9/129.9/129.9 | 10.7/52.1/143.8/143.8 | 27 / 14 | 256.0–261.6 | 36.9–67.3 |
| Editor Share menu | 1179.8–1259.7 | 23–32 | 4.3/9.2/14.9/14.9 | 4.0/7.9/84.4/84.4 | 9.1/19.1/90.1/90.1 | 16 / 6 | 255.1–273.8 | 14.8–23.5 |
| Search typing | 1109.7–1248.0 | 47–54 | 8.7/30.6/102.0/102.0 | 0.8/1.6/4.3/4.3 | 10.9/31.8/106.2/106.2 | 47 / 9 | 115.1–126.8 | 27.5–36.0 |
| Settings Theme menu | 1161.2–1199.2 | 33–40 | 4.1/7.8/10.7/10.7 | 2.5/4.2/32.8/32.8 | 7.2/11.7/41.2/41.2 | 3 / 1 | 123.6–129.8 | 11.0–12.3 |
| Glass dialog | 979.2–1047.4 | 17–19 | 2.1/8.7/13.1/13.1 | 3.9/6.2/102.8/102.8 | 7.0/18.9/105.3/105.3 | 8 / 6 | 128.8–134.8 | 16.3–21.5 |
| Settings scroll | 938.7–945.4 | 32–38 | 1.7/3.9/7.5/7.5 | 1.9/4.5/44.1/44.1 | 4.4/7.8/46.4/46.4 | 4 / 3 | 133.0–139.9 | 6.3–9.3 |

### Web profile, 6x

| Scenario | Wall ms | Frames | Build ms | Raster ms | Total ms | >16.7 / >33 % | Memory MiB | Total p90 range |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Cold start to first frame | 2389.0–2415.4 | 1 | 84.2/84.2/84.2/84.2 | 596.0/596.0/596.0/596.0 | 705.5/705.5/705.5/705.5 | 100 / 100 | 56.0–57.7 | 704.9–706.1 |
| Cold start to interactive | 2440.8–2915.5 | 2–3 | 92.0/376.3/376.3/376.3 | 29.9/596.0/596.0/596.0 | 411.1/705.5/705.5/705.5 | 100 / 100 | 55.8–57.8 | 704.9–706.1 |
| Folders → list → Folders, 5× | 17369.4–19103.6 | 48–53 | 100.4/708.3/2695.0/2695.0 | 20.6/47.8/122.7/122.7 | 182.7/751.6/2829.9/2829.9 | 100 / 100 | 128.3–145.1 | 460.1–1043.0 |
| List fling | 1458.3–2377.8 | 15–17 | 59.1/236.9/268.8/268.8 | 17.5/39.9/69.1/69.1 | 83.2/294.2/314.9/314.9 | 100 / 100 | 153.7–201.2 | 115.3–473.1 |
| List More menu | 1860.8–1871.2 | 8–9 | 55.1/141.1/141.1/141.1 | 29.1/82.8/82.8/82.8 | 90.0/235.1/235.1/235.1 | 100 / 100 | 159.1–185.1 | 199.6–270.6 |
| Note long-press menu | 1934.2–3329.3 | 14 | 34.5/73.9/219.0/219.0 | 22.6/116.7/126.5/126.5 | 84.3/178.7/254.9/254.9 | 100 / 100 | 174.4–198.8 | 143.2–214.1 |
| Open long note | 1273.7–1362.7 | 4 | 55.7/502.7/502.7/502.7 | 20.8/30.8/30.8/30.8 | 88.0/566.8/566.8/566.8 | 100 / 100 | 162.8–189.7 | 566.8–566.9 |
| Type 200 characters | 25583.0–31190.4 | 203 | 79.8/112.0/230.7/365.5 | 26.3/36.6/49.0/57.7 | 116.7/160.8/291.6/391.1 | 100 / 100 | 122.7–217.3 | 144.2–177.5 |
| Editor More menu | 1640.4–1646.4 | 15–16 | 19.6/57.2/60.8/60.8 | 18.6/46.0/49.5/49.5 | 45.5/96.9/112.8/112.8 | 100 / 74 | 116.2–212.6 | 91.0–102.9 |
| Editor Share menu | 1574.4–1575.5 | 19–21 | 16.8/36.4/51.5/51.5 | 18.0/27.6/39.6/39.6 | 38.0/74.4/85.2/85.2 | 97 / 60 | 90.0–224.2 | 61.8–87.0 |
| Search typing | 3704.1–4168.7 | 34–35 | 104.5/130.2/519.5/519.5 | 4.3/5.6/8.0/8.0 | 112.6/138.4/540.6/540.6 | 77 / 75 | 113.9–143.6 | 131.5–145.3 |
| Settings Theme menu | 1418.8–1601.0 | 21–23 | 18.5/35.3/49.1/49.1 | 11.9/20.1/25.9/25.9 | 33.6/59.1/72.3/72.3 | 80 / 48 | 115.5–151.2 | 56.2–62.1 |
| Glass dialog | 1453.4–1558.7 | 18–19 | 9.2/30.8/86.6/86.6 | 15.4/26.9/34.9/34.9 | 31.2/72.2/122.7/122.7 | 95 / 46 | 120.4–132.5 | 70.1–74.3 |
| Settings scroll | 1091.8–1118.9 | 33–37 | 10.1/18.1/25.2/25.2 | 11.0/16.0/37.0/37.0 | 22.6/36.8/55.3/55.3 | 84 / 14 | 125.5–136.2 | 33.4–40.3 |

### Android profile, low-end emulator

| Scenario | Wall ms | Frames | Build ms | Raster ms | Total ms | >16.7 / >33 % | Memory MiB | Total p90 range |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Cold start to first frame | 1354.6–1627.1 | 1 | 0.0/0.0/0.0/0.0 | 707.5/707.5/707.5/707.5 | 709.8/709.8/709.8/709.8 | 100 / 100 | 213.6–220.8 | 529.0–890.6 |
| Cold start to interactive | 1355.2–2105.1 | 2–3 | 2.9/84.0/84.0/84.0 | 286.7/707.5/707.5/707.5 | 797.7/1047.9/1047.9/1047.9 | 100 / 100 | 220.8–221.9 | 911.2–1184.5 |
| Folders → list → Folders, 5× | 8778.9–9513.2 | 28–30 | 30.3/314.9/792.6/792.6 | 268.0/369.8/476.5/476.5 | 547.8/1119.9/1598.0/1598.0 | 100 / 100 | 285.7–316.9 | 1045.8–1194.1 |
| List fling | 934.5–940.8 | 3–4 | 6.6/47.8/47.8/47.8 | 246.6/285.8/285.8/285.8 | 476.3/517.4/517.4/517.4 | 100 / 100 | 288.2–292.2 | 486.7–548.2 |
| List More menu | 1579.9–4936.9 | 4 | 1.8/26.5/26.5/26.5 | 290.0/828.1/828.1/828.1 | 647.4/2625.2/2625.2/2625.2 | 100 / 100 | 289.7–291.7 | 867.8–4382.6 |
| Note long-press menu | 2096.0–2203.7 | 8–9 | 2.2/30.8/30.8/30.8 | 247.1/416.4/416.4/416.4 | 516.7/742.0/742.0/742.0 | 100 / 100 | 291.9–295.2 | 670.6–813.5 |
| Open long note | 478.6–480.1 | 3 | 4.4/22.9/22.9/22.9 | 268.7/384.5/384.5/384.5 | 508.0/642.7/642.7/642.7 | 100 / 100 | 292.6–296.5 | 485.2–800.2 |
| Type 200 characters | 59931.5–73444.9 | 201–202 | 13.3/97.3/360.3/526.1 | 314.8/425.0/564.6/764.2 | 619.1/849.9/1060.7/1260.7 | 100 / 100 | 292.8–295.9 | 724.7–975.1 |
| Editor More menu | 1856.1–1946.7 | 5–6 | 3.1/15.0/15.0/15.0 | 337.3/400.7/400.7/400.7 | 668.0/764.7/764.7/764.7 | 100 / 100 | 287.2–292.9 | 733.7–795.6 |
| Editor Share menu | 1414.6–1657.3 | 6–7 | 1.1/4.8/4.8/4.8 | 293.8/342.7/342.7/342.7 | 541.1/657.1/657.1/657.1 | 100 / 100 | 287.2–292.9 | 641.5–672.7 |
| Search typing | 1132.2–1162.0 | 29–30 | 10.9/33.1/150.3/150.3 | 30.0/46.3/72.8/72.8 | 58.3/117.8/233.0/233.0 | 100 / 97 | 312.9–318.2 | 111.6–124.0 |
| Settings Theme menu | 1207.7–1325.6 | 10–12 | 1.2/5.7/15.5/15.5 | 124.6/154.4/177.6/177.6 | 216.2/294.7/320.4/320.4 | 100 / 100 | 304.7–311.2 | 264.9–324.6 |
| Glass dialog | 1312.8–1370.6 | 7–9 | 4.3/9.2/9.2/9.2 | 172.9/304.8/304.8/304.8 | 382.9/542.9/542.9/542.9 | 100 / 100 | 305.1–309.4 | 529.0–556.8 |
| Settings scroll | 938.3–949.4 | 17 | 0.8/4.0/5.6/5.6 | 60.8/72.9/73.7/73.7 | 107.8/134.5/143.3/143.3 | 100 / 100 | 305.1–309.4 | 127.9–141.2 |

## Startup outside Dart and Android PSS

| Run | Browser to Dart ms | Browser to frame ms | Browser to interactive ms | Android TotalTime / WaitTime ms | Android final PSS MiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| Web 1x, trial 1 | 590.1 | 1289.9 | 1292.2 | | |
| Web 6x, trial 1 | 3081.6 | 5497.0 | 5522.3 | | |
| Web 1x, trial 2 | 668.8 | 1468.3 | 1475.6 | | |
| Web 6x, trial 2 | 2849.5 | 5238.5 | 5765.0 | | |
| Android, trial 1 | | | | 3502 / 3616 | 207.8 |
| Android, trial 2 | | | | 4346 / 4416 | 214.3 |

## Release sizes

| Artifact | Bytes | MiB | Gzip bytes |
| --- | ---: | ---: | ---: |
| APK arm64-v8a | 26,056,830 | 24.85 | |
| APK armeabi-v7a | 24,676,220 | 23.53 | |
| APK x86_64 | 27,488,857 | 26.22 | |
| APK universal | 71,431,177 | 68.12 | |
| Web output directory | 48,247,115 | 46.01 | 16,456,047 |
| Web main.dart.js | 5,294,024 | 5.05 | 1,558,482 |

Top ten Dart AOT packages per ABI. Values are code-size analysis bytes.

| Rank | arm64-v8a | armeabi-v7a | x86_64 |
| ---: | --- | --- | --- |
| 1 | flutter (2,994,443) | flutter (3,280,337) | flutter (3,096,949) |
| 2 | image (783,298) | image (1,035,717) | image (810,990) |
| 3 | appflowy_editor (739,108) | appflowy_editor (810,401) | appflowy_editor (759,651) |
| 4 | liquid_glass_widgets (463,763) | liquid_glass_widgets (524,544) | liquid_glass_widgets (492,877) |
| 5 | raynotes (400,863) | raynotes (432,129) | raynotes (411,743) |
| 6 | pdf (252,028) | pdf (327,658) | pdf (262,345) |
| 7 | html (243,405) | html (265,458) | html (249,462) |
| 8 | bidi (220,630) | bidi (240,327) | bidi (216,042) |
| 9 | vector_graphics_compiler (192,413) | vector_graphics_compiler (218,125) | vector_graphics_compiler (200,752) |
| 10 | sembast (136,499) | sembast (150,197) | sembast (142,640) |

The [raw size file](baseline/sizes.json) includes the byte counts. The arm64 release `libapp.so`
and web release `main.dart.js` contained no benchmark markers.

## Suspected hotspots

A separate 6x CDP trace captured 476,481 events across 13 windows. The two startup measurements
share a trace window. The [trace summary](baseline/trace-summary.json) includes the longest trace
events and sampled Dart JS leaf functions for each window. Trace event durations can overlap.
The widget evidence also uses untraced profile measurements, source inspection, and [one Chrome
debug run at 1x](baseline/rebuilds.json). The debug file lists up to 20 rebuild counts per window.
Each window measures the full interaction. The widget costs are hypotheses.

| Rank | Code | Evidence |
| ---: | --- | --- |
| 1 | [NotesScreen grouped rows](../../lib/ui/notes_screen.dart#L210) | At 6x, five pushes and pops had a total p90 of 460–1,043 ms. Build p90 was as high as 998 ms. The trace sampled 344 ms in `updateChild` and 195 ms in `rebuild`. The debug run rebuilt 13,630 `Text` widgets and 9,000 slidable notification wrappers. The group builds rows eagerly inside an `InsetGroup`. |
| 2 | [Editor selection updates](../../lib/ui/editor/note_editor_screen.dart#L193) | Typing had a 6x total p90 of 144–178 ms. The trace sampled 767 ms in `updateChild` and 597 ms in `InheritedLiquidGlass_of` across 203 traced frames. The debug run counted 10,930 `BlockSelectionArea` rebuilds. The selection listener marks the whole editor screen dirty and the window includes the debounced save. |
| 3 | [AppFlowyEditor initialization](../../lib/ui/editor/note_editor_screen.dart#L313) | Opening the note had a 6x total p90 of 567 ms in both trials, with build p90 reaching 509 ms. The traced animation callback peaked at 433 ms. The route mounts AppFlowy and configures its blocks, styles, and shortcuts. The debug run counted 68 `BlockSelectionArea` rebuilds during the open. |
| 4 | [GlassContextMenu and note preview](../../lib/ui/widgets/note_row.dart#L95) | Context menu raster p90 reached 122 ms at 1x and 141 ms at 6x. At 6x the traced window had 40 `GetShaderiv` events totaling 160 ms, with one at 69 ms. The menu mounts a note preview over the list. |
| 5 | [GlassMenu overlay and backdrop](../../lib/ui/widgets/action_menu.dart#L41) | The list More menu had 83–91 ms raster p90 at 1x. Its 6x trace included 28 `GetShaderiv` events totaling 51 ms and 18 ms of samples in `InheritedLiquidGlass_of`. The menu animates a glass surface in the root overlay over the underlying route. |
| 6 | [SearchScreen stream and filter](../../lib/ui/search_screen.dart#L56) | At 6x, search build p90 reached 137 ms while raster p90 stayed below 6 ms. The trace sampled 332 ms in `updateChild` and 90 ms in `compareTo`. The debug run counted 15,053 `Text` rebuilds. Each change calls `watchNotes`, searches the note text, and sorts the matches. |
| 7 | [ProgressiveBlur over the scrolling page](../../lib/ui/widgets/notes_page.dart#L204) | The list fling at 6x had 115–473 ms total p90, and its trace sampled 60 ms in `paint` and 48 ms in `_paintWithContext`. The debug run counted 20 `ProgressiveBlur` rebuilds. The header uses a `BackdropFilter` to sample the moving list while transparency is enabled. |
| 8 | [ChromeBarHost and SearchComposeBar](../../lib/ui/widgets/chrome_bar.dart#L104) | At 1x the list fling had 33–34 ms total p90 while Settings scroll had 6–9 ms. Both share the top edge treatment. The list also composites [fixed glass controls](../../lib/ui/widgets/bottom_bar.dart#L27) over moving content. The list workload differs from Settings, so this comparison also includes row costs. |
| 9 | [Folders and Notes stream builders](../../lib/ui/folders_screen.dart#L37) | The push/pop trace spent 16.7 s in `FunctionCall` across the five round trips, with a callback peak of 1.78 s. Folders aggregates note counts and tags inside nested stream builders, while [NotesScreen](../../lib/ui/notes_screen.dart#L134) rebuilds its page from four nested streams. The trace includes both routes. |
| 10 | [GlassDialog and text input](../../lib/ui/widgets/dialogs.dart#L148) | The 6x dialog window had 70–74 ms total p90. A traced animation callback reached 348 ms and the window had eight DOM layout-tree updates totaling 12 ms. Opening the dialog mounts the glass surface and an editable field together. |

The driver walks the widget tree while waiting for controls. The trace attributes some samples to
that traversal and to the profiling event writer. Both are benchmark overhead.
