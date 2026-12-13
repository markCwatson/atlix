#!/bin/sh
# "Car Info.plist" build phase (Runner target, after Thin Binary).
# Reads Flutter's DART_DEFINES (base64, comma-separated) and edits the built
# Info.plist before code signing:
#   - MBXAccessToken = MAPBOX_PUBLIC_TOKEN (from --dart-define-from-file=.env),
#     so the CarPlay map has a token without the phone app ever running.
#   - Removes the CarPlay scene unless CARPLAY_ENABLED=true, so store builds
#     declare no CarPlay scene until Apple approves the entitlement.
# See docs/carplay-android-auto.md.
set -e
PLIST="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
[ -f "$PLIST" ] || exit 0
TOKEN=""
CAR=false
OLDIFS=$IFS
IFS=','
for d in $DART_DEFINES; do
  kv=$(printf '%s' "$d" | base64 --decode 2>/dev/null || printf '%s' "$d" | base64 -D 2>/dev/null || true)
  case "$kv" in
    MAPBOX_PUBLIC_TOKEN=*) TOKEN=$(printf '%s' "$kv" | sed 's/^MAPBOX_PUBLIC_TOKEN=//') ;;
    CARPLAY_ENABLED=true) CAR=true ;;
  esac
done
IFS=$OLDIFS
PB=/usr/libexec/PlistBuddy
$PB -c "Delete :MBXAccessToken" "$PLIST" >/dev/null 2>&1 || true
if [ -n "$TOKEN" ]; then
  $PB -c "Add :MBXAccessToken string $TOKEN" "$PLIST"
fi
if [ "$CAR" != true ]; then
  $PB -c "Delete :UIApplicationSceneManifest:UISceneConfigurations:CPTemplateApplicationSceneSessionRoleApplication" "$PLIST" >/dev/null 2>&1 || true
  echo "CarPlay scene removed (CARPLAY_ENABLED not set)"
else
  echo "CarPlay scene kept (CARPLAY_ENABLED=true)"
fi
