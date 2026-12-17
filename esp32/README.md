# Velin on ESP32 e-readers

Planned. Nothing here runs yet, and no device has been tested.

This folder is for the ESP32 based pocket e-readers that run community firmware. First target:
**Xteink X4 Pro** (4.3 inch, front light, touch), then the **X4** and **X3** on the same code.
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

1. **Buy the device** and check the CrossPoint supported-devices list for the exact model.
2. **Check what the firmware lets a program do**: network access, own screens, its plug-in or app format.
   This decides how much work the client is.
3. **Decide where the model is built** (phone `GET /model` or Lua on the chip), see docs/targets.md.
4. **Add the column** `xteink` in `protocol/model_support.lua` with the fields the 4.3 inch screen can draw.

## What the screen has to show

Arrow, distance and street are the minimum. Everything else is optional and listed per field in
`protocol/model_support.lua`. A 4.3 inch panel with no gray levels draws the arrow and three rows well; the street map
and the elevation profile are likely `false` here, with a note.
