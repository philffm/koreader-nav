# Ride display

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
| **RideLink** (`android/`) | A small Android app. It reads navigation, media, calls and messages on the phone and serves them on the hotspot. |
| **Ride display** (`koreader/ridedisplay.koplugin/`) | A [KOReader](https://github.com/koreader/koreader) plugin that shows it full screen and sends your taps back. |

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
- **Start a route** to a saved place. Save places from CoMaps: open a place → Share → RideLink.

**Reader**
- **Header**: clock, phone and reader battery (highlighted when low), rain warning (“Rain in 30 min”), Ride Focus.
- **Strava**: ride time and distance while Strava records.
- **Night mode** at sunset, **rotate** in four directions, **glove buttons**: page-forward = play/pause,
  page-back = next (Kindle Oasis, Kobo Libra and Bluetooth page-turn remotes).
- **Auto start**: starting a route on the phone starts RideLink, and the reader opens the ride display when it joins the hotspot.
- Stays awake while riding; redraws only what changed, with a full e-ink refresh now and then.

## How it works

```mermaid
flowchart LR
  subgraph Phone [Android phone]
    CM[CoMaps] -- navigation provider --> RL[RideLink]
    GM[Google Maps / Komoot / OsmAnd] -- notification --> RL
    MS[Music, calls, messages, Strava] -- media session + notifications --> RL
  end
  RL -- "Wi-Fi hotspot · GET /state (JSON)" --> KO[KOReader + Ride display plugin]
  KO -- "POST /media/toggle, /call/answer, /route/0 …" --> RL
```

RideLink runs a small HTTP server on port 8765 that only answers devices on the local network.
The reader asks for `/state` every 2 seconds; [`protocol/state.example.json`](protocol/state.example.json) shows the format.
The plugin finds the phone by itself: on a hotspot, the phone is the reader's gateway.

## Setup

**You need:** an Android phone (8.0 or newer), an e-reader running KOReader (Kindle, Kobo, PocketBook…),
and [CoMaps](https://github.com/comaps/comaps) 2026.11 or newer (or another navigation app).

Download both from the [latest release](https://github.com/philffm/koreader-nav/releases/latest):
`RideLink-x.y.z.apk` for the phone and `ridedisplay.koplugin-x.y.z.zip` for the e-reader.

> **Use your own phone hotspot.** RideLink has no password yet: anyone on the same Wi-Fi could read message previews
> and press the buttons. Don't use it on shared Wi-Fi.

### Phone

1. Install CoMaps first, then open the RideLink APK on the phone and allow installing it
   (Android asks, because it isn't from a store).
2. Open RideLink and allow:
   - **CoMaps navigation**: reading directions from CoMaps.
   - **Notification access**: media, calls, messages, Strava, other navigation apps.
     Samsung may call this a *restricted setting* for apps not from a store:
     Settings → Apps → RideLink → ⋮ → **Allow restricted settings**, then try again.
   - Optional: **Location** (rain warning, starting routes) and **Opening apps** (starting routes, voice assistant).
3. Turn on the phone's Wi-Fi hotspot.

With **Auto start** on (the default), you never need to open RideLink again: starting a route in CoMaps starts it.

### E-reader

1. Unzip the plugin and copy the `ridedisplay.koplugin` folder into KOReader's `plugins/` folder (on a Kindle: `koreader/plugins/`) and restart KOReader.
2. Join the phone's hotspot.
3. Start a route on the phone. The ride display opens by itself, or open it from Tools → **Ride display** → **Start ride display**.
4. To close: tap **×**, hold anywhere, or press Back.

On home Wi-Fi instead of a hotspot, enter the phone's address under Ride display → **Phone address** (RideLink shows it).

## Privacy

- Everything stays between your phone and your reader. RideLink has no account, no analytics and no cloud.
- The phone's server only answers devices on the local network. Message previews are only sent to the reader on that network.
- The rain warning asks [Open-Meteo](https://open-meteo.com) for the forecast, with your location rounded to about 1 km,
  at most every 10 minutes. Without the location permission, it's off.

## Status

Works and tested on a Samsung Galaxy Z Fold and a Kindle with KOReader: CoMaps navigation, media, messages, Ride Focus, auto start.
Newer and less tested: Google Maps and other navigation apps, calls, Strava, rain, starting routes, the voice assistant.

**Not possible yet**
- **iPhone**: iOS doesn't let apps read other apps' navigation. It would need a change in CoMaps.
- **The next few turns as a list**: CoMaps only shares the next turn.

Issues and pull requests are welcome.

## Develop

```sh
luajit koreader/spec/navstate_test.lua      # tests for the display logic
python3 tools/mock_server.py                # a fake phone on :8765: changing turns, a call at 0:20 and a message at 0:40 of every minute
python3 tools/mock_server.py --gmaps        # … as if Google Maps were navigating
python3 tools/mock_server.py --ready        # … not navigating: the Ready screen with places
```

Point the plugin at the fake phone with Ride display → Phone address → your computer's address.

**Android app:** `cd android && ./gradlew assembleDebug`. It needs JDK 17 or newer; Android Studio's own works:
`export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"` on macOS.

**Screenshots:** `tools/screenshots/make.sh /path/to/KOReader.app` renders every screen above with the real plugin in KOReader's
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
