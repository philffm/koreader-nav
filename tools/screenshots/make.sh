#!/bin/sh
# Make the README screenshots with the real plugin, in KOReader's desktop build.
#
#   tools/screenshots/make.sh /path/to/KOReader.app
#
# KOReader for macOS: the "ota" nightly builds at https://github.com/koreader/koreader/releases/tag/ota
# (koreader-macos-11.0-arm64-…7z on Apple Silicon). On Linux, pass the extracted koreader folder instead.
set -eu
APP=${1:?usage: make.sh /path/to/KOReader.app}
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
OUT=$REPO/docs/screenshots
mkdir -p "$OUT"

if [ -d "$APP/Contents/koreader" ]; then KO=$APP/Contents/koreader; BIN=$APP/Contents/MacOS/koreader
else KO=$APP; BIN=$APP/reader.lua; fi
PLUGINS=$KO/plugins

# Install the plugin and the screenshot helper (removed again at the end).
rm -rf "$PLUGINS/ridedisplay.koplugin" "$PLUGINS/rdshots.koplugin"
cp -R "$REPO/koreader/ridedisplay.koplugin" "$HERE/rdshots.koplugin" "$PLUGINS/"
trap 'rm -rf "$PLUGINS/rdshots.koplugin"; [ -n "${SERVER:-}" ] && kill $SERVER 2>/dev/null; true' EXIT

# Window size in points: on a Retina Mac the screenshot has twice as many pixels,
# so 536 x 724 gives 1072 x 1448, a Kindle Paperwhite's screen.
W=${SHOT_W:-536}; H=${SHOT_H:-724}

shot() { # scene, file, width, height, rotation
    # ONLY="bike.png sos-sent.png" makes just those
    [ -z "${ONLY:-}" ] || case " $ONLY " in *" $2 "*) ;; *) return 0;; esac
    HOME_DIR=$(mktemp -d)
    cat > "$HOME_DIR/settings.reader.lua" <<LUA
return {
    ["quickstart_shown_version"] = 999999999,
    ["color_rendering"] = false,
    ["ridedisplay_host"] = "127.0.0.1",
    ["ridedisplay_port"] = ${PORT:-8766},
    ["ridedisplay_auto_open"] = false,
    ["ridedisplay_auto_night"] = true,
    ["ridedisplay_rider"] = "${RIDER:-race}",
    ["ridedisplay_rotation"] = $5,
${EXTRA:-}
    ["home_dir"] = "$HOME_DIR",
    ["lastdir"] = "$HOME_DIR",
}
LUA
    rm -f "$OUT/$2"
    python3 "$HERE/scenes.py" "$1" & SERVER=$!
    sleep 1
    (cd "$KO" && KO_HOME=$HOME_DIR RD_TAP="${6:-}" RD_WAIT="${7:-}" RD_SHOT="$OUT/$2" EMULATE_READER_W=$3 EMULATE_READER_H=$4 EMULATE_READER_DPI=300 \
        "$BIN" >"$HOME_DIR/log.txt" 2>&1) || { echo "KOReader failed for $2, log: $HOME_DIR/log.txt"; }
    kill $SERVER 2>/dev/null; wait $SERVER 2>/dev/null || true; SERVER=
    if [ -f "$OUT/$2" ]; then echo "made $OUT/$2"; else echo "NOT made: $2 (log: $HOME_DIR/log.txt)"; fi
}

shot nav       navigation.png $W $H 0
shot call      call.png       $W $H 0
shot message   message.png    $W $H 0
shot ready     ready.png      $W $H 0
shot podcast   podcast.png    $W $H 0
shot gmaps     google-maps.png $W $H 0
shot night     night.png      $W $H 0
shot docks     docks.png      $W $H 0
shot map       route.png      $W $H 0
shot nav       landscape.png  $W $H 1
shot map       arrow.png      $W $H 0 map
shot places    places.png     $W $H 0 places
shot queue     queue.png      $W $H 0 queue
shot docks     dock-ask.png   $W $H 0 dockask
shot docksmap  docks-map.png   $W $H 0
shot docksmap  docks-ask.png   $W $H 0 dockask/c3
shot docksarrow docks-arrow.png $W $H 0 map
shot arrived   arrived.png    $W $H 0
shot climb     climb.png      $W $H 0
shot long      long.png       $W $H 0
shot intl      intl.png       $W $H 0
shot cheer     cheer.png      $W $H 0 "" 6
shot strava    strava.png     $W $H 0
shot apps      apps.png       $W $H 0 apps
shot placeask  place-ask.png  $W $H 0 placeask
shot bike      bike.png       $W $H 0
shot bikepick  bike-picker.png $W $H 0 bike
shot bikemore  bike-more.png  $W $H 0
shot bikemore  bike-places.png $W $H 0 places/more
shot settings  settings.png   $W $H 0 settings
shot sosbutton sos-button.png $W $H 0
shot soscountdown sos-countdown.png $W $H 0
shot sossent   sos-sent.png   $W $H 0
(EXTRA='    ["ridedisplay_street_level"] = "main",'; shot map route-main.png $W $H 0)
(EXTRA='    ["ridedisplay_street_level"] = "off",'; shot map route-off.png $W $H 0)
shot bike      settings-screen.png $W $H 0 settings,settings/go/screen
shot settings  settings-phone.png  $W $H 0 settings,settings/go/connection
shot sosfailed sos-failed.png $W $H 0
(PORT=1; shot ready no-phone.png $W $H 0)
