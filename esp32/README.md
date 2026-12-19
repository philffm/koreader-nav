# Velin on ESP32 e-readers

Planned. Nothing here runs yet, and no device has been tested.

This folder is for the ESP32 based pocket e-readers that run community firmware. The level and the reasoning are in
[docs/targets.md](../docs/targets.md): this is a level C target, a thin client that fetches a finished screen model
from the phone and draws it.

## What the research found (2026-12-17, read in the CrossPoint repository by a research agent, not by me)

- **Devices:** the CrossPoint firmware lists the Xteink **X3** and **X4** (ESP32-C3, 800 x 480 panel, 480 x 800 in portrait,
  buttons only) and, in `platformio.ini`, an `x4pro` environment on an ESP32-S3 with PSRAM. The **X4 Pro** also has touch.
- **How it is built:** C++, PlatformIO with the Arduino framework. Every screen is an `Activity` that is compiled into the firmware.
- **Drawing:** 1-bit with an optional gray overlay, full, half and fast (partial) refresh, lines, arcs, polygons and text.
- **Networking:** joins Wi-Fi as a client (2.4 GHz only) and makes HTTP requests. License: MIT.
- **No plug-in route in released firmware:** the SD-card plug-ins can browse catalogs and send events, but they cannot draw
  their own screen or poll `/state`. An unmerged runtime, dessen, may change this (below).

## dessen: Velin as an app on the SD card (try this first)

Read on 2026-12-19 in the code and docs, nothing run. [dessen](https://github.com/Free-Ink/dessen) runs compiled apps
(C, Rust or Zig) from the SD card inside CrossPoint. An app draws its own screen, joins Wi-Fi and makes HTTP requests.
CrossPoint support is [PR #4559](https://github.com/crosspoint-reader/crosspoint-reader/pull/4559): open, with merge
conflicts on that day. dessen is pre-release 0.2.0 and its interface still changes.

The app would loop: request, draw, fast refresh. It has no timer, so the phone sets the pace by holding each request until
the guidance changes (long-poll; the phone app does not do this yet).

To check on a real X4 with the PR's firmware build:

- **Buttons:** a looping app probably gets no button events. Holding Back should still quit, maybe slowly during a request.
- **Auto-sleep:** time blocked in a request is not counted as idle, but a long ride without a key press could still sleep.
- **Ghosting:** the app cannot ask for a cleaning refresh.
- **Memory:** 64 KB per app on the X3 and X4, according to dessen.
- **Plain HTTP** to the phone's hotspot address: the docs suggest it works.

## Three ways to put the code in firmware, ranked

The fallback if the dessen PR stalls or the checks above fail.

1. **In this repo, CrossPoint as a pinned Git submodule (planned).** `esp32/` holds a PlatformIO project. CrossPoint is a submodule
   on a checked version, `VelinActivity` lives in its own folder here, and a small patch registers it in the menu.
   Protocol, tests and docs stay in one place.
2. **A pull request to CrossPoint** that adds an extension point for third-party screens. Later goal; it depends on the
   maintainers, and [SCOPE.md](https://github.com/crosspoint-reader/crosspoint-reader/blob/master/SCOPE.md) has new
   "talk to a server" features temporarily closed.
3. **A small Velin-only firmware without CrossPoint.** Wi-Fi, the display driver, buttons and our screen. Small and independent,
   but the device cannot read while it runs Velin. Take it only if the menu patch in way 1 turns out too big.

Not checked: whether CrossPoint's new UI library (`freeink-sdk`, pulled in through symlinks) is public, and how large the menu
patch would be. Both decide between way 1 and way 3.

## Planned layout

```
esp32/
  README.md          this file
  core/              shared client: Wi-Fi, fetch /model, draw the model, send taps
  third_party/       CrossPoint as a submodule (way 1)
  boards/
    xteink-x4/       C3, 480 x 800, buttons
    xteink-x3/
    xteink-x4-pro/   S3, touch (its own folder: other chip)
```

## Risks to test first, on a real device

1. **Hotspot:** does CrossPoint join a phone hotspot with no internet? Android hotspots often use 5 GHz and the ESP32 only has
   2.4 GHz, so the hotspot has to be set to 2.4 GHz. That belongs in the setup guide.
2. **Memory:** the C3 has about 380 KB of usable RAM and no PSRAM, with the Wi-Fi stack running.
3. **Refresh:** a fast refresh every 5 seconds for an hour. Ghosting limits are not documented.

## Before any firmware is written

1. **Buy the device.** Per the research the X4 Pro is supported upstream; check the CrossPoint releases for the exact model first.
2. **Run the three tests above.** Fastest way: CircuitPython on the X4 (Adafruit guide), an estimate of 3 to 7 days. It replaces the firmware,
   so it is a prototype, not something testers use.
3. **Decide where the model is built** (phone `GET /model` or Lua on the chip), see docs/targets.md.
4. **Add the column** `xteink` in `protocol/model_support.lua` with the fields the 4.3 inch screen can draw.

## Screen designs

Three mockups for 480 x 800 and 800 x 480 are on the design board, below the Xteink feasibility board. The button labels in them
are placeholders. The pick is not made yet.

## What the screen has to show

Arrow, distance and street are the minimum. Everything else is optional and listed per field in `protocol/model_support.lua`.
The street map and the elevation profile are likely `false` here, with a note.
