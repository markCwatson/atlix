#!/usr/bin/env bash
# Daily cron job for the Atlix Outdoors VPS to cache the ISS (NORAD 25544) TLE
# as a static file served read-only by nginx at:
#   https://atlixoutdoors.com/api/sky/iss.tle
#
# Recommended crontab (run twice daily at 04:15 and 16:15 UTC):
#   15 4,16 * * * /opt/atlix/tools/sky/fetch_iss_tle.sh >> /var/log/atlix-iss-tle.log 2>&1
#
# Recommended nginx location block (read-only static file, rate-limited):
#   location = /api/sky/iss.tle {
#       alias /var/www/atlixoutdoors/api/sky/iss.tle;
#       default_type text/plain;
#       add_header Cache-Control "public, max-age=3600";
#       limit_req zone=atlix_api burst=10 nodelay;
#       limit_except GET HEAD { deny all; }
#   }

set -euo pipefail

DEST="${ISS_TLE_DEST:-/var/www/atlixoutdoors/api/sky/iss.tle}"
URL="https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=TLE"
TMP="$(mktemp "${DEST}.tmp.XXXXXX")"

cleanup() { rm -f "$TMP"; }
trap cleanup EXIT

mkdir -p "$(dirname "$DEST")"

if ! curl -fsSL --max-time 15 --retry 2 "$URL" -o "$TMP"; then
  echo "$(date -u +%FT%TZ) ERROR: CelesTrak fetch failed; keeping previous $DEST" >&2
  exit 1
fi

# Strip CR and validate 3-line TLE for NORAD 25544
tr -d '\r' < "$TMP" > "${TMP}.clean"
mv "${TMP}.clean" "$TMP"

LINE1="$(grep -E '^1 25544' "$TMP" | head -n 1 || true)"
LINE2="$(grep -E '^2 25544' "$TMP" | head -n 1 || true)"

if [ "${#LINE1}" -lt 68 ] || [ "${#LINE2}" -lt 68 ]; then
  echo "$(date -u +%FT%TZ) ERROR: Invalid TLE payload; keeping previous $DEST" >&2
  exit 1
fi

chmod 0644 "$TMP"
mv -f "$TMP" "$DEST"
echo "$(date -u +%FT%TZ) OK: Updated $DEST (epoch $(echo "$LINE1" | awk '{print $4}'))"
