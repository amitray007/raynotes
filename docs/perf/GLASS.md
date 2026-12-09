# Liquid Glass performance

## Rendering changes

- On Android and web, Glass starts with live chrome. Raynotes checks groups of 24 raster frames after the first frame, up to 120 frames. A group with a median over 20 ms selects frosted chrome for the session. The choice is not saved: the next launch tries live glass again. The frosted fill keeps the tint, rim, and shape over one plain Gaussian blur (sigma 12); the bars share that backdrop read through `GlassBackdropGroup`. Classic keeps its selected style. Reduce Transparency still selects opaque surfaces, and the automatic gate leaves the stored setting alone.
- Menu, context-menu, and dialog platters sample the route like the chrome, so the page shows through their blur. With frosted chrome or the Classic style they fall back to the frosted platter. Springs and scrims still animate. The context preview, menu header, and dialog content use repaint boundaries. This avoids allocating a route-sized snapshot.
- The scrolling header uses a fixed, clipped 5 px blur while content passes underneath it. Frosted chrome and reduced transparency use the fade alone.
- The vendored renderer uses direct inherited lookups and shares shader loads. It draws a small standard shader sample during startup and reuses paint and tint on subsequent draws. See the [vendor patch notes](../../third_party/liquid_glass_widgets/README.md#raynotes-patches).

## Measurement

The unchanged checkout was `e8468a7`. Both versions use the same [benchmark harness](HOWTO.md) on the same Linux box. Web runs use Chrome at 6× CPU throttle. Android runs use the API 35 `rn` AVD with two guest cores, 2 GiB RAM, and software OpenGL. Software rendering makes the Android timings relative to this setup.

The first Android invocation captured the second trial in the first trial's log. The shell killed the background function while its `adb logcat` child kept running. Both sides of the comparison use a box-local runner that backgrounds the `adb` executable directly, so each trial has its own log. The fixture, actions, and timing parser are unchanged.

Each side has two trials. The median of two trials equals the mean reported by `tool/bench/compare.mjs`. Square brackets give the minimum and maximum trial values. The p50 and p90 columns summarize raster time in milliseconds.

```sh
node tool/bench/compare.mjs docs/perf/glass/web-before.json docs/perf/glass/web-after.json
node tool/bench/compare.mjs docs/perf/glass/android-before.json docs/perf/glass/android-after.json
```

## Web at 6× CPU throttle

| Scenario | Before p50 | After p50 | Before p90 | After p90 | p90 change |
| --- | ---: | ---: | ---: | ---: | ---: |
| First frame | 681.95 [673.00, 690.90] | 624.50 [595.80, 653.20] | 681.95 [673.00, 690.90] | 624.50 [595.80, 653.20] | -8.4% |
| Interactive | 38.95 [34.00, 43.90] | 32.75 [28.20, 37.30] | 681.95 [673.00, 690.90] | 624.50 [595.80, 653.20] | -8.4% |
| Open and close list 5× | 21.55 [19.90, 23.20] | 17.10 [14.60, 19.60] | 43.30 [32.10, 54.50] | 55.55 [49.20, 61.90] | +28.3% |
| List fling | 20.50 [20.30, 20.70] | 14.30 [10.70, 17.90] | 66.25 [38.60, 93.90] | 22.35 [13.30, 31.40] | -66.3% |
| List More menu | 25.60 [25.30, 25.90] | 18.15 [15.40, 20.90] | 76.20 [60.60, 91.80] | 33.30 [31.90, 34.70] | -56.3% |
| Note context menu | 28.10 [26.30, 29.90] | 21.35 [20.40, 22.30] | 185.75 [181.30, 190.20] | 168.90 [141.30, 196.50] | -9.1% |
| Type 200 characters | 23.00 [22.70, 23.30] | 20.80 [20.40, 21.20] | 29.00 [28.40, 29.60] | 25.00 [24.20, 25.80] | -13.8% |
| Editor More menu | 16.30 [14.60, 18.00] | 13.65 [12.10, 15.20] | 46.40 [41.10, 51.70] | 28.15 [25.00, 31.30] | -39.3% |
| Editor Share menu | 16.00 [15.70, 16.30] | 12.30 [11.10, 13.50] | 33.45 [32.10, 34.80] | 18.85 [17.70, 20.00] | -43.6% |
| Settings Theme menu | 13.05 [12.90, 13.20] | 8.50 [8.40, 8.60] | 21.30 [21.10, 21.50] | 13.30 [12.50, 14.10] | -37.6% |
| Dialog | 16.10 [14.80, 17.40] | 8.45 [8.40, 8.50] | 31.70 [29.40, 34.00] | 19.75 [19.30, 20.20] | -37.7% |

The context-menu p50 fell 24%, and its p90 ranges overlap. Its total frame p90 rose from 266.70 to 288.10 ms. Typing total frame p90 fell from 138.50 to 132.75 ms. Typing wall time rose from 25.88 s [25.81, 25.96] to 26.27 s [25.34, 27.19]. Opening and closing the list five times took 18.37 s [18.10, 18.64] before and 20.05 s [19.86, 20.25] after.

Browser navigation to the first frame rose from 6.25 s [6.17, 6.33] to 7.19 s [7.02, 7.35]. Time before Dart entry rose from 3.46 s [3.23, 3.68] to 4.13 s [3.87, 4.39]. The two trials cannot isolate the cost of the shader warm-up. Reduce Transparency stayed off.

## Android with two cores and 2 GiB

| Scenario | Before p50 | After p50 | Before p90 | After p90 | p90 change |
| --- | ---: | ---: | ---: | ---: | ---: |
| First frame | 490.45 [373.74, 607.17] | 504.58 [486.88, 522.27] | 490.45 [373.74, 607.17] | 504.58 [486.88, 522.27] | +2.9% |
| Interactive | 409.73 [357.12, 462.34] | 346.01 [282.62, 409.40] | 490.45 [373.74, 607.17] | 504.58 [486.88, 522.27] | +2.9% |
| Open and close list 5× | 283.46 [283.01, 283.91] | 168.00 [60.96, 275.03] | 378.32 [363.48, 393.16] | 374.54 [331.79, 417.29] | -1.0% |
| List fling | 250.96 [249.22, 252.70] | 32.47 [29.75, 35.20] | 290.75 [274.31, 307.20] | 40.87 [39.01, 42.73] | -85.9% |
| List More menu | 222.50 [220.59, 224.41] | 34.50 [31.82, 37.17] | 236.26 [234.62, 237.90] | 169.45 [46.70, 292.20] | -28.3% |
| Note context menu | 230.68 [220.59, 240.76] | 38.12 [36.04, 40.20] | 348.87 [297.60, 400.14] | 63.49 [63.35, 63.62] | -81.8% |
| Type 200 characters | 339.50 [337.70, 341.30] | 42.91 [40.45, 45.36] | 419.70 [416.87, 422.52] | 66.56 [52.37, 80.75] | -84.1% |
| Editor More menu | 273.22 [256.11, 290.33] | 35.32 [34.71, 35.92] | 345.56 [288.60, 402.51] | 50.67 [49.72, 51.63] | -85.3% |
| Editor Share menu | 290.37 [280.93, 299.80] | 35.06 [32.07, 38.05] | 300.65 [293.69, 307.61] | 43.08 [36.08, 50.08] | -85.7% |
| Settings Theme menu | 79.62 [76.14, 83.11] | 31.17 [30.83, 31.51] | 91.85 [87.47, 96.22] | 36.49 [35.67, 37.31] | -60.3% |
| Dialog | 102.11 [101.80, 102.42] | 46.34 [40.32, 52.36] | 145.78 [120.53, 171.03] | 124.84 [111.11, 138.57] | -14.4% |

Both candidate trials selected frosted chrome during the first list navigation scenario. Reduce Transparency stayed off. The baseline turned on Reduce Transparency during typing in both trials, so later rows compare the two apps in their respective automatic modes.

The fling frame count rose from 4 in each trial to 26 and 31. List More p50 fell 85%, and total frame p90 fell from 459.28 to 386.86 ms. List More raster p90 varied from 46.70 to 292.20 ms in the candidate trials. Typing the same 200 characters took 69.92 s [69.02, 70.83] before and 10.53 s [9.13, 11.92] after. Its total frame p90 fell from 855.94 to 124.08 ms. Search typing total p90 rose from 143.01 to 196.54 ms, with overlapping trial ranges.

The Android activity launch took 3.00 s [2.27, 3.74] before and 3.73 s [2.77, 4.68] after. Process RSS rose during typing from 285.69 MiB [262.42, 308.95] to 305.61 MiB [304.95, 306.27]. Final PSS moved from 228.76 MiB [220.97, 236.56] to 225.39 MiB [221.70, 229.08]. No run used a physical Android phone.

## Visual check

Chrome profile builds at 390 × 844 CSS pixels with the same demo fixture. Each pair shows the baseline on the left. Both themes cover Folders, the list More menu, the Sync Server dialog, and the editor with its formatting accessory open. The menu and dialog keep their shape and rim. The dark platters are lighter, and the dialog no longer picks up the accent choices behind it. The editor and Folders chrome match in the standard-speed captures.

[Light comparison](glass/light.png) · [Dark comparison](glass/dark.png)

A separate Chrome run at 12× CPU throttle logged the automatic switch before the editor capture. The formatting accessory keeps its rounded rim. The Done button has a lighter yellow gradient. [Frosted editor](glass/frosted-editor.png)

## Checks

`mise run check` passed with 97 tests. Three Worker integration tests skipped because no Worker URL was configured. Both profile builds ran the full benchmark, and both sets of results parsed with `tool/bench/compare.mjs`.

## Work outside this lane

The editor’s selection listener rebuilds the screen during typing. The list and its row widgets still determine the amount of layout and paint per fling. Those files are owned by the editor and list lanes. See the [baseline trace notes](BASELINE.md#suspected-hotspots).
