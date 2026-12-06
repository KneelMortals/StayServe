#!/usr/bin/env bash
#
# Moves the build output of the project out of the folder of the project.
#
# ## Why this is needed
#
# The project lies in `~/Desktop`, and the Desktop is synchronised by iCloud
# Drive. The file provider of iCloud marks every **folder** it creates inside
# the synchronised area with the attribute `com.apple.FinderInfo`.
#
# The Flutter tool copies the Flutter framework into
# `build/ios/Debug-iphonesimulator/Flutter.framework` and signs it. A
# framework is a **bundle** — it has an Info.plist — and `codesign` refuses a
# bundle whose folder carries the Finder information:
#
#     resource fork, Finder information, or similar detritus not allowed
#
# The Flutter tool removes the attributes of the **binary**, but not of the
# **folder** around it — so the build fails with the unhelpful message
# "Uncategorized (Xcode): Exited with status code 255". The real reason is
# only visible in the log of the tool.
#
# Removing the attribute by hand does not help: the file provider adds it
# again within a few seconds. The only durable way is to build outside the
# synchronised area.
#
# ## What the script does
#
# It replaces the `build` folder of the project with a **link** to a folder
# outside the synchronised area:
#
#     build -> ~/Library/Application Support/StayServe/build
#
# Everything keeps working as before — `flutter build`, `flutter drive` and
# the scripts of the project all use the path `build`, and the link leads
# them to the real folder. Only the place of the output changes.
#
# The link is not part of the repository — the `build` folder is ignored by
# git anyway.
#
# ## Usage
#
#   bash tools/prepare_build_dir.sh            # prepare the folder
#   bash tools/prepare_build_dir.sh --check    # only report the state
set -uo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

# The place of the output outside the synchronised area.
TARGET="${STAYSERVE_BUILD_DIR:-$HOME/Library/Application Support/StayServe/build}"

CHECK_ONLY=0
if [ "${1:-}" = "--check" ]; then
  CHECK_ONLY=1
fi

report() {
  echo "$*"
}

# Is the folder inside an area which iCloud Drive synchronises?
#
# The file provider marks such an area with the domain id of the provider.
in_synced_area() {
  local folder="$1"
  while [ "$folder" != "/" ] && [ -n "$folder" ]; do
    if xattr -p com.apple.file-provider-domain-id "$folder" 2>/dev/null | grep -q .; then
      return 0
    fi
    folder="$(dirname "$folder")"
  done
  return 1
}

# The marker of the file provider on the folders it creates.
has_provider_marker() {
  xattr -p com.apple.fileprovider.fpfs#P "$1" > /dev/null 2>&1
}

if [ -L "$ROOT/build" ]; then
  report "the build folder is already a link:"
  report "  build -> $(readlink "$ROOT/build")"
  exit 0
fi

if [ "$CHECK_ONLY" = "1" ]; then
  if in_synced_area "$ROOT"; then
    report "the project lies in a synchronised area — the build folder has to be moved out of it."
  else
    report "the project does not lie in a synchronised area — the build folder can stay where it is."
  fi
  exit 0
fi

# Without a synchronised area there is nothing to do.
if ! in_synced_area "$ROOT"; then
  report "the project does not lie in a synchronised area — the build folder stays where it is."
  exit 0
fi

report "the project lies in a synchronised area (iCloud Drive)."

mkdir -p "$TARGET"
TARGET="$(cd "$TARGET" && pwd -P)"

# The old output moves along, so nothing has to be built again.
if [ -d "$ROOT/build" ]; then
  report "the old output moves to $TARGET ..."
  rsync -a --delete "$ROOT/build/" "$TARGET/" 2>/dev/null     || cp -R "$ROOT/build/." "$TARGET/" 2>/dev/null     || true
  rm -rf "$ROOT/build"
fi

ln -s "$TARGET" "$ROOT/build"
report "the build folder is now a link:"
report "  build -> $TARGET"
report ""
report "The output of the builds is outside the synchronised area — the iOS"
report "build signs the framework again and succeeds."
