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

-- Strava notification, as seen on the phone.
local sc = NavState.stravaCell("Ride · 0:10 · 0 km", "Auto-Paused")
check("strava paused label", sc[1], "Paused 0:10")
check("strava distance", sc[2], "0 km")
check("strava recording", NavState.stravaCell("Ride · 1:02:33 · 24.5 km", "")[1], "Strava 1:02:33")
check("strava unknown wording", NavState.stravaCell("Recording", "")[2], "Recording")
check("strava empty", NavState.stravaCell("", ""), nil)

-- Feedback after a tap.
check("assistant ok", NavState.feedback("assistant", true), "Assistant opened on your phone. Speak now.")
check("route name", NavState.feedback("route/1", true, { places = { "Home", "Work" } }), "Opening the route to Work on your phone.")
check("media silent", NavState.feedback("media/toggle", true), nil)
check("media failed", NavState.feedback("media/toggle", false), "The phone didn't respond.")

-- Riding context.
check("headwind", NavState.windNote({ speed = 22, from = 10 }, 0), "Headwind 22 km/h")
check("tailwind", NavState.windNote({ speed = 30, from = 180 }, 0), "Tailwind 30 km/h")
check("crosswind across north", NavState.windNote({ speed = 20, from = 80 }, 350), "Crosswind 20 km/h")
check("calm", NavState.windNote({ speed = 8, from = 0 }, 0), nil)
check("no heading", NavState.windNote({ speed = 30, from = 0 }, nil), nil)
-- Barcelona on 7 Dec: sunset is around 16:23 UTC.
check("dark soon", (NavState.daylightNote(41.3851, 2.1734, DEC7_UTC + 15 * 3600 + 55 * 60) or ""):match("^Dark in %d+ min$") ~= nil, true)
check("midday", NavState.daylightNote(41.3851, 2.1734, DEC7_UTC + 11 * 3600, 600), nil)
check("arrive after dark", NavState.daylightNote(41.3851, 2.1734, DEC7_UTC + 14 * 3600, 4 * 3600), "You'll arrive after dark")
local notes = NavState.placeNotes({ { kind = "water", dist_m = 304 }, { kind = "toilets", dist_m = 1240 } }, { free = 3, dist_m = 80 })
check("places line", notes[1], "Water 300 m · WC 1.2 km")
check("docks line", notes[2], "3 free docks, 80 m from goal")
check("no dock", NavState.placeNotes(nil, { free = 0 })[1], "No free dock near the goal")
local fast = NavState.model({ status = "navigating", turn = "TURN_LEFT", speed_kmh = 18, current_street = "A",
    strava = { title = "Ride · 4:00 · 1 km", text = "" } })
check("speed cell", fast.cells[3][1] .. " " .. fast.cells[3][2], "km/h 18")
check("strava fourth", fast.cells[4][2], "1 km")
local done = NavState.model({ status = "idle", places = { "Home" }, arrival = { km = 8.4, min = 31, kmh = 16, arrived = true } })
check("arrived", done.title, "Arrived")
check("summary", done.detail, "8.4 km in 31 min · 16 km/h")
check("places after arrival", done.places[1], "Home")

-- The rider's choice of what to show.
local base = { status = "navigating", turn = "TURN_LEFT", speed_kmh = 18, current_street = "A",
    strava = { title = "Ride · 4:00 · 1 km", text = "" }, pois = { { kind = "water", dist_m = 300 } },
    wind = { speed = 22, from = 0 }, heading = 0, call = { state = "ringing", name = "X" } }
local function with(display)
    local s = {}
    for k, v in pairs(base) do s[k] = v end
    s.display = display
    return NavState.model(s)
end
local m1 = with({ "strava", "speed", "sky", "pois" })
check("strava first", m1.cells[3][2], "1 km")
check("speed second", m1.cells[4][1], "km/h")
check("sky first", m1.notes[1], "Headwind 22 km/h")
check("places as a box", m1.marks and m1.marks[1].kind, "water")
check("media hidden", m1.hide_media, true)
check("calls off", m1.call, nil)
local m2 = with({ "media", "comms" })
check("street stays", m2.cells[3][1], "On")
check("no notes", m2.notes, nil)
check("calls on", m2.call ~= nil, true)

-- Places around the arrow.
local around = {
    { kind = "water", dist_m = 300, dir = 45 }, { kind = "cafe", dist_m = 450, dir = 45 },
    { kind = "toilets", dist_m = 500, dir = 180 }, { kind = "repair", dist_m = 600, dir = -90 },
}
local marks = NavState.placeMarks(around, "350", "m")
check("one per slot, none behind", #marks, 2)
check("nearer keeps the slot", marks[1].kind, "water")
check("left slot", marks[2].slot, "left")
check("hidden close to a turn", #NavState.placeMarks(around, "90", "m"), 0)
check("km is not close", #NavState.placeMarks(around, "1,2", "km"), 2)
local still = NavState.placeMarks({ { kind = "water", dist_m = 300 }, { kind = "cafe", dist_m = 450 } }, "350", "m")
check("unknown direction: on top", still[1].slot .. " " .. still[2].slot, "up upleft")
check("no arrow then", still[1].dir, nil)
local nav = { status = "navigating", turn = "TURN_LEFT", dist_to_turn = "350 m", pois = around,
    nearby = around, display = { "pois" } }
local am = NavState.model(nav)
check("marks in model", #am.marks, 2)
check("no text line with marks", am.notes, nil)
check("no panel unasked", am.panel, nil)
nav.display = {}
check("switched off: no marks", NavState.model(nav).marks, nil)
check("button still lists all", #NavState.model(nav, nil, { places_open = true }).panel.rows, 4)
nav.nearby = nil
check("looking", NavState.model(nav, nil, { places_open = true }).panel.empty:match("^Looking") ~= nil, true)
nav.display, nav.call = { "pois", "comms" }, { state = "ringing" }
check("no marks during a call", NavState.model(nav).marks, nil)

check("progress", NavState.model({ status = "navigating", completion_percent = 42.7 }).progress, 0.42)
check("no progress from other apps", NavState.model({ status = "navigating" }).progress, nil)

-- Elevation profile and climbs.
local flat, hill = {}, {}
for i = 1, 30 do flat[i] = 40 end
for i = 1, 30 do hill[i] = 40 + math.max(0, math.min(8, i - 4)) * 6 end -- 6 % for 800 m
check("flat has no climb", NavState.profileModel({ h = flat, step_m = 100, done_m = 0 }).climb, nil)
local pm = NavState.profileModel({ h = hill, step_m = 100, done_m = 100 })
check("climb ahead", pm.climb ~= nil, true)
check("climb height", pm.climb.up > 35 and pm.climb.up <= 48, true)
check("climb grade", pm.climb.grade >= 5 and pm.climb.grade <= 6, true)
check("far from it", NavState.profileModel({ h = hill, step_m = 100, done_m = 2000 }).climb, nil)
check("done", NavState.profileModel({ h = flat, step_m = 100, done_m = 1450 }).done, 0.5)
check("bad data", NavState.profileModel({ h = { 1 }, step_m = 100, done_m = 0 }), nil)
-- Shelter and parking.
local wet = NavState.model({ status = "navigating", dist_to_turn = "200 m", display = { "pois" },
    pois = { { kind = "shelter", dist_m = 250, dir = 45 } }, parking = { dist_m = 180, goal_m = 30, dir = -90 } })
check("two boxes", #wet.marks, 2)
check("shelter line", wet.notes[1], "Shelter on your way: 250 m")
check("parking line", wet.notes[2], "Bike parking 30 m from goal")

-- The player's list.
local q = { status = "navigating", media = { available = true, title = "A", queue = { { id = 7, title = "B" }, { id = 8, title = "" } } } }
check("queue rows", #NavState.model(q).media.queue, 1)
check("closed unless asked", NavState.model(q).drawer, nil)
check("pulled up", NavState.model(q, nil, { queue_open = true }).drawer[1].id, "7")
q.media.queue = nil
check("no list, no drawer", NavState.model(q, nil, { queue_open = true }).drawer, nil)

-- Docks at the destination.
local ds = { status = "navigating", dist_to_turn = "200 m", display = { "pois" },
    pois = { { kind = "water", dist_m = 100, dir = 0 } },
    docks = { updated = "18:49", list = { { id = "ab12", name = "Colón", free = 2, bikes = 18, goal_m = 180 },
        { id = "../x", name = "bad", free = 1 } } } }
local dm = NavState.model(ds)
check("plain ids only", #dm.docks.rows, 1)
check("no boxes with docks", dm.marks, nil)
check("not asked yet", dm.confirm, nil)

-- Stations on the map: dots with the free docks, the best one suggested; badges in the arrow view.
local dmap = { status = "navigating", dist_to_turn = "200 m", display = { "pois", "map" },
    path = { points = { { 0, 0 }, { 0, 200 } } },
    docks = { updated = "21:34", list = {
        { id = "a1", name = "A", free = 8, bikes = 7, goal_m = 170, at = { -110, 235 } },
        { id = "b2", name = "B", free = 8, bikes = 5, goal_m = 120, at = { 95, 190 } },
        { id = "c3", name = "C", free = 0, bikes = 22, goal_m = 140, at = { -150, 120 } } } } }
local mm = NavState.model(dmap)
check("docks on the map", mm.docks.on_map, true)
check("best: most free, nearer on a tie", mm.docks.best, "b2")
check("dots on the path", #mm.path.docks, 3)
check("dot position", mm.path.docks[1].x, -110)
check("only the best is ringed", (mm.path.docks[1].best == false) and mm.path.docks[2].best, true)
check("no badges on the map", mm.marks, nil)
local ma = NavState.model(dmap, nil, { arrow_view = true })
check("arrow view: not on the map", ma.docks.on_map, nil)
check("arrow view: badges", ma.docks.badges, true)
check("badge for a free station, none for a full one", #ma.marks, 2)
check("badge kind and number", ma.marks[1].kind .. ma.marks[1].free, "dock8")
check("badge asks about the dock", ma.marks[1].id ~= nil, true)
dmap.docks.list[1].at, dmap.docks.list[2].at, dmap.docks.list[3].at = nil, nil, nil
local ml = NavState.model(dmap)
check("no positions: the list as before", ml.docks.on_map == nil and ml.docks.badges == nil, true)
check("best of none free", NavState.dockBest({ { free = 0, goal_m = 1 } }), nil)
check("asked", NavState.model(ds, nil, { dock_ask = "ab12" }).confirm.name, "Colón")
check("dock feedback", NavState.feedback("dock/ab12", true, dm), "Opening the route to Colón on your phone.")

-- The route ahead.
local rp = { status = "navigating", path = { points = { { 0, 0 }, { 0, 100 }, { 50, 150 } }, turn = { 0, 100 } },
    pois = { { kind = "water", dist_m = 120, at = { 20, 110 } } } }
local rm = NavState.model(rp)
check("path points", #rm.path.points, 3)
check("place on the path", rm.path.places[1].dist, "120 m")
check("big line by default", rm.map_big, true)
check("arrow view on tap", NavState.model(rp, nil, { arrow_view = true }).map_big, nil)
rp.display = { "pois" }
check("switched off", NavState.model(rp).path, nil)

-- Cheers.
local mem = {}
local function ride(done, left) return { status = "navigating", completion_percent = done, dist_to_target = left } end
check("nothing at the start", NavState.cheer(ride(10, "8 km"), mem), nil)
check("half way", NavState.cheer(ride(51, "4.2 km"), mem), "Half way! 4.2 km to go")
check("only once", NavState.cheer(ride(55, "3.9 km"), mem), nil)
check("last km", NavState.cheer(ride(90, "950 m"), mem), "Last kilometre!")
check("reset after the route", NavState.cheer({ status = "idle" }, mem), nil)
check("opened late: quiet", NavState.cheer(ride(80, "600 m"), mem), nil)

check("time left in words", NavState.model({ status = "idle", media = { available = true, title = "Ep", artist = "A", left_min = 18 } }).media.left,
    "18 min left")

local with = NavState.model({ status = "navigating", dist_to_turn = "90", dist_to_turn_unit = "m", strava_start = true })
check("Strava button as a cell", with.cells[#with.cells].action, "strava")
local without = NavState.model({ status = "navigating", dist_to_turn = "90", dist_to_turn_unit = "m" })
check("no button unless switched on", without.cells[#without.cells].action, nil)

local tiles = { { name = "Spotify", kind = "media" } }
check("no app button without apps", NavState.model({ status = "idle" }, nil, { apps_open = true }).apps, nil)
local screen = NavState.model({ status = "idle", apps = tiles }, nil, { apps_open = true })
check("app tiles open", screen.apps[1].id, "0")
check("app button alone until tapped", NavState.model({ status = "idle", apps = tiles }).apps, nil)
check("app feedback", NavState.feedback("app/0", true, screen), "Opening Spotify on your phone.")

local near = { status = "idle", nearby = { { kind = "water", dist_m = 120, id = "7" } } }
check("asks before riding to a place", NavState.model(near, nil, { place_ask = "7" }).confirm.action, "place/7")
check("no question without a tap", NavState.model(near).confirm, nil)


-- A destination shared to RideLink asks first, and stays away once declined.
do
    local state = { v = 1, status = "navigating", turn = "TURN_RIGHT", dist_to_turn = "120 m",
        pending = { id = "7", name = "Plaza del Ayuntamiento" } }
    local m = NavState.model(state, nil, { now = os.time() })
    check("pending asks", m.confirm and m.confirm.title, "Ride there?")
    check("pending action", m.confirm and m.confirm.action, "place/7")
    check("pending name", m.confirm and m.confirm.name, "Plaza del Ayuntamiento")
    check("pending decline while riding", m.confirm and m.confirm.decline, "Keep my route")
    local withApps = NavState.model({ status = "navigating", pending = { id = "7", name = "X",
        apps = { { id = "comaps", name = "CoMaps" }, { id = "google", name = "Google Maps" } } } }, nil, { now = os.time() })
    check("pending apps", withApps.confirm and #withApps.confirm.apps, 2)
    check("pending app id", withApps.confirm and withApps.confirm.apps[2].id, "google")
    check("pending save", withApps.confirm and withApps.confirm.save, "save/7")
    check("pending decline with apps", withApps.confirm and withApps.confirm.decline, "Not now")
    local declined = NavState.model(state, nil, { now = os.time(), pending_skip = "7" })
    check("pending declined", declined.confirm, nil)
    local again = NavState.model({ v = 1, status = "navigating", turn = "TURN_RIGHT", dist_to_turn = "120 m",
        pending = { id = "8", name = "Again" } }, nil, { now = os.time(), pending_skip = "7" })
    check("pending shared again", again.confirm and again.confirm.action, "place/8")
    local idle = NavState.model({ v = 1, status = "idle", pending = { id = "9", name = "Home" } }, nil, { now = os.time() })
    check("pending when idle", idle.confirm and idle.confirm.decline, "Not now")
end

-- The phone goes silent mid-ride: the last street stays, arrow and distance go.
do
    local live = NavState.model({ v = 1, status = "navigating", turn = "TURN_LEFT", dist_to_turn = "350 m",
        next_street = "Kastanienallee", dist_to_target = "13.8 km", eta = "00:22" }, nil, { clock = "18:49", now = 1 })
    check("live street", live.street, "Kastanienallee")
    local stale = NavState.stale(live, 24, { clock = "18:50" })
    check("stale label", stale.stale, "No data for 20 s")
    check("stale keeps street", stale.street, "Kastanienallee")
    check("stale drops distance", stale.dist_value, nil)
    check("stale drops arrow", stale.icon, nil)
    check("stale keeps numbers", stale.cells and stale.cells[1][2], "13.8 km")
    check("stale new clock", stale.header[1].text, "18:50")
    check("live untouched", live.dist_value, "350")
    check("stale label minutes", NavState.staleLabel(135), "No data for 2 min")
    check("stale differs from live", NavState.same(stale, live), false)
    check("stale steps of 10 s", NavState.same(stale, NavState.stale(live, 29, { clock = "18:50" })), true)
end

-- Updates from GitHub: which release counts, and what is trusted.
do
    package.path = "koreader/ridedisplay.koplugin/?.lua;" .. package.path
    local Updater = require("rideupdater")
    local base = Updater.DOWNLOAD_PREFIX .. "v0.2.0/"
    local release = { tag_name = "v0.2.0", body = "## New\n- **Stale** screen with the dino\n- Steadier map\nOther text",
        assets = {
            { name = "RideLink-0.2.0.apk", browser_download_url = base .. "RideLink-0.2.0.apk" },
            { name = "ridedisplay.koplugin-0.2.0.zip", browser_download_url = base .. "ridedisplay.koplugin-0.2.0.zip" },
            { name = "ridedisplay.koplugin-0.2.0.zip.sha256", browser_download_url = base .. "ridedisplay.koplugin-0.2.0.zip.sha256" },
        } }
    local info = Updater.pick(release)
    check("pick version", info and info.version, "0.2.0")
    check("pick zip", info and info.zip_url, base .. "ridedisplay.koplugin-0.2.0.zip")
    check("pick notes", info and info.notes, "Stale screen with the dino\nSteadier map")
    check("newer", Updater.newer("0.2.0", "0.1.9"), true)
    check("newer minor", Updater.newer("0.10.0", "0.9.5"), true)
    check("not newer", Updater.newer("0.1.1", "0.1.1"), false)
    check("older", Updater.newer("0.1.0", "0.1.1"), false)
    check("tag with v", Updater.newer("v0.1.2", "0.1.1"), true)
    check("garbage version", Updater.newer("latest", "0.1.1"), false)
    -- A release without the checksum file, from another place, or with a mismatched tag is not used.
    local nosum = { tag_name = "v0.2.0", assets = { release.assets[2] } }
    check("no checksum", Updater.pick(nosum), nil)
    local foreign = { tag_name = "v0.2.0", assets = {
        { name = "ridedisplay.koplugin-0.2.0.zip", browser_download_url = "https://evil.example/ridedisplay.koplugin-0.2.0.zip" },
        release.assets[3] } }
    check("foreign host", Updater.pick(foreign), nil)
    local mismatch = { tag_name = "v0.3.0", assets = release.assets }
    check("tag mismatch", Updater.pick(mismatch), nil)
    check("draft", Updater.pick({ draft = true, tag_name = "v0.2.0", assets = release.assets }), nil)
    check("checksum file", Updater.checksum("BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD  ridedisplay.koplugin-0.2.0.zip\n"),
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    check("checksum short", Updater.checksum("abc"), nil)
    check("safe path", Updater.safePath("ridedisplay.koplugin/icons/a.svg"), "icons/a.svg")
    check("path up", Updater.safePath("ridedisplay.koplugin/../x"), nil)
    check("path absolute", Updater.safePath("/etc/passwd"), nil)
    check("path elsewhere", Updater.safePath("other/x"), nil)
    check("due first", Updater.due(nil, 1000), true)
    check("not due", Updater.due(1000, 1000 + 3600), false)
    check("due after a day", Updater.due(1000, 1000 + 86400), true)
    check("update hint ready", NavState.model({ v = 1, status = "idle" }, nil, { now = 1, update = "0.2.0" }).update, "0.2.0")
    check("no update hint while riding", NavState.model({ v = 1, status = "navigating", turn = "TURN_LEFT", dist_to_turn = "1 m" }, nil,
        { now = 1, update = "0.2.0" }).update, nil)

    -- Emergency button: the ring only when the phone says it is set up; the alert screens over everything.
    local nav = { v = 1, status = "navigating", turn = "TURN_LEFT", dist_to_turn = "350 m" }
    local ready = { v = 1, status = "idle", sos = { ready = true, phase = "idle" } }
    check("sos ring when ready", NavState.model(ready, nil, { now = 1 }).sos_button, true)
    check("no ring when not set up", NavState.model({ v = 1, status = "idle", sos = { ready = false, phase = "idle" } }, nil, { now = 1 }).sos_button, nil)
    check("no ring on an old RideLink", NavState.model({ v = 1, status = "idle" }, nil, { now = 1 }).sos_button, nil)
    nav.sos = { ready = true, phase = "idle" }
    check("ring while riding", NavState.model(nav, nil, { now = 1 }).sos_button, true)
    nav.sos = { ready = true, phase = "countdown", left = 6, to = { "Anna", "Jonas" }, dial = true }
    local cd = NavState.model(nav, nil, { now = 1 })
    check("countdown over the ride", cd.mode, "sos")
    check("countdown seconds", cd.left, 6)
    check("countdown names", cd.to, "Anna, Jonas")
    nav.sos = { ready = true, phase = "sent", to = { "Anna", "Jonas" }, ok = { "Anna" }, sent_at = 1796661600000, dial = true }
    local sent = NavState.model(nav, nil, { now = 1 })
    check("sent names only who got it", sent.to, "Anna")
    check("sent offers 112", sent.dial, true)
    nav.sos = { ready = true, phase = "failed", to = { "Anna" }, dial = false }
    check("failed has no 112 without the dialer", NavState.model(nav, nil, { now = 1 }).dial, false)
    check("lost contact", NavState.sosLost({}).phase, "lost")
    check("sos key differs per second", NavState.same(cd, NavState.sosModel({ phase = "countdown", left = 5, to = { "Anna", "Jonas" } }, cd.header)), false)
    -- Finding the phone: every address in the reader's /24 except its own, in batches.
    local batches = NavState.scanBatches("192.168.0.57", 100)
    local total, has_self, first = 0, false, batches[1][1]
    for _, b in ipairs(batches) do
        total = total + #b
        for _, ip in ipairs(b) do if ip == "192.168.0.57" then has_self = true end end
    end
    check("scan addresses", total, 253)
    check("scan skips itself", has_self, false)
    check("scan first", first, "192.168.0.1")
    check("scan batches", #batches, 3)
    check("scan bad ip", NavState.scanBatches("not an ip", 32), nil)
    check("scan button when unreachable", NavState.model(nil, "Can't reach RideLink at http://10.0.0.1:8765/state", { now = 1 }).scan, true)
    check("no scan button for pairing", NavState.model(nil, "Enter the pairing code from RideLink", { now = 1 }).scan, nil)
    check("emergency number follows the phone", NavState.sosModel({ phase = "sent", ok = { "A" }, number = "911", dial = true }, {}).number, "911")
    check("sos feedback on failure", NavState.feedback("sos/start", false, cd) ~= nil, true)
    check("sos feedback on success", NavState.feedback("sos/cancel", true, cd), nil)
end

do
    local b = NavState.bikeModel({ kind = "shared", city = "Valencia", type = "city",
        near = { { id = "a1", name = "Plaza", bikes = 9, free = 3 } } })
    check("bike chip shared", b.chip, "Shared · Valencia")
    check("bike near line", b.near[1].text, "Plaza · 9 bikes, 3 docks")
    check("bike apps", #NavState.bikeModel({ kind = "shared", apps = { { id = "comaps", name = "CoMaps" } } }).apps, 1)
    check("bike chip own", NavState.bikeModel({ kind = "own", type = "gravel" }).chip, "My bike · Gravel")
    check("bike chip unset", NavState.bikeModel({ kind = "" }).chip, "Which bike?")
    local m = NavState.model({ status = "idle", bike = { kind = "own", type = "road", shared_here = true, city = "Valencia" } },
        nil, { bike_open = true })
    check("bike picker opens", m.bikepick ~= nil and m.bikepick.types[2].on, true)
    local h = NavState.model(nil, "x", { sleep_on = true }).header
    check("sleep header", h[#h].text, "Sleep on")
end

-- The street map for readers that only draw lines.
do
    local path = NavState.pathModel({ points = { { 0, -40 }, { 0, 100 }, { 100, 200 } }, turn = { 0, 100 },
        streets = { { major = true, p = { { -2000, 50 }, { 2000, 50 } } }, { p = { { -50, -50 }, { -50, 300 } } } } })
    local map = NavState.mapLines(path, 400, 300, 0.5)
    check("map you", map.you[1] .. "," .. map.you[2], "200,234")
    check("map route pieces", #map.route, 1)
    check("map route first x", map.route[1].points[1], 200)
    check("map turn", map.turn[1] .. "," .. map.turn[2], "200,184")
    check("map streets", #map.streets, 2)
    check("map street clipped to the box", map.streets[1].points[1] .. "," .. map.streets[1].points[3], "0,400")
    check("map budget keeps the route", #NavState.mapLines(path, 400, 300, 0.5, 3).streets, 0)
    check("map without a path", NavState.mapLines(nil, 400, 300, 0.5), nil)
end

do   -- how many streets: all, main, off
    local function store(v) return { readSetting = function(_, k) return v[k] end } end
    check("streets default", NavState.streetLevel(store({})), "all")
    check("streets old switch off", NavState.streetLevel(store({ ridedisplay_streets = false })), "off")
    check("streets level main", NavState.streetLevel(store({ ridedisplay_street_level = "main" })), "main")
    check("streets cycle", NavState.nextStreetLevel("all") .. NavState.nextStreetLevel("main") .. NavState.nextStreetLevel("off"), "mainoffall")
    local list = { { major = true, points = { { 0, 0 }, { 1, 1 } } }, { major = false, points = { { 0, 0 }, { 2, 2 } } } }
    check("streets filter", #NavState.filterStreets(list, "all") .. #NavState.filterStreets(list, "main") .. #NavState.filterStreets(list, "off"), "210")
end

if failures == 0 then print("navstate: all checks passed") else os.exit(1) end
