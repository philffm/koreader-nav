# Display targets: how a new device gets supported

Velin has one phone app and one set of screen rules ([architecture.md](architecture.md)).
A **target** is a device family that shows the screens. This page says what a target has to do,
which of three levels it can use, where its code lives, and which devices are planned.

## What every target does

1. Join the phone's hotspot and read `GET /state` (the format is in `protocol/state.example.json`).
2. Turn the state into the screen model. A target never decides what a screen says.
3. Draw the model: arrow, distance, street, rows, buttons.
4. Send taps back as `POST /<command>`.
5. Be listed per model field in `protocol/model_support.lua` (drawn or not yet).

## Three levels, from least to most work

| Level | What it is | Needs from the device | Targets |
|---|---|---|---|
| **A. Browser** | The phone serves the ride view as a web page (`assets/web`). Nothing to build. | A web browser and Wi-Fi | old tablets, Boox and other Android e-ink readers, any phone |
| **B. Script host** | A small program runs `navstate.lua` on the device and draws the model with the device's own UI. | A Lua host, or a plugin system | KOReader on Kindle, Kobo, Tolino (`koreader/`); Palm OS on Kindle (`palmos/`) |
| **C. Native firmware** | A thin client in the device's own firmware. It fetches a ready model and draws it. | Wi-Fi and a way to flash it | ESP32 readers such as the Xteink X3, X4 and X4 Pro (`esp32/`) |

Level A needs no code per device. Level B reuses `navstate.lua` unchanged.
Level C is the only one that needs something new on the phone, see below.

## The open decision for level C

`navstate.lua` builds the model on the display side today. An ESP32 has no LuaJIT and very little memory,
so a native client cannot run it the way the Kindle does. Two ways out:

1. **The phone builds the model** and serves it as `GET /model`. The ESP32 client is then small: fetch, draw, send taps.
   The logic stays in one file. The phone app would need a Lua that runs `navstate.lua` outside the web view
   (for example LuaJ, or running the existing web bridge in a background WebView). Not built, not tested.
2. **Lua on the device** (Lua 5.4 on the ESP32). One more copy of the runtime to keep working, and the model is built
   on a chip with a few hundred KB of RAM.

I would take option 1. It is the same pattern as the Palm app: one logic file, many painters. Decide it before
writing firmware. It also makes every later level C device cheap, because the model is already finished.

## Where things live

```
koreader/        target: KOReader plugin           (level B)
palmos/          target: Palm OS app on Kindle     (level B)
esp32/           targets: ESP32 e-readers          (level C), one folder per board under boards/
android/         the phone app and the web view    (level A comes from here)
protocol/        state format and model_support.lua (the contract)
docs/targets.md  this page
```

New target = a top-level folder named after the platform (not the device), a `README.md` in it with the level,
the install steps and the status, and a column in `protocol/model_support.lua`.
Several devices on the same platform share one folder and get a subfolder each (`esp32/boards/xteink-x4-pro/`),
so the drawing code is shared and only screen size, pins and the flasher differ.
Folders that already exist are not moved.

## Devices

| Device | Level | Status |
|---|---|---|
| Kindle with KOReader | B | used, tested |
| Kobo, Tolino with KOReader | B | expected to work, not tested |
| Kindle with Palm OS (PumpkinOS) | B | built, never run on a device |
| Old tablets, Android e-ink (Boox Go, Palma and similar) | A | works through the web page, not tested on each |
| Xteink X4, X3 (ESP32-C3, CrossPoint firmware) | C | planned, see [esp32/README.md](../esp32/README.md) |
| Xteink X4 Pro (ESP32-S3, touch) | C | planned; CrossPoint has an `x4pro` build target, not tested by us |
| Boox Picco, Metalio INK 4 | – | not planned (no sideloading, no front light) |
| PocketBook Q | A or – | unknown whether it has a browser; check before deciding |

## Adding a target, checklist

- [ ] Pick the level. Prefer A, then B, then C.
- [ ] Create the folder and its `README.md` (device, how to install, state).
- [ ] Add a column for it in `protocol/model_support.lua`. `koreader/spec/model_support_test.lua` fails until every field is decided.
- [ ] Draw the fields with `true`, leave the rest `false` with a note.
- [ ] Add the device to the table above and to the matrix on the design board.
