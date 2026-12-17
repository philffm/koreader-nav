# How the pieces fit, and how features stay together

```
phone app (Android)  ──  state JSON over HTTP  ──►  navstate.lua  ──►  a renderer per display
 CoMaps, media, calls,    GET /state (+?map=1)      one file, pure,       Kindle: ridescreen.lua (KOReader)
 places, bike, SOS        POST /<command>          tested                 Palm OS: ride.lua → ride.c
                                                                          Phone: assets/web (Fengari runs navstate.lua)
```

- **One source for the logic.** `koreader/ridedisplay.koplugin/navstate.lua` turns the state into a screen model.
  Nothing else decides what a screen says. The Palm app and the phone's web view run that same file
  (Palm: copied by `tools/sync-palmos.sh`; web: copied into the APK's assets by Gradle at build time).
- **A renderer only draws** the model and sends taps back as commands. It may not invent text or rules.
- **Every model field is decided for every display** in `protocol/model_support.lua`
  (drawn / not drawn yet, with a note). `koreader/spec/model_support_test.lua` fails in CI when a field is new
  or not listed, and prints what each display still lacks.
- **Tests:** `luajit koreader/spec/navstate_test.lua` (the logic), `node koreader/spec/web_bridge_test.js` (the logic
  inside Fengari gives the same model), `model_support_test.lua` (nobody forgot a display).

## Adding a feature

1. Phone: put the data in the state (`protocol/state.example.json` documents the format).
2. `navstate.lua`: build the model for it, with a test in `navstate_test.lua`.
3. List the new field in `protocol/model_support.lua`; CI will not pass until you do.
4. Draw it in each renderer that should show it, and set that renderer's entry to `true`.
5. A feature that only one display needs (for example the Palm street map) is allowed. Say so in `note`.

New devices and how they plug in (browser, script host, native firmware): [targets.md](targets.md).
