# Raynotes release size

## Round 7 builds

Flutter 3.50.2 built every revision on the same box used for the [cold-start
runs](CURRENT.md#round-7-cold-start). The profile bundles contain the benchmark
driver. The Web release builds use `flutter build web --release` without the
driver. All sizes are bytes. Gzip uses `gzip -n -9`. Total JavaScript includes
`main.dart.js` and all its deferred parts.

| Revision | Profile `main.dart.js` | Release `main.dart.js` | Release main, gzip | Release JS total | Deferred parts |
| --- | ---: | ---: | ---: | ---: | ---: |
| v0.3.0 `7ff0726` | 16,628,446 | 5,293,871 | 1,561,591 | 5,293,871 | 0 |
| Round 5 `d469613` | 16,595,952 | 5,195,503 | 1,515,111 | 6,163,421 | 5 |
| Before localization `5355ac9` | 16,580,622 | 5,190,521 | 1,512,972 | 6,158,420 | 5 |
| Round 6 `d6de2f2` | 18,368,761 | 6,199,723 | 1,718,781 | 7,168,496 | 5 |
| Round 7 | 16,363,555 | 5,137,474 | 1,495,967 | 7,187,127 | 23 |

From round 6 to round 7, the main release bundle shrank by 1,062,249 bytes
(17.1%), or 222,814 bytes with gzip (13.0%). JavaScript across all chunks grew
by 18,631 bytes. English ships in the main bundle. Other app translations,
Flutter's translated controls and date data, and Settings load on demand.

Android release builds use `flutter build apk --release --split-per-abi`.
Gradle uses a 4 GiB heap and up to two workers on this box.

| Revision | ARM64 | ARMv7 | x86_64 |
| --- | ---: | ---: | ---: |
| v0.3.0 `7ff0726` | 26,056,830 | 24,676,220 | 27,488,857 |
| Round 5 `d469613` | 28,406,430 | 27,060,178 | 30,013,626 |
| Before localization `5355ac9` | 28,406,430 | 27,060,178 | 30,013,626 |
| Round 6 `d6de2f2` | 29,717,190 | 28,649,466 | 31,258,850 |
| Round 7 | 29,717,190 | 28,649,466 | 31,258,850 |

Round 7 kept the same split APK file lengths as round 6. Each split contains
a Dart snapshot with a different checksum.

## Android

| APK (bytes) | Before | After |
| --- | ---: | ---: |
| Universal download | 71,431,177 | 71,328,765 |
| ARM64 split | 26,056,830 | 25,954,418 |
| ARMv7 split | 24,676,220 | 24,573,804 |
| x86_64 split | 27,488,857 | 27,386,441 |
| ARM64 single-target analysis | 26,280,143 | 26,177,731 |
| ARMv7 single-target analysis | 24,953,043 | 24,850,631 |
| x86_64 single-target analysis | 27,734,761 | 27,632,349 |

The previous release offered only the universal APK. The baseline split sizes show what the old code would have produced. Choosing the new ARM64 APK saves 45,476,759 bytes (63.7%) against the old universal download. ARMv7 saves 46,857,373 bytes (65.6%). x86_64 devices use the universal download.

Flutter already enabled R8 and resource shrinking. Setting both explicitly left the universal APK at 71,431,177 bytes with identical ZIP entry checksums. No extra keep rules were needed. Compacting Inter then saved 102,412 bytes in the universal APK. Its size stayed the same after deferring the four web libraries.

On a clean x86_64 Android 15 emulator, the installed universal package directory used 71,472 KiB before and 71,376 KiB after. The installed x86_64 split used 28,560 KiB before and 28,464 KiB after. These are allocated blocks from `du -sk` immediately after a fresh install, including ART files and excluding user data. ARM hardware was not available for an installed-size measurement.

The release workflow builds both ARM APKs and the universal APK under the same signing environment. Its archive checks verify the asset manifest, Dart code and Flutter engine for each promised ABI. All three release-mode APKs built on the box had version code 3 and used the same debug fallback certificate. Production signing runs on a release tag.

On the emulator, the new universal APK launched, saved a note, reopened it, accepted more text and displayed its menu. See the [launch](size/android/launch.png), [reopened note](size/android/opened.png), [typed text](size/android/typed.png) and [menu](size/android/menu.png) screenshots.

The app has no dynamic `IconData` constructors. The release build reduced the Cupertino icon font from 257,628 to 11,080 bytes on Android and 10,872 on web. The Material icon font went from 1,645,184 to 2,644 and 2,396 bytes respectively.

## Web

| Release metric (bytes) | Before | After |
| --- | ---: | ---: |
| Full Flutter output | 48,246,963 | 48,030,714 |
| Extracted release ZIP | 48,246,963 | 30,349,553 |
| Release ZIP download | 16,427,215 | 10,256,624 |
| `main.dart.js` | 5,293,871 | 4,344,114 |
| `main.dart.js`, gzip | 1,554,558 | 1,277,425 |
| All fonts | 2,949,040 | 2,721,188 |
| Other files under `assets/` | 1,842,996 | 1,842,996 |
| Cold Chrome startup transfer | 9,971,339 | 8,793,727 |

Font metadata removal saved 227,852 bytes in the web assets. Loading PDF export, Markdown import, backup and the User Guide on demand removed 949,757 bytes from the initial JavaScript, or 277,133 bytes with gzip. The four extra files and their loader increased the full build by 11,604 bytes from the fonts-only stage. Deferring table edits raised the initial gzip size by 21 bytes, so the table tools stay in the editor.

| On-demand feature and import site | JavaScript bytes | Gzip bytes |
| --- | ---: | ---: |
| [PDF export](../../lib/ui/note_sharing.dart) | 951,793 | 276,923 |
| [Markdown parser](../../lib/ui/import_markdown.dart) | 4,246 | 1,667 |
| [User Guide](../../lib/ui/settings_screen.dart) | 2,682 | 1,412 |
| [Backup reader and writer](../../lib/ui/backup_actions.dart) | 2,642 | 1,307 |

The baseline and the new ZIP both reached a first frame in Chrome with 20 requests and zero failed requests. Chrome fetched all seven Inter faces and the Chromium CanvasKit engine. The four extra JavaScript files loaded only when used. From the extracted ZIP, Chrome exported a backup, opened the User Guide, imported a Markdown note, then downloaded its PDF. Text extraction recovered the note title and body.

The default build selects CanvasKit. The ZIP retains every CanvasKit variant and omits the unused Skwasm and Wimp files. This reduced the optimized ZIP from 16,324,591 to 10,256,624 bytes. Flutter emitted the following files before and after the changes.

| Engine in `canvaskit/` | JavaScript | Wasm | Symbols |
| --- | ---: | ---: | ---: |
| CanvasKit | 87,031 | 7,315,452 | 1,363,368 |
| Chromium CanvasKit | 86,270 | 5,463,539 | 1,242,746 |
| WebParagraph CanvasKit | 76,114 | 3,753,480 | 967,481 |
| Skwasm | 63,987 | 3,612,593 | 1,550,388 |
| Skwasm heavy | 64,100 | 5,232,730 | 1,682,276 |
| Wimp | 59,634 | 3,604,775 | 1,810,678 |

`flutter build web --release --wasm` failed. AppFlowy Editor's `platform_extension.dart` uses `universal_html` 2.3.0, which imports `dart:html`. The compiler produced no Wasm app to measure or launch in Chrome.

## Measurement

The baseline is commit `7ff0726`. Both builds use the repository lockfile, Flutter 3.50.2, release mode and the same Linux box. Sizes are bytes unless the table names another unit.

Flutter analyzes one Android target at a time. Run `flutter build apk --release --analyze-size --target-platform android-arm64` and repeat with `android-arm` and `android-x64`. Measure each output before starting the next build. For the universal APK, use `flutter build apk --release`. Measure shipping splits separately with `--split-per-abi`. Single-target analysis APKs still contain small JNI libraries for other architectures.

For web, run `flutter build web --release` into an empty output directory. Add file lengths for the build total and compress `main.dart.js` with gzip level 9. Test the ZIP from a local HTTP server with a fresh Chrome 151.0.7922.108 profile. Chrome DevTools Protocol reported encoded response lengths on the first screen. The local server sends uncompressed files. Flutter's CDN sets its own encoding.

The complete `mise run check` passed with 91 tests. Two live Worker tests skipped because the box had no Worker endpoint.

## Dependencies and fonts

Every direct package has a caller. The two packages without Dart imports are `cupertino_icons`, which supplies the font for `CupertinoIcons`, and `flutter_lints`, which supplies the analyzer configuration. The lock screen uses the app icon. PDF export reads the regular, bold, italic and bold italic Inter files by name.

All seven Inter faces retain every glyph and weight. The smaller fonts use OpenType `post` format 3 to omit PostScript glyph names. Compared with the originals, only the `post` table and the checksum in `head` differ. The character maps, outlines, hinting, metrics, shaping tables and license information are byte-identical.
