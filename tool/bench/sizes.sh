#!/usr/bin/env bash
set -euo pipefail

out="${1:-build/bench/sizes.json}"
work=build/bench/size-analysis
mkdir -p "$work"
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/android-sdk}}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
if "$ANDROID_HOME/platform-tools/adb" devices | grep -q '^emulator-'; then
  printf 'Stop the running emulators on this benchmark box before building.\n' >&2
  exit 1
fi

apk() {
  local log="$work/apk.log"
  if ! heavy flutter build apk --release "$@" >"$log" 2>&1; then
    cat "$log" >&2
    if ! grep -qi 'Gradle build daemon disappeared' "$log"; then return 1; fi
    heavy flutter build apk --release "$@" >"$log" 2>&1 || { cat "$log" >&2; return 1; }
  fi
  tail -5 "$log"
}

for pair in 'android-arm64 arm64-v8a' 'android-arm armeabi-v7a' 'android-x64 x86_64'; do
  read -r target abi <<<"$pair"
  analysis=$(mktemp -d "$work/$abi.XXXXXXXX")
  apk --split-per-abi --analyze-size --target-platform "$target" --code-size-directory "$analysis"
  cp build/app/outputs/flutter-apk/"app-$abi-release.apk" "$work/$abi.apk"
  report=$(sed -n 's/^A summary of your APK analysis can be found at: //p' "$work/apk.log")
  test -f "$report"
  cp "$report" "$analysis/apk-analysis.json"
  printf '%s\n' "$analysis/apk-analysis.json" >"$work/$abi.path"
done

apk
cp build/app/outputs/flutter-apk/app-release.apk "$work/universal.apk"
(cd android && ./gradlew --stop)
heavy flutter build web --release --output "$work/web"
node tool/bench/size_results.mjs "$work" "$out"
