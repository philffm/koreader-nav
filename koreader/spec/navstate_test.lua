-- Run from the repo root: luajit koreader/spec/navstate_test.lua
package.path = "koreader/ridedisplay.koplugin/?.lua;" .. package.path
local NavState = require("navstate")

local failures = 0
local function check(name, got, want)
    if got ~= want then
        failures = failures + 1
        print(("FAIL %s: got %q, want %q"):format(name, tostring(got), tostring(want)))
    end
end

-- Minimal decoder for the fixture's flat object (no KOReader json module here).
local function readFixture()
    local f = assert(io.open("protocol/state.example.json"))
    local text = f:read("*a"); f:close()
    local t = {}
    for k, v in text:gmatch('"([%w_]+)"%s*:%s*("?[^,\n}]*"?)') do
        if v:sub(1, 1) == '"' then t[k] = v:sub(2, -2) else t[k] = tonumber(v) end
    end
    t.media = { available = true, title = "[Track title]", artist = "[Artist]", playing = true }
    return t
end

local state = readFixture()
local m = NavState.model(state)
check("mode", m.mode, "nav")
check("icon", m.icon, "right")
check("dist value", m.dist_value, "350")
check("dist unit", m.dist_unit, "m")
check("instruction", m.instruction, "Turn right onto\nKastanienallee")
check("to go", m.cells[1][2], "8.4 km")
check("arrive", m.cells[2][2], "18:09")
check("on", m.cells[3][2], "Schönhauser Allee")
check("no banner", m.banner, nil)

-- Distance split fallback when only the formatted string is sent.
local s2 = { status = "navigating", turn = "TURN_LEFT", dist_to_turn = "1,2 km" }
local m2 = NavState.model(s2)
check("split value", m2.dist_value, "1,2")
check("split unit", m2.dist_unit, "km")
check("no street", m2.instruction, "Turn left")

-- Roundabout exit, off-route banner, unknown turn.
local m3 = NavState.model({ status = "navigating", turn = "ENTER_ROUND_ABOUT", exit_num = 2,
    session_state = "OffRoute", completion_percent = 42.7 })
check("roundabout icon", m3.icon, "roundabout")
check("roundabout label", m3.instruction, "Exit 2")
check("banner", m3.banner, "Off route, recalculating")
check("done cell", m3.cells[3][2], "42%")
check("unknown turn", NavState.turnInfo("SOMETHING_NEW"), "straight")

-- JSON null from KOReader's decoder arrives as a function.
local m4 = NavState.model({ status = "navigating", turn = "TURN_RIGHT", next_street = function() end })
check("null street", m4.instruction, "Turn right")

-- Non-navigating statuses and errors.
check("waiting", NavState.model({ status = "idle" }).title, "Ready")
check("permission", NavState.model({ status = "no_permission" }).title, "Grant access")
check("error", NavState.model(nil, "timeout").detail, "timeout")

-- Change detection.
check("same", NavState.same(m, NavState.model(state)), true)
check("differs", NavState.same(m, m2), false)

-- Gateway from /proc/net/route.
local route = "Iface\tDestination\tGateway \tFlags\n" ..
    "wlan0\t0002A8C0\t00000000\t0001\n" ..
    "wlan0\t00000000\t0102A8C0\t0003\n"
check("gateway", NavState.gatewayFromRoute(route), "192.168.2.1")
check("no gateway", NavState.gatewayFromRoute("Iface\tDestination\tGateway\n"), nil)

-- Media row.
local mm = NavState.model({ status = "idle", media = { available = true, title = "Song", artist = "Band", playing = true } })
check("media text", mm.media.text, "Song · Band")
check("media playing", mm.media.playing, true)
check("media on idle screen", mm.mode, "message")
check("media no access", NavState.model({ status = "idle", media = { available = false } }).media.controls, false)
check("media nothing", NavState.model({ status = "idle", media = { available = true } }).media.text, "Nothing playing")
check("no media key", NavState.model({ status = "idle" }).media, nil)
check("fixture media", m.media.text, "[Track title] · [Artist]")
local paused = NavState.model({ status = "idle", media = { available = true, title = "Song", playing = false } })
check("play state changes screen", NavState.same(mm, paused), false)

-- Control row hit-testing: 1000x1400 screen, 100 px row, 100 px buttons.
local music = { controls = true, playing = true }
check("hit vol up", NavState.hitTest(950, 1350, 1000, 1400, 100, 100, music), "media/volup")
check("hit vol down", NavState.hitTest(850, 1350, 1000, 1400, 100, 100, music), "media/voldown")
check("hit next", NavState.hitTest(750, 1350, 1000, 1400, 100, 100, music), "media/next")
check("hit toggle", NavState.hitTest(650, 1350, 1000, 1400, 100, 100, music), "media/toggle")
check("hit prev", NavState.hitTest(550, 1350, 1000, 1400, 100, 100, music), "media/prev")
check("hit text", NavState.hitTest(300, 1350, 1000, 1400, 100, 100, music), nil)
check("hit above row", NavState.hitTest(950, 1200, 1000, 1400, 100, 100, music), nil)
check("no media buttons", NavState.hitTest(950, 1350, 1000, 1400, 100, 100, { controls = false }), nil)
local podcast = { controls = true, skip = true }
check("podcast fwd", NavState.hitTest(750, 1350, 1000, 1400, 100, 100, podcast), "media/fwd30")
check("podcast back", NavState.hitTest(550, 1350, 1000, 1400, 100, 100, podcast), "media/back30")
check("buttons music", table.concat(NavState.mediaButtons(music), ","), "media_prev,media_pause,media_next,vol_down,vol_up")
check("buttons podcast", NavState.mediaButtons(podcast)[1], "media_back30")
check("podcast model", NavState.model({ status = "idle", media = { available = true, title = "Ep", long_form = true } }).media.skip, true)

-- Header fitting: widths 100, 150, 150, 80 with 20 gap.
check("all fit", NavState.fitHeader({ 100, 150, 150, 80 }, 20, 1000), 4)
check("three fit", NavState.fitHeader({ 100, 150, 150, 80 }, 20, 450), 3)
check("one fits", NavState.fitHeader({ 100, 150 }, 20, 200), 1)
check("none fit", NavState.fitHeader({ 100 }, 20, 50), 0)

-- Header: clock, batteries, focus.
local full = { status = "navigating", turn = "TURN_LEFT", dist_to_turn = "200 m",
    phone = { battery = 12, charging = false }, focus = true,
    call = { state = "ringing", name = "Anna" },
    message = { id = "k1", app = "WhatsApp", from = "Ben", text = "Where are you?", can_reply = true },
    strava = { title = "Recording", text = "12.3 km · 42:10" },
    dest_lat = 41.3851, dest_lon = 2.1734 }
local mf = NavState.model(full, nil, { clock = "18:20", reader_battery = 84, reader_charging = false,
    now = os.time({ year = 2026, month = 12, day = 7, hour = 12 }) })
check("header clock", mf.header[1].text, "18:20")
check("header phone", mf.header[2].text, "Phone 12%")
check("phone low", mf.header[2].low, true)
check("header reader", mf.header[3].text, "Reader 84%")
check("reader not low", mf.header[3].low, false)
check("header focus", mf.header[4].text, "Focus")
check("call title", mf.call.title, "Incoming call")
check("call name", mf.call.name, "Anna")
check("call ringing", mf.call.ringing, true)
check("message from", mf.message.from, "Ben · WhatsApp")
check("message reply", mf.message.can_reply, true)
check("strava cell", mf.cells[3][2], "12.3 km · 42:10")
check("strava label", mf.cells[3][1], "Strava")
check("charging not low", NavState.model({ status = "idle", phone = { battery = 5, charging = true } }).header[1].low, false)
check("active call", NavState.model({ status = "idle", call = { state = "active", name = "" } }).call.title, "On a call")

-- Change detection picks up new fields.
local mf2 = NavState.model(full, nil, { clock = "18:21", reader_battery = 84, now = 0 })
check("clock change redraws", NavState.same(mf, mf2), false)

-- Sunset: Barcelona, 7 Dec 2026 (sunset about 16:25 UTC).
local DEC7_UTC = 1796601600 -- 2026-12-07 00:00 UTC
local function utc(h, m) return DEC7_UTC + h * 3600 + m * 60 end
check("noon light", NavState.isDark(41.3851, 2.1734, utc(12, 0)), false)
check("evening dark", NavState.isDark(41.3851, 2.1734, utc(17, 15)), true)
check("early morning dark", NavState.isDark(41.3851, 2.1734, utc(6, 0)), true)
check("just before sunset", NavState.isDark(41.3851, 2.1734, utc(16, 10)), false)
check("just after sunset", NavState.isDark(41.3851, 2.1734, utc(16, 40)), true)
check("polar night", NavState.isDark(78.2, 15.6, utc(12, 0)), true)
check("night mode from coords", type(mf.dark), "boolean")

-- Tap regions.
local regions = { { x = 0, y = 0, w = 100, h = 50, action = "call/decline" },
                  { x = 100, y = 0, w = 100, h = 50, action = "call/answer" } }
check("region decline", NavState.findRegion(regions, 10, 10), "call/decline")
check("region answer", NavState.findRegion(regions, 150, 49), "call/answer")
check("region miss", NavState.findRegion(regions, 150, 50), nil)

-- Other navigation apps (Google Maps): own instruction, arrow picture, app name.
local gm = NavState.model({ status = "navigating", turn = "TURN_RIGHT", instruction = "Turn right onto Carrer de Colón",
    dist_to_turn = "350 m", dist_to_turn_value = "350", dist_to_turn_unit = "m", eta = "18:30",
    source_app = "Maps", turn_image = "/turn.png?h=abc123" })
check("gmaps instruction", gm.instruction, "Turn right onto Carrer de Colón")
check("gmaps image", gm.image, "/turn.png?h=abc123")
check("gmaps via", gm.cells[3][2], "Maps")
check("gmaps fallback icon", gm.icon, "right")
check("comaps no image", m.image, nil)

-- Rain in the header, places on the Ready screen.
local ready = NavState.model({ status = "idle", rain = "Rain in 30 min", places = { "Home", "Work" }, can_open_apps = true },
    nil, { clock = "18:00" })
check("rain header", ready.header[2].text, "Rain in 30 min")
check("rain highlighted", ready.header[2].low, true)
check("places", table.concat(ready.places, ","), "Home,Work")
check("can open apps", ready.can_open_apps, true)
check("no places while navigating", NavState.model({ status = "navigating", turn = "TURN_LEFT", places = { "Home" } }).places, nil)
check("no rain", NavState.model({ status = "idle", rain = function() end }, nil, { clock = "1" }).header[2], nil)

if failures == 0 then print("navstate: all checks passed") else os.exit(1) end
