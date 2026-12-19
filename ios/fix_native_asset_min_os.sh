#!/bin/sh
# Align MinimumOSVersion in Flutter native-asset framework Info.plists with the
# deployment target the binary was actually built for.
#
# Flutter 3.47 hard-codes the iOS version it passes to Dart build hooks and
# writes into native-asset framework Info.plists (targetIOSVersion = 13 in
# flutter_tools). dartcv4 >= 2.3.1 builds for a higher deployment target
# (pinned to 15.0 via hooks.user_defines in pubspec.yaml), so without this the
# embedded dartcv.framework declares MinimumOSVersion 13.0 while its binary's
# minos is 15.0, and App Store Connect rejects the upload.
#
# Only frameworks whose binary minos is higher than the plist value are
# raised to the binary's own minos.
set -eu

FW_DIR="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
[ -d "$FW_DIR" ] || exit 0

ver_gt() { # true if $1 > $2 (dotted versions)
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | head -n1)" = "$2" ]
}

for FW in "$FW_DIR"/*.framework; do
  PLIST="$FW/Info.plist"
  [ -f "$PLIST" ] || continue
  BID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST" 2>/dev/null || true)
  case "$BID" in io.flutter.flutter.native-assets.*) ;; *) continue ;; esac
  BIN="$FW/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
  [ -f "$BIN" ] || continue
  MINOS=$(xcrun otool -l "$BIN" | awk '/LC_BUILD_VERSION/ {f=1} f && $1 == "minos" {print $2; exit}')
  [ -n "$MINOS" ] || continue
  CUR=$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$PLIST" 2>/dev/null || echo "")
  if [ -z "$CUR" ] || ver_gt "$MINOS" "$CUR"; then
    if [ -z "$CUR" ]; then
      /usr/libexec/PlistBuddy -c "Add :MinimumOSVersion string $MINOS" "$PLIST"
    else
      /usr/libexec/PlistBuddy -c "Set :MinimumOSVersion $MINOS" "$PLIST"
    fi
    echo "note: $(basename "$FW"): MinimumOSVersion ${CUR:-unset} -> $MINOS (binary minos)"
    if [ "${CODE_SIGNING_ALLOWED:-YES}" != "NO" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
      /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" ${OTHER_CODE_SIGN_FLAGS:-} --preserve-metadata=identifier,entitlements,flags "$FW"
    fi
  fi
done
