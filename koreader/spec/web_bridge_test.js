// Run from the repo root after `npm install fengari`: node koreader/spec/web_bridge_test.js
// The phone's web view builds its screens with navstate.lua inside Fengari; this checks that it gives what
// the e-reader's model gives (see navstate_test.lua) for the same states.
const fs = require("fs");
const { Model } = require("../../android/app/src/main/assets/web/velin-model.js");
const m = new Model(fs.readFileSync("koreader/ridedisplay.koplugin/navstate.lua", "utf8"));
let failures = 0;
const check = (name, got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) { failures++; console.log(`FAIL ${name}: got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`); } };

const nav = { v: 1, status: "navigating", turn: "TURN_RIGHT", dist_to_turn: "350 m", next_street: "Kastanienallee", dist_to_target: "8.4 km", eta: "18:09", strava_start: true,
  path: { points: [[0, -40], [0, 100]], turn: [0, 100], streets: [{ major: true, p: [[-50, 0], [50, 0]] }] } };
let model = m.build(nav, null, { clock: "12:30" });
check("mode", model.mode, "nav");
check("icon", model.icon, "right");
check("distance", [model.dist_value, model.dist_unit], ["350", "m"]);
check("header clock", model.header[0].text, "12:30");
check("path points", model.path.points.length, 2);
check("strava cell keeps its action", model.cells[model.cells.length - 1].action, "strava");

model = m.build({ v: 1, status: "idle", bike: { kind: "shared", type: "city", city: "Valencia", apps: [{ id: "comaps", name: "CoMaps" }], near: [{ id: "a1", name: "Calle Mayor", bikes: 3, free: 5 }] } }, null, {});
check("ready title", model.title, "Ready");
check("bike chip", model.bike.chip, "Shared · Valencia");
check("station text", model.bike.near[0].text, "Calle Mayor · 3 bikes, 5 docks");

model = m.build(null, "No phone", {});
check("error shows as a message", model.mode, "message");
if (failures) process.exit(1);
console.log("web bridge: all checks passed");
