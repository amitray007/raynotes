# Run the Raynotes benchmark

Run these commands from the repository root on the prepared Linux box. Load the project's mise
environment first. The box needs the `heavy` build wrapper, Node.js, Chrome, Playwright, the Android
SDK, KVM, and the API 35 x86_64 AVD named `rn`. The runners use local fixtures and loopback HTTP.
Run one runner at a time so its measurements have the box to themselves.

```sh
mise exec -- node tool/bench/web.mjs --output build/bench/web.json
RAYNOTES_BENCH_EMULATOR="$HOME/rn-bench-sdk/emulator-36.5.11/emulator" \
  mise exec -- bash tool/bench/android.sh --output build/bench/android.json
```

Web builds in profile mode and opens a fresh headless Chrome session for each trial. The default
runs two trials at normal speed and two at 6x CDP CPU throttle. Android builds a profile APK for
x86_64, starts a temporary read-only AVD with two cores, 2 GiB of RAM, and Vulkan disabled, and
shuts it down on exit. It sets the guest display to 720 × 1600 at 280 dpi. The command above uses
Mesa's llvmpipe software renderer through the box's X11 display. SwiftShader crashed in the
emulator process during the benchmark.
The runner clears only the Raynotes package on that emulator. It records `am start -W` at launch
and `dumpsys meminfo` PSS after the suite.

Install Android Emulator 36.5.11 once on the box if it is missing. The archive comes from
[Google's emulator download list](https://github.com/google/android-emulator-container-scripts/blob/master/README.md).

```sh
rn_emu_archive=$(mktemp -d)
curl -fL https://dl.google.com/android/repository/emulator-linux_x64-15261927.zip \
  -o "$rn_emu_archive/emulator.zip"
unzip -q "$rn_emu_archive/emulator.zip" -d "$rn_emu_archive"
mkdir -p "$HOME/rn-bench-sdk"
mv "$rn_emu_archive/emulator" "$HOME/rn-bench-sdk/emulator-36.5.11"
rm "$rn_emu_archive/emulator.zip"
rmdir "$rn_emu_archive"
```

Use `--runs N` to set the number of trials. Web also accepts `--rates 1,6`. Both accept
`--skip-build` to reuse a build from the same mode with `RAYNOTES_BENCH=true` and an unchanged
checkout. Set `CHROME` and `PLAYWRIGHT_MODULE` to point at other Chrome and Playwright
installations. Set `RAYNOTES_BENCH_AVD` and `RAYNOTES_BENCH_ADB_PORT` to select another compatible
AVD or emulator port. Set `RAYNOTES_BENCH_EMULATOR` for an alternate emulator executable. The
Android runner requires the box to have no other emulator running.

## Rebuild counts, traces and sizes

```sh
mise exec -- node tool/bench/web.mjs --mode debug --runs 1 --rates 1 \
  --output build/bench/rebuilds.json

mise exec -- node tool/bench/web.mjs --skip-build --runs 1 --rates 6 \
  --output build/bench/trace-run.json --trace build/bench/web-6x.trace.json.gz
node tool/bench/trace_summary.mjs build/bench/web-6x.trace.json.gz build/bench/trace-summary.json

mise exec -- bash tool/bench/sizes.sh build/bench/sizes.json
```

Open the uncompressed CDP trace in Chrome DevTools Performance. Search for
`raynotes-bench:<scenario>:start` and `raynotes-bench:<scenario>:end` in User Timing. The traced
trial is separate from the regular trials. The summary groups trace events and sampled Dart JS
functions by scenario. Trace event durations can overlap. The size runner builds without the benchmark define.
It records APK file sizes, the top Dart packages from each split APK's size analysis, and the
total size of all files in the web build. The gzip total sums the sizes of files compressed
individually at level 9.

## Compare two commits

Run both commits on the same box, with the same Flutter version, browser or AVD, and runner
settings. Save the first results outside the second checkout or give the files different names.

```sh
node tool/bench/compare.mjs docs/perf/baseline/web.json build/bench/web.json
node tool/bench/compare.mjs docs/perf/baseline/android.json build/bench/android.json
```

Each comparison cell shows the mean across trials and the range from the smallest trial to the
largest. For jank, the absolute delta is in percentage points. Debug comparisons use the
reported top 20 rebuild counts. A missing type may have fallen below that run's cutoff.

## Read the measurements

The `RAYNOTES_BENCH=true` build seeds 300 notes in 20 folders in a dedicated benchmark database.
Five notes contain about 2,000 words each, with headings, checked and unchecked items, and three
photos. A setup launch prepares the fixture. A new page or process then runs the suite from Dart
entry and writes one `RAYNOTES_BENCH` JSON line per scenario. Startup ends at the first rasterized
frame and at the first point when the All Notes row shows the fixture count and accepts a tap.
Chrome navigation timings and Android activity startup also include work before Dart entry.

Each row reports Flutter `FrameTiming` build, raster, and total-span percentiles. Jank means
total span above 16.7 ms or 33 ms. A scenario captures frames that begin inside its action window.
On Android, the harness waits for a later frame to rasterize before collecting the timings. The
200-character editor scenario applies one transaction per frame and includes the debounced
save. Android reports process RSS. Chrome reports JavaScript heap when
`performance.memory` is available. Debug rebuild counts exclude widgets on their initial build.
The Chrome debug run keeps touch and the same viewport size, with mobile viewport resizing
disabled to avoid Flutter's keyboard-inset assertion.
