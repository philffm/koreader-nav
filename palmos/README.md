# Velin on Palm OS (Kindle, PumpkinOS)

The third way to show the ride: as an app in [kindle-palmos](https://github.com/philffm/kindle-palmos),
Palm OS on a jailbroken Kindle. Same phone app, same state, same display logic as the KOReader plugin.

| Part | What it is |
|---|---|
| `ride/` | The **Ride** app, in C for PumpkinOS: draws the lines of `PALM/Ride/model` and writes taps to `PALM/Ride/request`. |
| `helper/ride.sh` | Started by the system while the app is open. Asks the phone every 2 s (`GET /state`), sends commands (`POST`), holds off "Lock after" during a ride. |
| `helper/ride.lua` | Turns the phone's JSON into the lines the app draws, through `koreader/ridedisplay.koplugin/navstate.lua`. |

**One source for the display logic.** `navstate.lua` is not copied into this folder: it is the file
in the KOReader plugin. `tools/sync-palmos.sh` copies it, together with these files, into a
kindle-palmos checkout (`--check` shows what differs).

**Who owns what.** This repository is the source: the phone's state format (`protocol/`), the display
logic (`navstate.lua`) and the Palm files here. kindle-palmos only receives copies, through
`tools/sync-palmos.sh`; do not edit `apps/Ride`, `pumpkinos-kindle/ride.*` or `ride/navstate.lua` there.
CI runs the display tests and a compile check on every push, and an informational job that runs
`sync-palmos.sh --check` against kindle-palmos (it fails while the copy is behind).
Layers, from the phone down: state JSON -> `navstate.lua` (pure, tested, shared) -> a renderer per device
(`ridescreen.lua` on KOReader; `helper/ride.lua` writes text lines, `ride/ride.c` draws them).
A new display field therefore needs: the phone, `navstate.lua` with a test, then each renderer that shows it.

**Building** needs the kindle-palmos tree (PumpkinOS, the toolchain, `common.mak`). It does not build from
this repository alone. The finished app is `Ride.prc`, one of the apps in kindle-palmos's built-in store.

**State of this variant**
- The files here are a copy of what kindle-palmos 0.45 ships, with the names changed from RideLink to Velin.
  kindle-palmos still builds from its own copy until you run `tools/sync-palmos.sh` there.
- **My bike** is in: the chip on the Ready screen, the picker (my bike / shared, the six types, remember for the
  city) and the nearest two stations, one row each with one Walk button ("Walk with" cycles the map app).
  The Ready screen is laid out like the reader's: saved places first (no intro line), then the bike chip and its
  stations; when not all places fit the last button says "More places" and opens the full list with a Back button. The helper's output was run on a
  sample state; the C was only syntax-checked against stub headers, not built or run on a Kindle.
- **Street map** (the KOReader plugin also draws the streets, thin behind its route line; both let you choose all streets, main streets only or none, which is the default: in KOReader under Screen settings, on Palm by tapping the map, remembered in `PALM/Ride/streets`; with none the phone is not asked for them): while a route runs the screen is the map, you at
  the bottom pointing up, the route bold, main streets and small streets thin, the next turn ringed, the turn arrow
  and distance in a bar on top. The phone adds the streets within about 700 m (OpenStreetMap through Overpass) to
  `path.streets` only when asked with `GET /state?map=1`, which `ride.sh` does; other readers never get them.
  `navstate.lua` (`NavState.mapLines`, tested) clips and scales the lines into a 402 x 186 box, `ride.lua` writes
  them as `rt|`, `st|`, `you|`, `turn|` lines, `ride.c` draws them. Without a route line from CoMaps the old
  big-arrow screen stays. Not run on a device: the phone side was only built and the C only syntax-checked.
- **The bar and SOS** (the design board's "D2"): under the clock a bar with SOS (filled, only when contacts are set
  up on the phone), Voice (the phone's assistant) and, when no route runs, Setup. While riding it is shorter. SOS is
  one tap, then the countdown (CANCEL big, Send now small), then "Alert sent" with Call 112 and Stop sharing (asks
  once), or "Alert not sent" with Try again. The phone does the sending; the Kindle only shows and asks. The map
  gives the bar 46 points, so it is 402 x 186. Labels instead of the icons of the sketch for now. Not run on a device.
- **Bike docks and places on the map**: close to the goal each station is a dot with its free docks (a white ring and 0
  when none, the suggested one ringed twice), the suggested one also in a bar under the map with Go; a tap on a dot asks
  "Ride to this dock?" once. Places along the way are small boxes (kind, distance). Without the map (big arrow) they are
  three badges under the arrow. Kinds are short words, not pictures. Not run on a device.
- **Climb ahead and route problem**: in the big arrow view a strip shows the route's heights (black ahead, you as a
  line) and, when a steep stretch is near, "Climb 200 m, 18 m up, 9%". If the phone says why a route could not start,
  the Ready screen shows it. Not run on a device.
- **Night mode, music list, settings**: Setup opens a settings page: Night mode (Auto follows the phone's sunset, On, Off;
  at night the whole screen is turned around), Streets on the map (All, Main, None) and the phone address and pairing
  code. When the player has a queue, a List button sits in the music row and opens "Up next"; a tap plays that song.
  Not run on a device.
- **Places and Apps in the bar**: Places lists what is nearby, nearest first; tapping one asks "Ride there?" and then
  starts the route. Apps (when stopped, and switched on in Velin) lists the phone's app tiles. Which list is open is
  kept by `ride.sh` (30 s, then it closes), as the KOReader plugin does with its timers; the helper sends the phone
  `places` when the list opens. Not run on a device.
- Not in yet: the settings pages (Setup stays), finding the phone, the bar's icons (labels for now).
- Settings (phone address, pairing code) are read from KOReader's if it is installed on the same Kindle, or
  typed in the app under Setup.

The Palm OS port itself (the launcher, the other apps, Bluetooth, Nextcloud sync) stays in kindle-palmos.
