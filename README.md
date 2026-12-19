# Velin

**Distraction-free bike navigation on an e-ink reader.** Your Android phone stays in your pocket and does the work;
a Kindle or Kobo on the handlebars shows only what you need while riding: the next turn, your music, who's calling.
It does for bikes roughly what CarPlay and Android Auto do in a car.

<p align="center">
  <img src="docs/screenshots/navigation.png" width="32%" alt="Navigation: big turn arrow, 350 m, Kastanienallee">
  <img src="docs/screenshots/call.png" width="32%" alt="Incoming call banner with Answer and Decline over the directions">
  <img src="docs/screenshots/ready.png" width="32%" alt="Ready screen with saved places as big buttons">
</p>

- **Readable in sunlight**, no glare, and the battery lasts all day.
- **Turn-by-turn from CoMaps** (open source, offline maps), or from Google Maps, Komoot and OsmAnd.
- **One tap for everything**: music, calls, messages, starting a route. Big buttons you can hit with gloves.
- **No cloud, no account**: the phone talks to the reader over its own Wi-Fi hotspot.

It has two parts:

| | |
|---|---|
| **Velin** — phone app (`android/`) | A small Android app. It reads navigation, media, calls and messages on the phone and serves them on the hotspot. |
| **Velin for KOReader** (`koreader/ridedisplay.koplugin/`) | A [KOReader](https://github.com/koreader/koreader) plugin that shows it full screen and sends your taps back. |

**Three variants, one phone app and one display logic**

| Variant | Where | State |
|---|---|---|
| Android app | `android/` | the phone side, used by all |
| KOReader plugin | `koreader/ridedisplay.koplugin/` | the main reader display; settings, my bike, SOS |
| Palm OS app (Kindle, PumpkinOS) | `palmos/` | bike display with turns, music, calls; see [palmos/README.md](palmos/README.md) |

The turn-by-turn logic is written once, in `navstate.lua`; the Palm OS variant and the phone's own ride view run it unchanged.
How the pieces fit and how features stay together: [docs/architecture.md](docs/architecture.md).
More devices (any browser, ESP32 e-readers such as the Xteink X4 Pro) and how a new one is added: [docs/targets.md](docs/targets.md).

## Screens

| Navigation | Call | Message |
|---|---|---|
| <img src="docs/screenshots/navigation.png" alt="Navigation screen"> | <img src="docs/screenshots/call.png" alt="Incoming call"> | <img src="docs/screenshots/message.png" alt="Message with Reply"> |
| Arrow, distance and street are the biggest things on screen. Below: distance to go, arrival time, Strava. | Answer or decline; the directions stay visible. | Sender and first line. **Reply** sends “Riding, call you later”. |

| Podcast | Start a route | Night |
|---|---|---|
| <img src="docs/screenshots/podcast.png" alt="Podcast with ±30 s buttons"> | <img src="docs/screenshots/ready.png" alt="Saved places"> | <img src="docs/screenshots/night.png" alt="Night mode"> |
| For podcasts and audiobooks, ⏮ ⏭ become −30 s / +30 s. Volume −/+ always. | Saved places as big buttons; one tap starts a cycling route in CoMaps. | Inverted, frontlight on, after sunset at your destination. |

| Google Maps | Landscape |
|---|---|
| <img src="docs/screenshots/google-maps.png" alt="Directions from Google Maps"> | <img src="docs/screenshots/landscape.png" alt="Landscape layout"> |
| Google Maps, Komoot, OsmAnd: read from their notification, arrow converted to black and white. | ⟳ turns the screen a quarter at a time, for any handlebar mount. |

| My bike | Pick the bike | Settings |
|---|---|---|
| <img src="docs/screenshots/bike.png" alt="Ready screen with a shared bike and the nearest stations"> | <img src="docs/screenshots/bike-picker.png" alt="Own bike or shared, remember per city"> | <img src="docs/screenshots/settings.png" alt="Settings on the reader"> |
| A chip for the bike you ride today; for a shared bike the nearest stations with bikes and docks and a Walk button per map app. | Own bike (with its type) or a shared one; remembered per city, or asked each time. | The gear on the ready screen: connection, screen, updates, about. |

| SOS ready | Countdown | Sent |
|---|---|---|
| <img src="docs/screenshots/sos-button.png" alt="SOS ring in the header"> | <img src="docs/screenshots/sos-countdown.png" alt="Emergency countdown with Cancel"> | <img src="docs/screenshots/sos-sent.png" alt="Alert sent, call 112, stop sharing"> |
| The ring in the header when contacts are set up; hold it to start. | Eight seconds to cancel, or send now. | Contacts have your position, updated every minute; call 112 or stop. |

| Street map | Arrow only | Climb |
|---|---|---|
| <img src="docs/screenshots/route.png" alt="Street map"> | <img src="docs/screenshots/arrow.png" alt="Arrow only"> | <img src="docs/screenshots/climb.png" alt="Climb"> |
| The streets around you behind the route line, thin and quiet. Tap the map for the big arrow. | Tap the map again: the big arrow, with the places around you as small badges. | A climb ahead: how far, how much it gains, and the profile with where you are on it. |

| Main streets | No streets | Walk with |
|---|---|---|
| <img src="docs/screenshots/route-main.png" alt="Main streets"> | <img src="docs/screenshots/route-off.png" alt="No streets"> | <img src="docs/screenshots/settings-screen.png" alt="Walk with"> |
| Settings → Screen → Street map: all streets, main streets only, or none. | Off: the route line alone. Faster on a slow link and calmer to read. | Settings → Screen: the light, night mode, Street map, and which map app Walk opens. |

| More places | All places | Connection |
|---|---|---|
| <img src="docs/screenshots/bike-more.png" alt="More places"> | <img src="docs/screenshots/bike-places.png" alt="All places"> | <img src="docs/screenshots/settings-phone.png" alt="Connection"> |
| More places than fit: the last button says More places. | The full list, one tap back. The bikes stay where they were. | Settings → Phone connection: status, find the phone, address, pairing code. |

| Places around you | Ride there? | Apps |
|---|---|---|
| <img src="docs/screenshots/places.png" alt="Places around you"> | <img src="docs/screenshots/place-ask.png" alt="Ride there?"> | <img src="docs/screenshots/apps.png" alt="Apps"> |
| Water, toilets, cafés and more around you, with distance and a direction arrow; tap one to ride there. | A place asks first, because it replaces the route in CoMaps: one tap to go, one to keep your route. | Big tiles for the apps you chose, to open on the phone from the reader. |

| Bike docks | Ride to this dock? | Music queue |
|---|---|---|
| <img src="docs/screenshots/docks.png" alt="Bike docks"> | <img src="docs/screenshots/dock-ask.png" alt="Ride to this dock?"> | <img src="docs/screenshots/queue.png" alt="Music queue"> |
| Bike docks at your destination, with free docks, bikes and the distance to your goal; Go starts the route there. | Go on a dock asks first, and says the route in CoMaps is replaced. | Up next: the coming songs, with Close to go back. |

| Docks on the map | Ride to this dock? | Docks in the arrow view |
|---|---|---|
| <img src="docs/screenshots/docks-map.png" alt="Bike docks as dots with free docks on the map"> | <img src="docs/screenshots/docks-ask.png" alt="Ride to this dock?"> | <img src="docs/screenshots/docks-arrow.png" alt="Bike docks as badges around the arrow"> |
| Close to the goal the stations are dots on the map with the free docks in them (a ring and 0 when none); the best one is suggested under the map with Go. | A tap on a dot asks once: Yes switches the route, Keep my route closes it. | Without the map the same stations are badges around the arrow: free docks, distance, direction. |

| Arrived | Strava | Long names |
|---|---|---|
| <img src="docs/screenshots/arrived.png" alt="Arrived"> | <img src="docs/screenshots/strava.png" alt="Strava"> | <img src="docs/screenshots/long.png" alt="Long names"> |
| The ride in one line when you get there, and a button to the places you use most. | A Strava button in the stats card, until you start recording. | Long street names get a smaller line instead of pushing things off the screen. |

| Other languages | A note | Alert not sent |
|---|---|---|
| <img src="docs/screenshots/intl.png" alt="Other languages"> | <img src="docs/screenshots/cheer.png" alt="A note"> | <img src="docs/screenshots/sos-failed.png" alt="Alert not sent"> |
| Greek, Japanese and umlauts draw the same way; what does not fit gets “…”. | A short note at the top, like “Half way!”, for a few seconds. | If the alert does not go out: call 112, try again, or close. |

| No phone |
|---|
| <img src="docs/screenshots/no-phone.png" alt="No phone"> |
| If the phone cannot be reached: a button looks for it on this Wi-Fi. |


**On the phone** (the ride view inside the app, same model as the reader; made-up data)

| Riding | SOS ready | Countdown | Ready |
|---|---|---|---|
| <img src="docs/screenshots/phone-ride.png" alt="Phone ride view with street map"> | <img src="docs/screenshots/phone-sos-ready.png" alt="SOS button in the header"> | <img src="docs/screenshots/phone-sos.png" alt="Emergency countdown"> | <img src="docs/screenshots/phone-ready.png" alt="Phone ready screen"> |
| Arrow, places, the street map (tap it to change All streets / Main streets / Off), stats and music. | The SOS button sits in the header. | The same countdown as on the reader. | Places and the nearest bike stations. |

## Features

**Navigation**
- Turn arrow, distance, street, distance to go, arrival time, roundabout exit, off-route warning.
- From **CoMaps** through its navigation data provider. When CoMaps isn't navigating, from the navigation notification of
  **Google Maps, Komoot, OsmAnd** and others; their arrow picture is converted to black and white.

**Phone**
- **Media**: track, play/pause, previous/next, volume, for any player (Spotify, YouTube Music, podcast apps…).
  Podcasts and audiobooks get ±30 s.
- **Calls**: caller's name, Answer / Decline.
- **Messages**: sender and first line, Reply with “Riding, call you later”, or dismiss.
- **Ride Focus**: Do Not Disturb while you navigate, off again a minute after you stop.
- **Voice assistant**: 🎤 opens the phone's assistant.
- **Share a destination to Velin** from CoMaps or Google Maps (place → Share → Velin). The phone says "Destination noted", the e-reader asks "Ride there?", and a tap opens the route in your navigation app. Google Maps short links are followed once to find the coordinates (only Google's own addresses).
- **Start a route** to a place shown on the e-reader, or to a place you saved. With Google Maps navigating, the route starts there; otherwise in CoMaps.

**While riding**
- **Speed** from the phone's GPS.
- **Pin button**: the nearest place of every kind, with distance and direction, any time.
- **Shelter** when rain is coming, **bike parking** near the goal.
- **Shops** on the pin button: bakery, supermarket, bike shop, air pump, station. Opening hours aren’t checked.
- **Elevation profile** with a card before climbs (optional, CoMaps only).
- **Route line** (CoMaps): your way ahead, large, with places beside it; tap for the big arrow. The streets around you are drawn thin behind it ("Street map" in the reader's Screen settings: all streets, main streets only, or off (the default); OpenStreetMap through the phone).
- **Start Strava** (off by default, switch it on in Velin → Display): a button next to the arrival time starts a ride recording on the phone. Stop and save in Strava.
- **App screen** (off by default): pick up to six apps in Velin → Display, then the tiles button in the top bar opens them on the phone.
- **Ride to a place**: tap water, café, toilets… (around the arrow, on the route line or in the pin list), confirm, and CoMaps plans the way there.
- **Little rider** on the progress line: race, folding or cargo bike, handbike, or none (plugin menu).
- **Docks at the goal**: free docks and bikes at up to three stations, live; tap one to ride there instead.
- **Your distances**: how far off the route and ahead to show places, and how close docks must be.
- **Up next**: if your music player shares its queue, tap the title to pull it up and pick a track.
- **Around the arrow** (switchable): the nearest drinking water, toilets, café, e-bike charger, phone charging or repair station
  (you choose), along your CoMaps route or ahead of you. Free bike-share docks near the destination.
- **Wind** (“Headwind 22 km/h”) and **daylight** (“Dark in 25 min”).
- **Ride summary** when navigation ends: distance, time, average speed.

**Your setup** (Velin’s tabs)
- **Display**: drag what comes first on the e-reader and switch things off.
- **Places**: reorder or remove saved places.
- **Load my area**: keep the places within 10 km (or along your CoMaps route) on the phone.
- **Backup**: export and import the setup as JSON.

**Reader**
- **Header**: clock, phone and reader battery (highlighted when low), rain warning (“Rain in 30 min”), Ride Focus.
- **Strava**: ride time and distance while Strava records.
- **Night mode** at sunset, **rotate** in four directions, **glove buttons**: page-forward = play/pause,
  page-back = next (Kindle Oasis, Kobo Libra and Bluetooth page-turn remotes).
- **Auto start**: starting a route on the phone starts Velin, and the reader opens Velin when it joins the hotspot.
- **My bike**: pick your own bike (with its type) or a shared one on the ready screen; the choice is remembered per city. For a shared bike the nearest two stations show below your places, one row each with bikes, docks and one Walk button (the map app is chosen in Screen settings, "Walk with"). With more places than fit, the last cell says "More places".
- **Settings on the reader**: the gear on the ready screen opens big pages for the phone connection (with a keypad), night mode, staying awake and rotation.
- Stays awake while riding; redraws only what changed, with a full e-ink refresh now and then.

## How it works

```mermaid
flowchart LR
  subgraph Phone [Android phone]
    CM[CoMaps] -- navigation provider --> RL[Velin]
    GM[Google Maps / Komoot / OsmAnd] -- notification --> RL
    MS[Music, calls, messages, Strava] -- media session + notifications --> RL
  end
  RL -- "Wi-Fi hotspot · GET /state (JSON)" --> KO[KOReader + Velin plugin]
  KO -- "POST /media/toggle, /call/answer, /route/0 …" --> RL
```

Velin runs a small HTTP server on port 8765 that only answers devices on the local network.
The reader asks for `/state` every 2 seconds; [`protocol/state.example.json`](protocol/state.example.json) shows the format.
The plugin finds the phone by itself: on a hotspot, the phone is the reader's gateway.

## Setup

**You need:** an Android phone (8.0 or newer), an e-reader running KOReader (Kindle, Kobo, PocketBook…),
and [CoMaps](https://github.com/comaps/comaps) 2026.11 or newer (or another navigation app).

Download both from the [latest release](https://github.com/philffm/velin-nav/releases/latest):
`velin-x.y.z.apk` for the phone and `ridedisplay.koplugin-x.y.z.zip` for the e-reader.

> **Use your own phone hotspot.** On shared Wi-Fi, anyone could read message previews and press the buttons.
> If you have to use it, switch on *Pairing code* in Velin's Ride tab and enter the code on the reader
> (*Velin → Pairing code*). The connection is not encrypted either way.

### Phone

1. Install CoMaps first, then open the Velin APK on the phone and allow installing it
   (Android asks, because it isn't from a store).
2. Open Velin and allow:
   - **CoMaps navigation**: reading directions from CoMaps.
   - **Notification access**: media, calls, messages, Strava, other navigation apps.
     Samsung may call this a *restricted setting* for apps not from a store:
     Settings → Apps → Velin → ⋮ → **Allow restricted settings**, then try again.
   - Optional: **Location** (rain warning, starting routes) and **Opening apps** (starting routes, voice assistant).
3. Turn on the phone's Wi-Fi hotspot.

With **Auto start** on (the default), you never need to open Velin again: starting a route in CoMaps starts it.

### E-reader

1. Unzip the plugin and copy the `ridedisplay.koplugin` folder into KOReader's `plugins/` folder (on a Kindle: `koreader/plugins/`) and restart KOReader.
2. Join the phone's hotspot.
3. Start a route on the phone. The ride display opens by itself, or open it from Tools → **Velin Ride Navigation** → **Start Velin Ride**.
4. To close: tap **×**, hold anywhere, or press Back.

**Updates:** once a day, when you open Velin and the reader has internet (not while navigating), the plugin looks for a newer release on GitHub. If there is one, *Velin → Update* (or the small bar on the Ready screen) asks first, downloads it, checks it against the release's `.sha256` file and keeps the old version for *Undo last update*. Switch the daily look off under *Velin → Check for updates*.

On home Wi-Fi instead of a hotspot, enter the phone's address under Velin → **Phone address** (Velin shows it).

**Finding the phone:** if the reader can't reach the phone (new network, new address), *Velin → Find the phone* or the button on the "No phone" screen asks the reader's own network (one port, the /24 around the reader) which device answers as Velin. Nothing goes to the internet.

## Privacy

- Everything stays between your phone and your reader. Velin has no account, no analytics and no cloud.
- The phone's server only answers devices on the local network. Message previews are only sent to the reader on that network.
- The reader's plugin asks api.github.com once a day for the latest release (GitHub sees the reader's IP address; nothing else is sent). Off under *Velin → Check for updates*.
- The rain warning asks [Open-Meteo](https://open-meteo.com) for the forecast, with your location rounded to about 1 km,
  at most every 10 minutes. Without the location permission, it's off.
- Looked-up places are kept on the phone for two weeks. The public OpenStreetMap servers are sometimes
  overloaded; Velin then waits longer between tries.
- The elevation profile is **off by default**. Switched on, points along your route (to about 100 m) go to
  [Open-Meteo](https://open-meteo.com), including roughly where you start and where you’re going.
- The street map is **off by default**. Switched on (on any display), the phone sends your position (to about 100 m) to the
  same Overpass servers to load the streets within 700 m, again every few hundred metres.
- Places on the way are looked up in [OpenStreetMap](https://www.openstreetmap.org) (Overpass API at ovp.dresel.systems, or overpass.private.coffee if that fails) with your location rounded
  to about 1 km, and free docks at [CityBikes](https://citybik.es). Switch them off in Velin under “Show on the way”.

- The emergency button is **off until you pick a contact and allow SMS**. Holding SOS on the reader starts a countdown on the phone
  (5 to 15 s, 8 by default). If it runs out, the phone texts your contacts your exact position as an OpenStreetMap link
  and repeats it every minute for at most three hours, until you press *Stop sharing*. The texts go out over your own SIM, so
  your carrier sees them and may charge for them; no server of ours is involved. Contacts are stored on the phone only and are not part of a backup.
  It adds to the emergency call and does not replace it: Android does not let apps place emergency calls, so the *Call* button only opens the dialer with the number filled in. The number follows the country the phone is in (112 by default; 911 in the US, Canada and Mexico, 999 in the UK, 000 in Australia, 111 in New Zealand) and can be set by hand under *Emergency*.

## Status

Works and tested on a Samsung Galaxy Z Fold and a Kindle with KOReader: CoMaps navigation, media, messages, Ride Focus, auto start.
Newer and less tested: Google Maps and other navigation apps, calls, Strava, rain, starting routes, the voice assistant.

**Not possible yet**
- **iPhone**: iOS doesn't let apps read other apps' navigation. It would need a change in CoMaps.
- **The next few turns as a list**: CoMaps only shares the next turn.

Issues and pull requests are welcome.

## Develop

```sh
luajit koreader/spec/navstate_test.lua      # tests for the display logic and the updater
tools/release_plugin.sh                     # plugin zip + .sha256 for a release (upload both, or the Update menu ignores the release)
python3 tools/mock_server.py                # a fake phone on :8765: changing turns, a call at 0:20 and a message at 0:40 of every minute
python3 tools/mock_server.py --gmaps        # … as if Google Maps were navigating
python3 tools/mock_server.py --ready        # … not navigating: the Ready screen with places
```

**Releasing:** put `[release]` in a commit message on `main`. A GitHub Action then runs the tests and, if the version in `rideversion.lua` has no release yet, publishes it with the plugin zip and checksum (title and notes come from the commit message). The signed APK is added to the release by hand.

Point the plugin at the fake phone with Velin → Phone address → your computer's address.

**Android app:** `cd android && ./gradlew assembleDebug`. It needs JDK 17 or newer; Android Studio's own works:
`export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"` on macOS.

**Screenshots:** `tools/screenshots/make.sh /path/to/KOReader.app` renders every reader screen above (and `tools/screenshots/phone.py` the phone's own view) with the real plugin in KOReader's
desktop build (macOS builds: the [nightly releases](https://github.com/koreader/koreader/releases/tag/ota)).

| Path | What |
|---|---|
| `koreader/ridedisplay.koplugin/navstate.lua` | Turns the phone's JSON into what to show. Pure Lua, tested. |
| `koreader/ridedisplay.koplugin/ridescreen.lua` | The screen: layout, taps, keys, e-ink refresh. |
| `koreader/ridedisplay.koplugin/main.lua` | Menu, connection, auto open, night mode. |
| `android/…/NavReader.java` | Reads CoMaps' navigation provider. |
| `android/…/NotificationNav.java` | Reads other navigation apps' notifications. |
| `android/…/MediaListener.java`, `MediaBridge.java` | Media, calls, messages, Strava, Ride Focus. |
| `android/…/RideLinkService.java`, `StateServer.java` | The foreground service and the HTTP server. |

## License

[GNU AGPL v3.0](LICENSE), the same as KOReader.

## Thanks

[KOReader](https://github.com/koreader/koreader) and [CoMaps](https://github.com/comaps/comaps), which make this possible.
Not affiliated with Apple, Google, Amazon, Kobo, Strava or the CoMaps project; their names are used only to say what this works with.
