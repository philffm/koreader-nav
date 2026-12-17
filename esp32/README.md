# Velin on ESP32 e-readers

Planned. Nothing here runs yet, and no device has been tested.

This folder is for the ESP32 based pocket e-readers that run community firmware. The devices known to work with the
CrossPoint firmware are the **Xteink X4** (480 x 800) and **X3**. The **X4 Pro** (front light, touch) is the one most
buyers will want, but its chip is reported as ESP32-S3 (not confirmed) where the X4 uses an ESP32-C3, and CrossPoint
support for it is not confirmed. So the Pro may need its own board folder, not just a new name.
The level and the reasoning are in [docs/targets.md](../docs/targets.md): this is a level C target, a thin client that
fetches a finished screen model from the phone and draws it.

## Planned layout

```
esp32/
  README.md          this file
  core/              shared client: Wi-Fi, fetch /model, draw the model, send taps
  boards/
    xteink-x4-pro/   screen size, pins, flashing notes
    xteink-x4/
    xteink-x3/
```

## Before any firmware is written

1. **Buy the device** only after checking the CrossPoint repository (issues and releases) for that exact model. Today that means the X4 or X3.
2. **Check what the firmware lets a program do**: network access, own screens, its plug-in or app format.
   This decides how much work the client is.
3. **Decide where the model is built** (phone `GET /model` or Lua on the chip), see docs/targets.md.
4. **Add the column** `xteink` in `protocol/model_support.lua` with the fields the 4.3 inch screen can draw.

## What the screen has to show

Arrow, distance and street are the minimum. Everything else is optional and listed per field in
`protocol/model_support.lua`. A 4.3 inch panel with no gray levels draws the arrow and three rows well; the street map
and the elevation profile are likely `false` here, with a note.
