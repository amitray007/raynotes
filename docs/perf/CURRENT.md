# Raynotes round 1 performance

App and runner source at `c2d37dc`. Each platform completed two independent profile invocations
using the [baseline](BASELINE.md) fixture of 300 notes in 20 folders. Web ran both CPU rates per
invocation. Each invocation seeded its own database before timing a cold start. The second
invocation on each platform reused the same build.

- Web used Chrome 151.0.7922.108 with SwiftShader and the baseline 390 × 844 viewport at DPR 2.
- Android used the API 35 x86_64 `rn` AVD with KVM, two cores, 2 GiB RAM
  (2,019,400 KiB usable), and the baseline 720 × 1600 display at 280 dpi. Emulator 37.3.10
  used SwiftShader with Vulkan disabled. The baseline used Emulator 36.5.11 and Mesa llvmpipe.
  The Android ranges include changes in the app, emulator, and renderer.
- Both platforms ran on Ubuntu 24.04.4 LTS with four AMD EPYC vCPUs and 7.8 GiB RAM. Each timed
  run had the box to itself.

Each cell gives the baseline → round 1 range of total frame p90 in milliseconds, across two
trials. † marks a change in what the scenario measures.

| Scenario | Web 1× | Web 6× | Android |
| --- | ---: | ---: | ---: |
| Cold start to first frame | 230.2–247.3 → 184.7–198.6 | 704.9–706.1 → 767.7–869.1 | 529.0–890.6 → 2121.1–2362.8 |
| Cold start to interactive † | 230.2–247.3 → 198.6–250.7 | 704.9–706.1 → 767.7–869.1 | 911.2–1184.5 → 2636.8–2927.1 |
| Folders → list → Folders, 5× † | 82.1–94.0 → 22.2–39.0 | 460.1–1043.0 → 82.5–91.0 | 1045.8–1194.1 → 1335.0–1377.7 |
| List fling | 32.8–33.7 → 31.2–34.2 | 115.3–473.1 → 28.2–28.7 | 486.7–548.2 → 74.9–106.3 |
| List More menu | 95.9–100.9 → 55.7–61.3 | 199.6–270.6 → 51.8–57.3 | 867.8–4382.6 → 1012.6–1537.9 |
| Note long-press menu | 107.7–128.4 → 62.7–123.7 | 143.2–214.1 → 172.7–217.7 | 670.6–813.5 → 135.3–147.9 |
| Open long note | 78.4–82.6 → 88.1–88.5 | 566.8–566.9 → 50.3–57.3 | 485.2–800.2 → 193.4–201.5 |
| Type 200 characters | 26.3–28.1 → 9.0–9.4 | 144.2–177.5 → 31.1–36.6 | 724.7–975.1 → 126.3–132.1 |
| Editor More menu | 36.9–67.3 → 8.3–14.0 | 91.0–102.9 → 63.2–69.8 | 733.7–795.6 → 95.3–100.9 |
| Editor Share menu | 14.8–23.5 → 7.2–9.3 | 61.8–87.0 → 38.4–41.8 | 641.5–672.7 → 64.9–65.9 |
| Search typing | 27.5–36.0 → 10.1–14.8 | 131.5–145.3 → 26.3–30.9 | 111.6–124.0 → 164.5–168.2 |
| Settings Theme / Appearance † | 11.0–12.3 → 7.2–7.6 | 56.2–62.1 → 32.6–35.6 | 264.9–324.6 → 506.7–559.0 |
| Sync Server dialog | 16.3–21.5 → 6.6–9.6 | 70.1–74.3 → 21.2–38.9 | 529.0–556.8 → 194.8–300.8 |
| Settings scroll | 6.3–9.3 → 3.7–3.9 | 33.4–40.3 → 9.2–10.0 | 127.9–141.2 → 68.1–76.3 |

- Cold start to interactive now waits for the populated Notes folder row. The baseline waited for All Notes.
- The Folders round trip now begins with All Notes already scrolled into view.
- Settings now measures opening Appearance, seeing the Dark preview, and returning to Settings.
  The baseline opened and dismissed the Theme menu.
- The Sync Server dialog still measures opening and canceling the dialog. Its setup now opens
  the Sync page before timing starts.

Raw runs include wall time, build and raster timings, frame counts, memory, and the observed
adaptive glass tier. [Web 1](round1/web-1.json), [Web 2](round1/web-2.json),
[Android 1](round1/android-1.json), [Android 2](round1/android-2.json).

Both 6× Web trials and both Android trials switched to frosted chrome during the Folders round
trip. Web 1× stayed on full glass. Android cold-start frame p90 rose in both trials. The second
Android trial was repeated after the runner rejected a fling window with zero frames.
