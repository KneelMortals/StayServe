#!/usr/bin/env bash
#
# Makes the Xcode build of StayServe quiet.
#
# ## What it does
#
# Xcode reads the file `ios/Flutter/XcodeWarnings.xcconfig` for every
# build and applies it to **all** targets — including the Swift packages of
# the Flutter plugins, which ignore the settings of the project and of the
# workspace. Without it the issue navigator of Xcode shows hundreds of
# issues after a `flutter build ios` (409 "stale file" warnings) and the
# deprecation warnings of the plugins (22 in Swift, 10 in Objective-C).
#
# The file is registered twice:
#
# 1. as the user default `OverridingXCConfigPath` of Xcode — that one
#    survives a restart of the machine and needs no further action,
# 2. as the environment variable `XCODE_XCCONFIG_FILE` of the session —
#    that one is the fallback for the command line builds
#    (`xcodebuild`, `flutter build ios`).
#
# ## The usage
#
#     bash tools/enable_quiet_xcode_builds.sh              # switch it on
#     bash tools/enable_quiet_xcode_builds.sh --check      # report the state
#     bash tools/enable_quiet_xcode_builds.sh --disable    # switch it off
#
# ## What the user has to do
#
# Quit Xcode and open it again after switching the setting on — the build
# service of Xcode reads the environment when it starts.
#
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
XCCONFIG="$REPO/ios/Flutter/XcodeWarnings.xcconfig"
DOMAIN="com.apple.dt.Xcode"
KEY="OverridingXCConfigPath"

if [ ! -f "$XCCONFIG" ]; then
  echo "The file $XCCONFIG is missing." >&2
  exit 1
fi

case "${1:-enable}" in
  enable|--enable)
    defaults write "$DOMAIN" "$KEY" -string "$XCCONFIG"
    launchctl setenv XCODE_XCCONFIG_FILE "$XCCONFIG"
    echo "The quiet build is switched on:"
    echo "  the user default $KEY = $XCCONFIG"
    echo "  the environment variable XCODE_XCCONFIG_FILE = $XCCONFIG"
    echo
    echo "Quit Xcode and open it again — its build service reads the setting"
    echo "when it starts."
    ;;
  check|--check)
    current="$(defaults read "$DOMAIN" "$KEY" 2>/dev/null || true)"
    session="$(launchctl getenv XCODE_XCCONFIG_FILE 2>/dev/null || true)"
    echo "the user default $KEY = ${current:-<not set>}"
    echo "the environment variable XCODE_XCCONFIG_FILE = ${session:-<not set>}"
    if [ "${current:-}" = "$XCCONFIG" ] || [ "${session:-}" = "$XCCONFIG" ]; then
      echo "the state is: switched on"
    else
      echo "the state is: switched off"
    fi
    ;;
  disable|--disable)
    defaults delete "$DOMAIN" "$KEY" 2>/dev/null || true
    launchctl unsetenv XCODE_XCCONFIG_FILE 2>/dev/null || true
    echo "The quiet build is switched off. Quit Xcode and open it again."
    ;;
  *)
    echo "usage: $0 [enable|--check|--disable]" >&2
    exit 2
    ;;
esac
