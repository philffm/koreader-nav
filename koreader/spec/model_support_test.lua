-- Run from the repo root: luajit koreader/spec/model_support_test.lua
-- Every field the model can carry must be listed in protocol/model_support.lua for each display (Kindle, Palm OS,
-- the phone's web view). A new field fails here until someone decides who draws it. Also lists what is still missing.
package.path = "koreader/ridedisplay.koplugin/?.lua;protocol/?.lua;" .. package.path
local NavState = require("navstate")
local support = require("model_support")

local fields = {}
local f = assert(io.open("koreader/ridedisplay.koplugin/navstate.lua")):read("*a")
for k in f:gmatch("model%.([%a_]+)%s*[=,]") do fields[k] = true end
for k in f:gmatch("\n%s+m%.([%a_]+)%s*=") do fields[k] = true end
-- What real states produce (some fields are set in helper functions).
local nav = { v = 1, status = "navigating", turn = "TURN_RIGHT", dist_to_turn = "350 m", next_street = "K", dist_to_target = "8 km", eta = "18:09",
    completion_percent = 40, strava_start = true, rain = "Rain", phone = { battery = 80 }, path = { points = { { 0, -40 }, { 0, 100 } } },
    media = { available = true, title = "T", playing = true }, call = { ringing = true, name = "X", title = "C" },
    message = { from = "Y", text = "hi", can_reply = true }, pending = { id = "7", name = "Cafe" }, places = { "Home" } }
local states = { nav, { v = 1, status = "idle", places = { "Home" }, bike = { kind = "shared", near = {} } }, { v = 1, arrival = { arrived = true, km = 5, min = 20, kmh = 15 } } }
for _, s in ipairs(states) do for k in pairs(NavState.model(s, nil, { clock = "1:00" })) do fields[k] = true end end
for _, k in ipairs({ "phase", "to", "dial", "number", "left", "sent", "sos" }) do fields[k] = nil end
fields.sos_screen = true

local failures, missing = 0, { palm = {}, web = {} }
local names = {}
for k in pairs(fields) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
    local s = support[k]
    if not s or type(s.kindle) ~= "boolean" or type(s.palm) ~= "boolean" or type(s.web) ~= "boolean" then
        failures = failures + 1
        print("FAIL model field '" .. k .. "' is not listed for all displays in protocol/model_support.lua")
    else
        for _, d in ipairs({ "palm", "web" }) do if not s[d] then missing[d][#missing[d] + 1] = k end end
    end
end
for k in pairs(support) do
    if not fields[k] and not support[k].optional then failures = failures + 1; print("FAIL protocol/model_support.lua lists '" .. k .. "', which the model no longer has") end
end
print("Not drawn on Palm OS: " .. table.concat(missing.palm, ", "))
print("Not drawn in the phone's web view: " .. table.concat(missing.web, ", "))
if failures > 0 then os.exit(1) end
print("model support: all fields decided for every display")
