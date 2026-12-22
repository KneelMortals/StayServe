#!/usr/bin/env bash
#
# Runs the app on the Pixel 8 emulator and walks through it.
#
# The walkthrough (integration_test/app_walkthrough_test.dart) signs in with a
# disposable account, opens the Messages section, the profile and the Help &
# Support thread and sends a message. The account is created before the run
# and deleted afterwards, so the production data stays untouched.
#
# Usage:
#   bash tools/run_android_emulator.sh                 # the student
#   bash tools/run_android_emulator.sh owner           # the owner
#   bash tools/run_android_emulator.sh admin           # the admin
#
# The report is written to build/android_emulator_report.txt.
set -uo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

ROLE="${1:-student}"
AVD="${STAYSERVE_AVD:-Pixel_8}"
PACKAGE="com.stayserve.stayserve"
PINCODE="${STAYSERVE_TEST_PINCODE:-226028}"
REPORT="$ROOT/build/android_emulator_report.txt"
LOG="$ROOT/build/android_emulator_run.log"
EMAIL="android-emu-$(date +%s)-$RANDOM@stayserve.test"
PASSWORD="StayServe-$(date +%s)-$RANDOM!"
ADMIN_EMAIL="android-admin-$(date +%s)-$RANDOM@stayserve.test"
ADMIN_PASSWORD="StayServe-$(date +%s)-$RANDOM!"

ANDROID_SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$ANDROID_SDK/platform-tools/adb"
EMULATOR="$ANDROID_SDK/emulator/emulator"

mkdir -p "$ROOT/build"
: > "$REPORT"
: > "$LOG"

# The build output has to lie outside the synchronised area of the
# Desktop — otherwise iCloud Drive marks the folder of the Flutter
# framework and the signing of it fails. See tools/prepare_build_dir.sh.
bash tools/prepare_build_dir.sh >> "$LOG" 2>&1 || true

log() {
  echo "$*" | tee -a "$REPORT"
}

cleanup() {
  log ""
  log "== the cleanup =="
  node tools/disposable_account.mjs delete --email "$EMAIL" >> "$REPORT" 2>&1 \
    || log "the disposable account could not be deleted: $EMAIL"
  node tools/disposable_account.mjs delete --email "$ADMIN_EMAIL" >> "$REPORT" 2>&1 \
    || log "the disposable administrator could not be deleted: $ADMIN_EMAIL"
}
trap cleanup EXIT

log "== the Pixel 8 walkthrough (role: $ROLE) =="

# ---------------------------------------------------------------------------
# 1. The emulator
#
# An emulator which is already running is used as it is; otherwise the named
# AVD is started.
# ---------------------------------------------------------------------------
SERIAL="$("$ADB" devices | awk '$2 == "device" && $1 ~ /^emulator-/ { print $1; exit }')"

if [ -z "$SERIAL" ]; then
  log "no running emulator — $AVD is started"
  # The DNS servers are passed explicitly: the slirp resolver of the
  # emulator forwards to the first resolver of the host, and when that one is
  # an IPv6 address of the local network it intermittently answers nothing —
  # the app then fails to resolve identitytoolkit.googleapis.com.
  nohup "$EMULATOR" -avd "$AVD" -no-snapshot-load -no-boot-anim \
    -dns-server 8.8.8.8,1.1.1.1 \
    > "$ROOT/build/android_emulator_boot.log" 2>&1 &

  # The emulator registers itself at the ADB server with a key. When the
  # server was started before the emulator, the device stays "offline" —
  # the server has to be restarted once, so it reads the key of the
  # emulator.
  sleep 5
  "$ADB" kill-server >> "$LOG" 2>&1 || true
  sleep 2
  "$ADB" start-server >> "$LOG" 2>&1 || true

  for _ in $(seq 1 120); do
    SERIAL="$("$ADB" devices | awk '$2 == "device" && $1 ~ /^emulator-/ { print $1; exit }')"
    [ -n "$SERIAL" ] && break
    sleep 5
  done
fi

if [ -z "$SERIAL" ]; then
  log "the emulator did not start — see build/android_emulator_boot.log"
  exit 1
fi
log "the emulator: $SERIAL"

# The device has to be READY, not only booted.
#
# The property sys.boot_completed is set early — while the package manager
# still starts. Installing an APK in that moment takes the device offline,
# and the whole walkthrough fails with "adb: device offline". The device is
# ready when the boot is finished, the package manager answers and the
# device stayed online for a few checks in a row.
READY=0
ONLINE=0
for _ in $(seq 1 120); do
  BOOTED="$("$ADB" -s "$SERIAL" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
  DEVBOOT="$("$ADB" -s "$SERIAL" shell getprop dev.bootcomplete 2>/dev/null | tr -d '\r')"
  PACKAGES="$("$ADB" -s "$SERIAL" shell service check package 2>/dev/null | tr -d '\r')"
  STATE="$("$ADB" devices | awk -v s="$SERIAL" '$1 == s { print $2; exit }')"

  if [ "$BOOTED" = "1" ] && [ "$DEVBOOT" = "1" ] && [[ "$PACKAGES" == *"found"* ]]; then
    ONLINE=$((ONLINE + 1))
    if [ "$ONLINE" -ge 3 ]; then
      READY=1
      break
    fi
  else
    ONLINE=0
  fi
  sleep 5
done

if [ "$READY" != "1" ]; then
  log "the emulator did not become ready — see build/android_emulator_boot.log"
  exit 1
fi
log "the system: $("$ADB" -s "$SERIAL" shell getprop ro.build.version.release | tr -d '\r')"

# The permission dialogs of Android are native and cannot be answered by the
# test — they are granted up front.
for permission in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION POST_NOTIFICATIONS; do
  "$ADB" -s "$SERIAL" shell pm grant "$PACKAGE" "android.permission.$permission" \
    >> "$LOG" 2>&1 || true
done

# The location of the emulator is set to a place inside the launch area
# (the pincode 226028) — the gate lets the app in when the fix is there.
"$ADB" -s "$SERIAL" emu geo fix 77.2167 28.6139 >> "$LOG" 2>&1 || true

# ---------------------------------------------------------------------------
# 2. The disposable account
# ---------------------------------------------------------------------------
log ""
log "== the disposable account =="
# The account is created with its role and — for a student and an owner —
# with a **verified** phone number. The server accepts only a phone-backed
# session as the proof of it, so the helper completes the challenge of a
# test number.
if ! node tools/disposable_account.mjs create --email "$EMAIL" --password "$PASSWORD" --role "$ROLE" >> "$LOG" 2>&1; then
  log "the disposable account could not be created — see $LOG."
  exit 1
fi
log "the account: $EMAIL"

# The administrator of the second half of the walkthrough: it answers the
# support message, and the user has to see the answer.
log ""
log "== the disposable administrator =="
if ! node tools/disposable_account.mjs create --email "$ADMIN_EMAIL" --password "$ADMIN_PASSWORD" --role admin >> "$LOG" 2>&1; then
  log "the disposable administrator could not be created — see $LOG."
  exit 1
fi
log "the administrator: $ADMIN_EMAIL"

# ---------------------------------------------------------------------------
# 3. The walkthrough
# ---------------------------------------------------------------------------
log ""
log "== the walkthrough =="
"$ADB" -s "$SERIAL" logcat -c >> "$LOG" 2>&1 || true

flutter pub get >> "$LOG" 2>&1 || log "the packages could not be fetched — see $LOG"

# The walkthrough needs an app which carries the test itself. It is built
# for the ABI of the device only — the universal APK is three times as big
# and its installation is the part which breaks the ADB connection of the
# emulator most often.
ABI="$("$ADB" -s "$SERIAL" shell getprop ro.product.cpu.abi 2>/dev/null | tr -d '\r')"
log "the ABI of the device: $ABI"

# The values of the walkthrough are compiled into the app — they are
# constants of the test, not arguments of the run.
DEFINES="--dart-define=STAYSERVE_TEST_EMAIL=$EMAIL"
DEFINES="$DEFINES --dart-define=STAYSERVE_TEST_PASSWORD=$PASSWORD"
DEFINES="$DEFINES --dart-define=STAYSERVE_TEST_PINCODE=$PINCODE"
DEFINES="$DEFINES --dart-define=STAYSERVE_TEST_ROLE=$ROLE"
DEFINES="$DEFINES --dart-define=STAYSERVE_ADMIN_EMAIL=$ADMIN_EMAIL"
DEFINES="$DEFINES --dart-define=STAYSERVE_ADMIN_PASSWORD=$ADMIN_PASSWORD"

flutter build apk --debug --split-per-abi \
  --target=integration_test/app_walkthrough_test.dart \
  $DEFINES >> "$LOG" 2>&1
if [ "$?" != "0" ]; then
  log "the app of the walkthrough could not be built — see $LOG"
  exit 1
fi

TEST_APK="$ROOT/build/app/outputs/flutter-apk/app-$ABI-debug.apk"
if [ ! -f "$TEST_APK" ]; then
  TEST_APK="$(ls "$ROOT"/build/app/outputs/flutter-apk/*debug.apk 2>/dev/null | head -1)"
fi
if [ ! -f "$TEST_APK" ]; then
  log "the app of the walkthrough could not be found — see $LOG"
  exit 1
fi

# The installation is done here and not by the Flutter tool: the connection
# of the emulator drops while a big APK is pushed, and the tool gives up
# after the first attempt. The retries make the run survive it.
#
# The app of the **previous** run is removed first: the release app is
# signed with the upload key and the app of the walkthrough with the debug
# key, so the installation fails with "INSTALL_FAILED_UPDATE_INCOMPATIBLE"
# when the release app is still on the device.
"$ADB" -s "$SERIAL" uninstall "$PACKAGE" >> "$LOG" 2>&1 || true

INSTALLED=0
for attempt in 1 2 3 4 5; do
  if "$ADB" -s "$SERIAL" install -r -t "$TEST_APK" >> "$LOG" 2>&1; then
    INSTALLED=1
    break
  fi
  log "the installation failed (attempt $attempt) — the device is waited for"
  sleep 15
  "$ADB" reconnect offline >> "$LOG" 2>&1 || true
  sleep 5
done

if [ "$INSTALLED" != "1" ]; then
  log "the app of the walkthrough could not be installed — see $LOG"
  exit 1
fi
log "the app of the walkthrough is installed"

flutter drive \
  --driver=test_driver/integration_test.dart \
  --use-application-binary="$TEST_APK" \
  -d "$SERIAL" \
  $DEFINES \
  >> "$LOG" 2>&1
STATUS=$?

# ---------------------------------------------------------------------------
# 4. The release app
#
# The walkthrough runs a **debug** app — it carries the test itself. The
# release build has to start on the device as well: a release build fails in
# ways a debug build does not (the tree shaking of the icons, the shrinking
# of the code, the rules of the manifest).
# ---------------------------------------------------------------------------
log ""
log "== the release app =="
RELEASE_APK="$ROOT/build/app/outputs/flutter-apk/app-$ABI-release.apk"
if [ ! -f "$RELEASE_APK" ]; then
  RELEASE_APK="$(ls "$ROOT"/build/app/outputs/flutter-apk/*"$ABI"*release*.apk 2>/dev/null | head -1)"
fi

if [ -z "$RELEASE_APK" ] || [ ! -f "$RELEASE_APK" ]; then
  log "the release app of the device is not there — the build is missing"
else
  # The debug app and the release app have different signatures, so the
  # debug app has to go before the release app can be installed.
  "$ADB" -s "$SERIAL" uninstall "$PACKAGE" >> "$LOG" 2>&1 || true

  if "$ADB" -s "$SERIAL" install -r "$RELEASE_APK" >> "$LOG" 2>&1; then
    log "the release app is installed: $(basename "$RELEASE_APK")"

    # The uninstall above took the permissions with it — they are granted
    # again, so the release app does not stop on a dialog of Android.
    for permission in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION POST_NOTIFICATIONS; do
      "$ADB" -s "$SERIAL" shell pm grant "$PACKAGE" "android.permission.$permission" \
        >> "$LOG" 2>&1 || true
    done

    "$ADB" -s "$SERIAL" logcat -c >> "$LOG" 2>&1 || true
    "$ADB" -s "$SERIAL" shell am start -n "$PACKAGE/.MainActivity" >> "$LOG" 2>&1
    sleep 25

    "$ADB" -s "$SERIAL" exec-out screencap -p > "$ROOT/build/android_emulator.png"
    log "a screenshot of the release app was written to build/android_emulator.png"

    ERRORS="$("$ADB" -s "$SERIAL" logcat -d -v brief 2>/dev/null \
      | grep -iE "FATAL EXCEPTION|E/flutter|AndroidRuntime.*$PACKAGE" \
      | head -20)"
    if [ -n "$ERRORS" ]; then
      log "the release app has errors in the log:"
      echo "$ERRORS" >> "$REPORT"
      STATUS=1
    else
      log "the release app starts without an error"
    fi
  else
    log "the release app could not be installed — see $LOG"
    STATUS=1
  fi
fi

log ""
log "== the result =="
log "the exit code of the walkthrough: $STATUS"

# ---------------------------------------------------------------------------
# 4. The log of the app and the crash reports
# ---------------------------------------------------------------------------
log ""
log "== the log of the app =="
# Only the lines of the app itself — the rest of the system is noise.
APP_PID="$("$ADB" -s "$SERIAL" shell pidof "$PACKAGE" 2>/dev/null | tr -d '\r')"
if [ -n "$APP_PID" ]; then
  log "the process of the app: $APP_PID"
  "$ADB" -s "$SERIAL" logcat -d -v brief --pid="$APP_PID" 2>/dev/null \
    | tail -300 >> "$REPORT"
else
  log "the app was not running — the whole log is written instead."
  "$ADB" -s "$SERIAL" logcat -d -v brief 2>/dev/null \
    | grep -iE "flutter|stayserve|AndroidRuntime|FATAL" \
    | tail -300 >> "$REPORT"
fi

log ""
log "== the crash reports =="
for report in ~/Library/Logs/DiagnosticReports/*stayserve*; do
  [ -e "$report" ] || continue
  log "--- $report"
  head -40 "$report" >> "$REPORT"
done

log ""
log "The full output is in $LOG"
exit $STATUS
