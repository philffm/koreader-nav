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
  city) and the nearest stations with one Walk button per installed map app. The helper's output was run on a
  sample state; the C was only syntax-checked against stub headers, not built or run on a Kindle.
- Not in yet: the settings pages (Setup stays), the route line, SOS, finding the phone, the app screen.
- Settings (phone address, pairing code) are read from KOReader's if it is installed on the same Kindle, or
  typed in the app under Setup.

The Palm OS port itself (the launcher, the other apps, Bluetooth, Nextcloud sync) stays in kindle-palmos.
