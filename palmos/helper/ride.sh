#!/bin/sh
# ride.sh: the Ride app's helper (started by run.sh): a bike display for Velin, the phone app of
# velin-nav. While PALM/Ride/active exists it asks the phone every 2 s and writes PALM/Ride/model (ride.lua).
#   PALM/Ride/config    two lines: phone address (empty: the hotspot's gateway), pairing code. Left empty, what
#                       KOReader's Velin plugin was given is used (its settings are only read)
#   PALM/Ride/request   commands from the app, one a line: media/toggle, call/answer, place/7, skip/7 ...
# Meanwhile "Lock after" is held off (the screen must not lock on a ride); it is put back afterwards.
cd "$(dirname "$0")"
D=./vfs/app_card/PALM/Ride
A=./vfs/app_card/PALM/autolock
T=/tmp/ride
mkdir -p "$D" $T
restore() {
  [ -f "$D/autolock.saved" ] && { cp "$D/autolock.saved" "$A"; rm -f "$D/autolock.saved"; }
}
KO=${KOSETTINGS:-/mnt/us/koreader/settings.reader.lua}
ko() { sed -n "s/^ *\[\"ridedisplay_$1\"\] = \"\{0,1\}\([A-Za-z0-9.:-]*\)\"\{0,1\},.*/\1/p" "$KO" 2>/dev/null | head -n 1; }
publish() {  # publish the model in $T/model if it says something new
  cmp -s $T/model "$D/model" || { cp $T/model "$D/model.new" && mv "$D/model.new" "$D/model"; }
}
rm -f "$D/active" "$D/request" "$D/model"; restore
host= code= seq= last=0 skip= was= lvl= lastlvl= ui= uiuntil=0 ask= askuntil=0   # ui: the list that is open (places, apps), ask: a place being asked about
while :; do
  if [ ! -f "$D/active" ]; then
    [ -n "$was" ] && { restore; was=; rm -f "$D/model" $T/state; seq=; }
    sleep 2; continue
  fi
  was=1
  if [ -s "$A" ] && [ "$(cat "$A")" != 0 ]; then cp "$A" "$D/autolock.saved"; echo 0 > "$A"; fi
  host=$(sed -n 1p "$D/config" 2>/dev/null); code=$(sed -n 2p "$D/config" 2>/dev/null | tr -cd 0-9)
  [ -n "$code" ] || code=$(ko code)
  [ -n "$host" ] || host=$(ko host)
  [ -n "$host" ] || host=$(lua ./ride.lua gateway < /proc/net/route 2>/dev/null)
  case $host in *[!A-Za-z0-9.:-]*) host=;; *:*) ;; ?*) host=$host:8765;; esac
  lvl=$(tr -cd a-z < "$D/streets" 2>/dev/null)   # all, main or off: a tap on the map changes it
  [ "$lvl" = "$lastlvl" ] || { lastlvl=$lvl; seq=; }
  now=$(date +%s)
  [ -n "$ui" ] && [ "$now" -ge "$uiuntil" ] && ui=
  [ -n "$ask" ] && [ "$now" -ge "$askuntil" ] && ask=
  if [ -s "$D/request" ]; then
    mv "$D/request" $T/request
    while read -r cmd; do
      case $cmd in
        ''|*[!A-Za-z0-9/_.-]*) ;;
        skip/*) skip=${cmd#skip/}; ask=; seq= ;;
        ui/places) if [ "$ui" = places ]; then ui=; else ui=places; uiuntil=$((now + 30)); [ -n "$host" ] && curl -s -m 3 -o /dev/null -X POST -H "X-RideLink-Code: $code" "http://$host/places"; fi; seq= ;;
        ui/apps) if [ "$ui" = apps ]; then ui=; else ui=apps; uiuntil=$((now + 30)); fi; seq= ;;
        ui/ask/*) ask=${cmd#ui/ask/}; askuntil=$((now + 20)); ui=; seq= ;;
        ui/queue) if [ "$ui" = queue ]; then ui=; else ui=queue; uiuntil=$((now + 30)); fi; seq= ;;
        media/queue/*) ui=; [ -n "$host" ] && curl -s -m 3 -o /dev/null -X POST -H "X-RideLink-Code: $code" "http://$host/$cmd"; seq= ;;
        ui/dockask/*) ask=d:${cmd#ui/dockask/}; askuntil=$((now + 20)); ui=; seq= ;;
        place/*|app/*|dock/*) ask=; ui=; [ -n "$host" ] && curl -s -m 3 -o /dev/null -X POST -H "X-RideLink-Code: $code" "http://$host/$cmd"; seq= ;;
        *) [ -n "$host" ] && curl -s -m 3 -o /dev/null -X POST -H "X-RideLink-Code: $code" "http://$host/$cmd"; seq= ;;
      esac
    done < $T/request
  fi
  status=000
  q=; case $lvl in all|main) q=map=1;; esac   # off unless chosen: do not ask for streets
  [ -n "$seq" ] && q="${q:+$q&}since=$seq"
  [ -n "$host" ] && status=$(curl -s -m 3 -H "X-RideLink-Code: $code" -o $T/new -w '%{http_code}' "http://$host/state${q:+?$q}")
  now=$(date +%s)
  if [ "$status" = 200 ]; then
    last=$now
    if ! grep -q '"same": *true' $T/new; then
      cp $T/new $T/state
      seq=$(sed -n 's/.*"seq": *\([0-9]*\).*/\1/p' $T/new | head -n 1)
    fi
    lua ./ride.lua model $T/state 0 "$skip" "$ui" "$ask" "$lvl" > $T/model 2>>./ride.log && publish
  else
    seq=
    if [ "$status" = 401 ]; then lua ./ride.lua error "Set the pairing code shown in Velin: Setup." > $T/model && publish
    elif [ -s $T/state ] && [ $((now - last)) -lt 600 ]; then
      [ $((now - last)) -ge 20 ] && lua ./ride.lua model $T/state $((now - last)) "$skip" "$ui" "$ask" "$lvl" > $T/model && publish
    elif [ -z "$host" ]; then lua ./ride.lua error "Join the phone's hotspot." > $T/model && publish
    else lua ./ride.lua error "Can't reach Velin. Is it on, and the Kindle on its hotspot?" > $T/model && publish
    fi
  fi
  nap=2; [ "$(sed -n 1p $T/model 2>/dev/null)" = "mode|sos" ] && nap=1   # the countdown counts seconds
  sleep $nap
done
