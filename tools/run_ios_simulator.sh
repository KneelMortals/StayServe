#!/usr/bin/env bash
#
# Runs the app on the iOS simulator and walks through it.
#
# The walkthrough (integration_test/app_walkthrough_test.dart) signs in with a
# disposable account, visits every page of the role, opens the Messages
# section, Notifications, the profile and the Help & Support thread and sends
# a message. A disposable administrator answers the message. The accounts are
# created before the run and deleted afterwards, so the production data stays
# untouched.
#
# Usage:
#   bash tools/run_ios_simulator.sh                 # the student
#   bash tools/run_ios_simulator.sh owner           # the owner
#   bash tools/run_ios_simulator.sh admin           # the admin
#
# The report is written to build/ios_simulator_report.txt.
set -uo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

ROLE="${1:-student}"
BUNDLE_ID="com.stayserve.stayserve"
PINCODE="${STAYSERVE_TEST_PINCODE:-226028}"
REPORT="$ROOT/build/ios_simulator_report.txt"
LOG="$ROOT/build/ios_simulator_run.log"
EMAIL="ios-sim-$(date +%s)-$RANDOM@stayserve.test"
PASSWORD="StayServe-$(date +%s)-$RANDOM!"
ADMIN_EMAIL="ios-admin-$(date +%s)-$RANDOM@stayserve.test"
ADMIN_PASSWORD="StayServe-$(date +%s)-$RANDOM!"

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

log "== the iOS simulator walkthrough (role: $ROLE) =="

# ---------------------------------------------------------------------------
# 0. The network
#
# The build fetches the Swift packages of the plugins. When the name
# resolution of the machine is broken, that fails before the app is built —
# so the script says it right away.
# ---------------------------------------------------------------------------
if ! curl -s -o /dev/null --max-time 10 https://identitytoolkit.googleapis.com; then
  log "The name resolution does not work — the build may fail to fetch the packages."
  log "Fix it in the network settings of the machine, or export a proxy:"
  log "  export HTTPS_PROXY=http://127.0.0.1:8899"
fi

# ---------------------------------------------------------------------------
# 1. The simulator
# ---------------------------------------------------------------------------
UDID="$(python3 - <<'PY'
import json
import subprocess

devices = json.loads(
    subprocess.run(
        ['xcrun', 'simctl', 'list', 'devices', 'available', '-j'],
        capture_output=True,
        text=True,
        check=True,
    ).stdout
)

candidates = []
for runtime, entries in devices.get('devices', {}).items():
    if 'iOS' not in runtime:
        continue
    for device in entries:
        if not device.get('isAvailable'):
            continue
        name = device.get('name', '')
        if not name.startswith('iPhone'):
            continue
        candidates.append((device.get('state') == 'Booted', name, device['udid']))

if not candidates:
    raise SystemExit('no iPhone simulator found')

# A booted one first, then the newest name (the bigger numbers are newer).
candidates.sort(key=lambda item: (not item[0], item[1]))
print(candidates[0][2])
PY
)"

if [ -z "$UDID" ]; then
  log "No iPhone simulator is installed."
  exit 1
fi
log "the simulator: $UDID"

xcrun simctl boot "$UDID" >> "$LOG" 2>&1 || true
xcrun simctl bootstatus "$UDID" -b >> "$LOG" 2>&1 || true

# The location permission is granted up front: the native dialog of iOS
# cannot be answered by the test and would block the walkthrough.
xcrun simctl privacy "$UDID" grant location "$BUNDLE_ID" >> "$LOG" 2>&1 || true

# The keychain of the simulator is emptied: the session of the previous run
# lives in it and would survive the installation of the app. The app would
# then restore a session which belongs to an account of the previous run —
# the account was deleted at the end of that run, so the profile could not
# be read and the walkthrough would never reach the login screen.
xcrun simctl keychain "$UDID" reset >> "$LOG" 2>&1 || true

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
  log "The disposable account could not be created — see $LOG."
  exit 1
fi
log "the account: $EMAIL"

# The administrator of the second half of the walkthrough: it answers the
# support message, and the user has to see the answer. The administrator is
# also the account under test when the role is "admin".
log ""
log "== the disposable administrator =="
if ! node tools/disposable_account.mjs create --email "$ADMIN_EMAIL" --password "$ADMIN_PASSWORD" --role admin >> "$LOG" 2>&1; then
  log "The disposable administrator could not be created — see $LOG."
  exit 1
fi
log "the administrator: $ADMIN_EMAIL"

# ---------------------------------------------------------------------------
# 3. The walkthrough
# ---------------------------------------------------------------------------
log ""
log "== the walkthrough =="
flutter pub get >> "$LOG" 2>&1 || log "the packages could not be fetched — see $LOG"

flutter drive \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/app_walkthrough_test.dart \
  -d "$UDID" \
  --dart-define=STAYSERVE_TEST_EMAIL="$EMAIL" \
  --dart-define=STAYSERVE_TEST_PASSWORD="$PASSWORD" \
  --dart-define=STAYSERVE_TEST_PINCODE="$PINCODE" \
  --dart-define=STAYSERVE_TEST_ROLE="$ROLE" \
  --dart-define=STAYSERVE_ADMIN_EMAIL="$ADMIN_EMAIL" \
  --dart-define=STAYSERVE_ADMIN_PASSWORD="$ADMIN_PASSWORD" \
  >> "$LOG" 2>&1
STATUS=$?

# The way out when the build itself fails (a package which cannot be
# resolved, for example): the app is built, installed and started, so the
# log of the app still shows what happens on the simulator.
if [ "$STATUS" != "0" ]; then
  log ""
  log "== the walkthrough failed — the app is started by hand =="
  flutter build ios --simulator --debug >> "$LOG" 2>&1
  if [ -d "$ROOT/build/ios/iphonesimulator/Runner.app" ]; then
    xcrun simctl install "$UDID" "$ROOT/build/ios/iphonesimulator/Runner.app" >> "$LOG" 2>&1
    xcrun simctl launch "$UDID" "$BUNDLE_ID" >> "$LOG" 2>&1
    sleep 20
    xcrun simctl io "$UDID" screenshot "$ROOT/build/ios_simulator.png" >> "$LOG" 2>&1
    log "the app was started and a screenshot was written to build/ios_simulator.png"
  else
    log "the app could not be built — see $LOG"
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
xcrun simctl spawn "$UDID" log show --last 15m --style compact \
  --predicate 'process == "Runner"' 2>/dev/null \
  | grep -viE "^Timestamp|^Filtering|^Skipping" \
  | tail -300 >> "$REPORT"

log ""
log "== the crash reports =="
for report in ~/Library/Logs/DiagnosticReports/Runner*.ips; do
  [ -e "$report" ] || continue
  log "--- $report"
  head -40 "$report" >> "$REPORT"
done

log ""
log "The full output is in $LOG"
exit $STATUS
