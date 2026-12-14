#!/bin/sh
# The Palm OS variant (palmos/) lives here; the kindle-palmos checkout builds and ships it.
# This copies it over, with the shared display logic (navstate.lua) unchanged from the KOReader plugin.
# --check lists differences instead of copying.
#   tools/sync-palmos.sh [--check] [path to a kindle-palmos checkout]
cd "$(dirname "$0")/.." || exit 1
CHECK=; [ "$1" = --check ] && { CHECK=1; shift; }
DST=${1:-../kindle-palmos-repo}
[ -d "$DST/apps" ] || { echo "not a kindle-palmos checkout: $DST"; exit 1; }
rc=0
for pair in palmos/ride/ride.c:apps/Ride/ride.c palmos/ride/Makefile:apps/Ride/Makefile \
            palmos/ride/resource.h:apps/Ride/resource.h palmos/ride/resource.rcp:apps/Ride/resource.rcp \
            palmos/ride/icon_large.bmp:apps/Ride/icon_large.bmp palmos/ride/icon_large_x2.bmp:apps/Ride/icon_large_x2.bmp \
            palmos/helper/ride.sh:pumpkinos-kindle/ride.sh palmos/helper/ride.lua:pumpkinos-kindle/ride.lua \
            koreader/ridedisplay.koplugin/navstate.lua:pumpkinos-kindle/ride/navstate.lua \
            protocol/state.example.json:pumpkinos-kindle/ride/state.example.json \
            LICENSE:pumpkinos-kindle/ride/LICENSE; do
  from=${pair%:*}; to=$DST/${pair#*:}
  [ -f "$from" ] || { echo "missing: $from"; exit 1; }
  if [ -n "$CHECK" ]; then cmp -s "$from" "$to" && echo "same: ${pair#*:}" || { echo "DIFFERS: ${pair#*:}"; rc=1; }
  else cp "$from" "$to" && echo "copied: ${pair#*:}"; fi
done
exit $rc
