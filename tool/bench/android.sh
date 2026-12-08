#!/usr/bin/env bash
set -euo pipefail

mode=profile
runs=2
output=build/bench/android.json
build=true
while (( $# )); do
  case "$1" in
    --mode) mode="$2"; shift 2 ;;
    --runs) runs="$2"; shift 2 ;;
    --output) output="$2"; shift 2 ;;
    --skip-build) build=false; shift ;;
    *) printf 'Unknown argument: %s\n' "$1" >&2; exit 2 ;;
  esac
done
if [[ "$mode" != profile && "$mode" != debug ]] || [[ ! "$runs" =~ ^[1-9][0-9]*$ ]]; then
  printf 'Use --mode profile|debug and --runs N.\n' >&2
  exit 2
fi

export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/android-sdk}}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export LIBGL_ALWAYS_SOFTWARE=1
avd="${RAYNOTES_BENCH_AVD:-rn}"
port="${RAYNOTES_BENCH_ADB_PORT:-5580}"
emulator="${RAYNOTES_BENCH_EMULATOR:-$ANDROID_HOME/emulator/emulator}"
gpu="${RAYNOTES_BENCH_GPU:-swiftshader}"
adb_bin="$ANDROID_HOME/platform-tools/adb"
adb() { "$adb_bin" -s "emulator-$port" "$@"; }
package=com.amitray007.raynotes
activity="$package/.MainActivity"
work=$(mktemp -d)
emulator_pid=
logcat_pid=

cleanup() {
  if [[ -n "$logcat_pid" ]]; then kill "$logcat_pid" 2>/dev/null || true; fi
  if [[ -n "$emulator_pid" ]]; then
    adb emu kill >/dev/null 2>&1 || kill "$emulator_pid" 2>/dev/null || true
    wait "$emulator_pid" 2>/dev/null || true
    # ADB can still list the serial briefly after the emulator process exits.
    local deadline=$((SECONDS + 15))
    while "$adb_bin" devices | grep -q "^emulator-$port[[:space:]]"; do
      if (( SECONDS >= deadline )); then break; fi
      sleep 0.25
    done
  fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

show_emulator_errors() {
  grep -Ei '^\s*(warning|error|fatal)' "$work/emulator" | tail -20 >&2 || true
}

if [[ ! -x "$emulator" ]]; then
  printf 'Android emulator is not executable at %s. Set ANDROID_HOME or RAYNOTES_BENCH_EMULATOR.\n' \
    "$emulator" >&2
  exit 1
fi
if "$adb_bin" devices | grep -q '^emulator-'; then
  printf 'Stop the running emulators on this benchmark box before starting.\n' >&2
  exit 1
fi
if "$build"; then
  args=(flutter build apk "--$mode" --target-platform android-x64
    --dart-define=RAYNOTES_BENCH=true)
  if ! heavy "${args[@]}" >"$work/build" 2>&1; then
    cat "$work/build" >&2
    if ! grep -qi 'Gradle build daemon disappeared' "$work/build"; then exit 1; fi
    heavy "${args[@]}"
  else
    tail -5 "$work/build"
  fi
  (cd android && ./gradlew --stop)
fi

"$emulator" -version >"$work/emulator-version"
# Newer emulator builds can raise the requested RAM without -lowram.
"$emulator" -avd "$avd" -port "$port" -no-window -no-audio \
  -no-boot-anim -gpu "$gpu" -feature -Vulkan -lowram -memory 2048 -cores 2 -no-snapshot -read-only \
  >"$work/emulator" 2>&1 &
emulator_pid=$!
deadline=$((SECONDS + 180))
until [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; do
  if (( SECONDS > deadline )) || ! kill -0 "$emulator_pid" 2>/dev/null; then
    show_emulator_errors
    exit 1
  fi
  sleep 2
done
adb shell cat /proc/meminfo >"$work/guest-memory"
adb shell cat /sys/devices/system/cpu/online >"$work/guest-cpus"
read -r _ guest_ram_kib _ <"$work/guest-memory"
# The guest kernel reserves part of physical RAM before reporting MemTotal.
if [[ ! "$guest_ram_kib" =~ ^[1-9][0-9]*$ ]] ||
    (( guest_ram_kib < 2048 * 1024 * 9 / 10 || guest_ram_kib > 2048 * 1024 )) ||
    [[ "$(tr -d '\r\n' <"$work/guest-cpus")" != '0-1' ]]; then
  printf 'Expected two CPUs and 2 GiB RAM. Guest reports %s and %s CPUs.\n' \
    "$(head -1 "$work/guest-memory")" "$(cat "$work/guest-cpus")" >&2
  exit 1
fi
sleep 30
adb shell settings put global hide_error_dialogs 1
adb shell wm size 720x1600
adb shell wm density 280
adb install -r "build/app/outputs/flutter-apk/app-$mode.apk"
adb shell getprop ro.build.version.sdk >"$work/api"
adb shell getprop ro.product.cpu.abi >"$work/abi"
adb shell wm size >"$work/size"
adb shell wm density >"$work/density"
flutter --version --machine >"$work/flutter.json"

capture() {
  adb logcat -c
  "$adb_bin" -s "emulator-$port" logcat -v brief flutter:I '*:S' >"$1" &
  logcat_pid=$!
}
end_capture() {
  kill "$logcat_pid" 2>/dev/null || true
  wait "$logcat_pid" 2>/dev/null || true
  logcat_pid=
}
app_pid() {
  local pid deadline=$((SECONDS + 10))
  until pid=$(adb shell pidof -s "$package" | tr -d '\r') && [[ "$pid" =~ ^[0-9]+$ ]]; do
    if (( SECONDS >= deadline )); then
      printf 'Could not find the running Raynotes process.\n' >&2
      return 1
    fi
    sleep 0.2
  done
  printf '%s\n' "$pid"
}
log_prefix() { printf '\\( *%s\\): RAYNOTES_BENCH' "$1"; }
wait_for() {
  local event="$1" log="$2" prefix="$3" deadline=$((SECONDS + 360))
  until grep -Eq "$prefix \{\"event\":\"$event\"" "$log"; do
    if (( SECONDS > deadline )) || ! kill -0 "$emulator_pid" 2>/dev/null ||
        grep -Eq "$prefix \{\"event\":\"error\"" "$log"; then
      grep -E 'RAYNOTES_BENCH|rendering backend' "$log" | tail -24 >&2 || true
      show_emulator_errors
      printf 'Android benchmark did not reach %s.\n' "$event" >&2
      return 1
    fi
    sleep 0.4
  done
}

for (( run=1; run<=runs; run++ )); do
  printf '\nAndroid %s run %d\n' "$mode" "$run" >&2
  adb shell pm clear "$package"
  capture "$work/seed-$run"
  adb shell am start -n "$activity" || { show_emulator_errors; exit 1; }
  seed_pid=$(app_pid)
  seed_prefix=$(log_prefix "$seed_pid")
  wait_for fixture "$work/seed-$run" "$seed_prefix"
  grep -Eq "$seed_prefix .*\"seeded\":true" "$work/seed-$run"
  adb shell am force-stop "$package"
  end_capture

  capture "$work/time-$run.log"
  adb shell am start -W -n "$activity" | tee "$work/am-$run"
  grep -q 'Status: ok' "$work/am-$run"
  timed_pid=$(app_pid)
  timed_prefix=$(log_prefix "$timed_pid")
  wait_for done "$work/time-$run.log" "$timed_prefix"
  adb shell dumpsys meminfo "$package" >"$work/memory-$run"
  adb shell am force-stop "$package"
  end_capture
  # Keep only the timed process if the log buffer contains another launch.
  grep -E "$timed_prefix" "$work/time-$run.log" >"$work/filtered-$run.log"
  mv "$work/filtered-$run.log" "$work/time-$run.log"
done

node tool/bench/android_results.mjs "$work" "$output" "$mode" "$runs" "$avd" "$gpu"
