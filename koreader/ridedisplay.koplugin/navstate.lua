--[[--
Pure helpers for the ride display: turn the phone's JSON state into what the
screen shows. No KOReader requires here, so this runs under plain LuaJIT tests.
--]]--

local NavState = {}

-- CoMaps CarDirection / PedestrianTurnDirection names -> icon file + label.
local TURNS = {
    NO_TURN                    = { "straight",     "Continue" },
    GO_STRAIGHT                = { "straight",     "Go straight" },
    TURN_RIGHT                 = { "right",        "Turn right" },
    TURN_SHARP_RIGHT           = { "sharp_right",  "Sharp right" },
    TURN_SLIGHT_RIGHT          = { "slight_right", "Bear right" },
    TURN_LEFT                  = { "left",         "Turn left" },
    TURN_SHARP_LEFT            = { "sharp_left",   "Sharp left" },
    TURN_SLIGHT_LEFT           = { "slight_left",  "Bear left" },
    U_TURN_LEFT                = { "uturn_left",   "U-turn" },
    U_TURN_RIGHT               = { "uturn_right",  "U-turn" },
    ENTER_ROUND_ABOUT          = { "roundabout",   "Roundabout" },
    LEAVE_ROUND_ABOUT          = { "roundabout",   "Leave roundabout" },
    STAY_ON_ROUND_ABOUT        = { "roundabout",   "Stay on roundabout" },
    START_AT_THE_END_OF_STREET = { "straight",     "Start" },
    REACHED_YOUR_DESTINATION   = { "finish",       "Arrive" },
    EXIT_HIGHWAY_TO_LEFT       = { "exit_left",    "Keep left" },
    EXIT_HIGHWAY_TO_RIGHT      = { "exit_right",   "Keep right" },
}

local function str(v)
    -- KOReader's JSON.decode turns null into a function; treat that as empty.
    if type(v) == "string" then return v end
    if type(v) == "number" then return tostring(v) end
    return ""
end

function NavState.turnInfo(turn, exit_num)
    local t = TURNS[str(turn)] or TURNS.NO_TURN
    local icon, label = t[1], t[2]
    exit_num = tonumber(exit_num) or 0
    if icon == "roundabout" and exit_num > 0 then
        label = "Exit " .. exit_num
    end
    return icon, label
end

local function splitDistance(text)
    local value, unit = str(text):match("^%s*([%d%.,]+)%s*(.-)%s*$")
    return value or str(text), unit or ""
end

local function baseModel(state, err)
    if err or type(state) ~= "table" then
        -- With a wrong or missing address, a button can look for the phone on this network.
        local scan = err ~= nil and (err:find("^Can't reach") ~= nil or err:find("^Phone address unknown") ~= nil)
        return { mode = "message", title = "No phone", detail = err or "No data yet", scan = scan or nil }
    end
    local status = str(state.status)
    if status == "no_permission" then
        return { mode = "message", title = "Grant access", detail = "Open Velin on the phone and allow CoMaps access." }
    elseif status == "no_comaps" then
        return { mode = "message", title = "CoMaps not found", detail = "Install CoMaps on the phone." }
    elseif status ~= "navigating" and type(state.arrival) == "table" then
        local a = state.arrival
        return { mode = "message", summary = true, title = a.arrived == true and "Arrived" or "Ride ended",
            detail = string.format("%s km in %s min · %s km/h", tostring(a.km), tostring(a.min), tostring(a.kmh)) }
    elseif status ~= "navigating" then
        return { mode = "message", title = "Ready", detail = "Start navigation in CoMaps or Google Maps." }
    end

    local icon, label = NavState.turnInfo(state.turn, state.exit_num)
    local value, unit = str(state.dist_to_turn_value), str(state.dist_to_turn_unit)
    if value == "" then value, unit = splitDistance(state.dist_to_turn) end

    local next_street = str(state.next_street)
    local instruction = label
    if str(state.instruction) ~= "" then
        -- Other navigation apps (Google Maps…) send their own wording.
        instruction = str(state.instruction)
    elseif next_street ~= "" then
        instruction = label .. (icon == "finish" and "" or " onto") .. "\n" .. next_street
    end

    local session = str(state.session_state)
    local banner
    if session == "OffRoute" or session == "RouteNeedsRebuild" or session == "RouteRebuilding" then
        banner = "Off route, recalculating"
    end

    -- Third cell: the street you're on, else how much of the route is done.
    local third = { "On", str(state.current_street) }
    if third[2] == "" and str(state.source_app) ~= "" then
        third = { "Via", str(state.source_app) }
    elseif third[2] == "" and tonumber(state.completion_percent) then
        third = { "Done", math.floor(tonumber(state.completion_percent)) .. "%" }
    end
    return {
        mode = "nav",
        icon = icon,
        image = str(state.turn_image) ~= "" and str(state.turn_image) or nil, -- arrow picture from the phone
        dist_value = value,
        dist_unit = unit,
        instruction = instruction,
        street = next_street ~= "" and next_street or str(state.current_street), -- for the "no data" card
        banner = banner,
        cells = {
            { "To go",  str(state.dist_to_target) },
            { "Arrive", str(state.eta) },
            third,
        },
    }
end

--- Media row: nil when the phone sends no media info.
local function mediaModel(state)
    if type(state) ~= "table" or type(state.media) ~= "table" then return nil end
    local m = state.media
    if m.available ~= true then
        return { text = "Media: allow access in Velin", controls = false, playing = false }
    end
    local title, artist = str(m.title), str(m.artist)
    local text = "Nothing playing"
    if title ~= "" then
        text = artist ~= "" and (title .. " · " .. artist) or title
    end
    -- How far along, in words.
    local left = title ~= "" and tonumber(m.left_min)
        and math.floor(tonumber(m.left_min)) .. " min left" or nil
    local queue = {}
    for _, item in ipairs(type(m.queue) == "table" and m.queue or {}) do
        if str(item.title) ~= "" and tonumber(item.id) then
            queue[#queue + 1] = { id = string.format("%.0f", tonumber(item.id)), title = str(item.title),
                artist = str(item.artist) }
        end
    end
    return { text = text, left = left, controls = true, playing = m.playing == true,
        queue = #queue > 0 and queue or nil,
        skip = m.long_form == true } -- podcasts/audiobooks: ±30 s instead of previous/next
end

local function callModel(state)
    if type(state) ~= "table" or type(state.call) ~= "table" then return nil end
    local name = str(state.call.name)
    local ringing = str(state.call.state) == "ringing"
    return {
        title = ringing and "Incoming call" or "On a call",
        name = name ~= "" and name or "Unknown",
        ringing = ringing,
    }
end

local function messageModel(state)
    if type(state) ~= "table" or type(state.message) ~= "table" then return nil end
    local m = state.message
    local from = str(m.from)
    local app = str(m.app)
    return {
        id = str(m.id),
        from = (from ~= "" and from or "Message") .. (app ~= "" and (" · " .. app) or ""),
        text = str(m.text),
        can_reply = m.can_reply == true,
    }
end

local function percent(label, value, charging)
    value = tonumber(value)
    if not value then return nil end
    return { text = label .. " " .. math.floor(value) .. "%" .. (charging and "+" or ""), low = value <= 15 and not charging }
end

--- What to say after a tap, when the screen alone doesn't show that it worked.
--- Why the phone could not start a route, in its own words when it said.
function NavState.routeFail(model)
    local why = model and model.route_problem
    if why and why ~= "" then return "The phone couldn't start the route: " .. why .. "." end
    return "The phone couldn't start the route. Check Velin's permissions."
end

function NavState.feedback(action, ok, model)
    local route = action:match("^route/(%d+)$")
    if action == "assistant" then
        return ok and "Assistant opened on your phone. Speak now."
            or "The phone couldn't open the assistant. In Velin, allow opening apps."
    elseif route then
        local name = model and model.places and model.places[tonumber(route) + 1] or "your place"
        return ok and ("Opening the route to " .. name .. " on your phone.")
            or NavState.routeFail(model)
    end
    local dock = action:match("^dock/(.+)$")
    if dock then
        for _, row in ipairs(model and model.docks and model.docks.rows or {}) do
            if row.id == dock and ok then return "Opening the route to " .. row.name .. " on your phone." end
        end
        return ok and "Opening the route on your phone."
            or NavState.routeFail(model)
    end
    if action:match("^place/") then
        return ok and "Opening the route on your phone."
            or NavState.routeFail(model)
    end
    if action == "sos/start" then
        return not ok and "Could not reach the phone, so no alert was sent. Call the emergency number yourself." or nil
    elseif action:match("^sos/") then
        return not ok and "The phone did not answer. Call the emergency number yourself if you need help." or nil
    end
    local app = action:match("^app/(%d+)$")
    if app then
        local row = model and model.apps and model.apps[tonumber(app) + 1]
        return ok and ("Opening " .. (row and row.name or "the app") .. " on your phone.")
            or "The phone couldn't open the app. Check Velin's permissions."
    end
    if action:match("^bike/go/") then
        return ok and "Opening the route on your phone."
            or NavState.routeFail(model)
    end
    if action == "strava" then
        return ok and "Starting a Strava recording on your phone."
            or "The phone couldn't start Strava. Check Velin's permissions."
    end
    if not ok then return "The phone didn't respond." end
end

local PLACE_NAMES = { water = "Water", toilets = "WC", cafe = "Café", charging = "E-bike charger",
    power = "Phone charging", repair = "Repair", bakery = "Bakery", market = "Supermarket", shop = "Bike shop",
    pump = "Air pump", station = "Station", shelter = "Shelter", parking = "Bike parking" }

local function metres(m)
    if m >= 1000 then return string.format("%.1f km", m / 1000) end
    return math.max(10, math.floor(m / 10 + 0.5) * 10) .. " m"
end

--- "Headwind 22 km/h", or nil when it's calm or the riding direction is unknown.
function NavState.windNote(wind, heading)
    if type(wind) ~= "table" or not tonumber(heading) then return nil end
    local speed, from = tonumber(wind.speed), tonumber(wind.from)
    if not speed or not from or speed < 15 then return nil end
    -- `from` is where the wind comes from: straight ahead means a headwind.
    local off = math.abs((from - tonumber(heading) + 540) % 360 - 180)
    local kind = off <= 50 and "Headwind" or off >= 130 and "Tailwind" or "Crosswind"
    return string.format("%s %d km/h", kind, math.floor(speed + 0.5))
end

--- "Dark in 25 min", "You'll arrive after dark", or nil.
function NavState.daylightNote(lat, lon, now, time_left)
    if not (tonumber(lat) and tonumber(lon) and now) or NavState.isDark(lat, lon, now) then return nil end
    for minute = 1, 45 do
        if NavState.isDark(lat, lon, now + minute * 60) then return "Dark in " .. minute .. " min" end
    end
    if tonumber(time_left) and NavState.isDark(lat, lon, now + time_left) then return "You'll arrive after dark" end
end

--- Up to three places on the way, nearest first, then free docks at the destination.
function NavState.placeNotes(pois, dock)
    local notes, parts = {}, {}
    for _, poi in ipairs(type(pois) == "table" and pois or {}) do
        local name = PLACE_NAMES[str(poi.kind)]
        if name and tonumber(poi.dist_m) and #parts < 3 then
            parts[#parts + 1] = name .. " " .. metres(tonumber(poi.dist_m))
        end
    end
    if #parts > 0 then notes[#notes + 1] = table.concat(parts, " · ") end
    if type(dock) == "table" and tonumber(dock.free) then
        local free = tonumber(dock.free)
        notes[#notes + 1] = free > 0
            and string.format("%d free dock%s, %s from goal", free, free == 1 and "" or "s", metres(tonumber(dock.dist_m) or 0))
            or "No free dock near the goal"
    end
    return notes
end

-- Where a place's box goes around the turn arrow, by its direction; nothing behind you.
local SLOTS = { [-90] = "left", [-45] = "upleft", [0] = "up", [45] = "upright", [90] = "right" }

--- Up to three places to draw around the arrow: { slot, kind, dist, dir }.
-- Empty close to a turn (the arrow has the screen to itself). While the riding
-- direction is unknown they line up on top, without a direction arrow.
function NavState.placeMarks(pois, dist_value, dist_unit)
    local list = type(pois) == "table" and pois or {}
    local turn = tonumber((str(dist_value):gsub(",", ".")))
    if turn and ((dist_unit == "m" and turn < 100) or (dist_unit == "ft" and turn < 330)) then return {} end
    local marks, taken = {}, {}
    for _, poi in ipairs(list) do -- nearest first, so a nearer one keeps the slot
        local dir = tonumber(poi.dir)
        local slot
        if dir then
            slot = SLOTS[dir]
        else
            slot = not taken.up and "up" or not taken.upleft and "upleft" or "upright"
        end
        if slot and not taken[slot] and PLACE_NAMES[str(poi.kind)] and tonumber(poi.dist_m) and #marks < 3 then
            taken[slot] = true
            marks[#marks + 1] = { slot = slot, kind = str(poi.kind), dist = metres(tonumber(poi.dist_m)), dir = dir,
                id = tonumber(poi.id) and string.format("%.0f", tonumber(poi.id)) or nil }
        end
    end
    return marks
end

--- The list behind the pin button: every kind nearby, nearest first.
function NavState.placePanel(state, model)
    local panel = { rows = {} }
    if model.mode == "nav" then
        panel.turn = model.dist_value .. " " .. model.dist_unit .. " · " .. model.instruction:gsub("\n", " ")
    end
    local nearby = type(state) == "table" and state.nearby
    for _, poi in ipairs(type(nearby) == "table" and nearby or {}) do
        local name = PLACE_NAMES[str(poi.kind)]
        if name and tonumber(poi.dist_m) then
            panel.rows[#panel.rows + 1] = { kind = str(poi.kind), name = name,
                dist = metres(tonumber(poi.dist_m)), dir = tonumber(poi.dir),
                id = tonumber(poi.id) and string.format("%.0f", tonumber(poi.id)) or nil }
        end
    end
    if #panel.rows == 0 then
        panel.empty = type(nearby) == "table" and "Nothing found within 2.5 km."
            or type(state) == "table" and state.places_error == true and "The phone can't reach OpenStreetMap right now."
            or "Looking… the phone needs GPS and a connection."
    end
    return panel
end

--- The route's elevation: { heights, done (0..1), climb }. `climb` is set when a steep
-- stretch is just ahead or under the wheels: { length, up, grade, heights }.
function NavState.profileModel(profile)
    if type(profile) ~= "table" or type(profile.h) ~= "table" then return nil end
    local step, done_m = tonumber(profile.step_m), tonumber(profile.done_m)
    local raw = profile.h
    if not step or not done_m or step <= 0 or #raw < 3 then return nil end
    -- Smooth out the steps of the elevation data.
    local h = {}
    for i = 1, #raw do
        h[i] = (tonumber(raw[math.max(1, i - 1)]) + 2 * tonumber(raw[i]) + tonumber(raw[math.min(#raw, i + 1)])) / 4
    end
    local out = { heights = h, done = math.max(0, math.min(1, done_m / (step * (#h - 1)))) }

    local here = math.floor(done_m / step) + 1
    local soon = here + math.floor(300 / step)
    local window = math.max(1, math.floor(200 / step + 0.5))
    for i = here, math.min(soon, #h - window) do
        if (h[i + window] - h[i]) / (window * step) >= 0.04 then
            local top = i + window
            while top < #h and (h[top + 1] - h[top]) / step >= 0.02 do top = top + 1 end
            while i < top - 1 and (h[i + 1] - h[i]) / step < 0.02 do i = i + 1 end
            local length, up = (top - i) * step, h[top] - h[i]
            if up >= 12 then
                local slice = {}
                for k = i, top do slice[#slice + 1] = h[k] end
                out.climb = { length = metres(length), up = math.floor(up + 0.5),
                    grade = math.floor(up / length * 100 + 0.5), heights = slice }
            end
            break
        end
    end
    return out
end

--- The stations at the destination: { updated, rows = { id, name, free, bikes, goal, goal_m, x, y } }.
-- x, y (metres right/ahead of the rider) are there when the phone knows where the map is drawn from.
function NavState.dockList(docks)
    if type(docks) ~= "table" or type(docks.list) ~= "table" then return nil end
    local rows = {}
    for _, d in ipairs(docks.list) do
        -- The id goes into a request path, so only plain ones are used.
        if str(d.id):match("^[%w%-_]+$") and tonumber(d.free) and #rows < 5 then
            local at = type(d.at) == "table" and { tonumber(d.at[1]), tonumber(d.at[2]) } or {}
            rows[#rows + 1] = { id = str(d.id), name = str(d.name), free = math.floor(tonumber(d.free)),
                bikes = math.floor(tonumber(d.bikes) or 0), goal = metres(tonumber(d.goal_m) or 0),
                goal_m = tonumber(d.goal_m) or 0, x = at[1], y = at[2] }
        end
    end
    if #rows == 0 then return nil end
    return { updated = str(docks.updated), rows = rows }
end

--- The station to suggest: the most free docks, the nearer to the goal on a tie; none when all are full.
function NavState.dockBest(rows)
    local best
    for _, r in ipairs(rows or {}) do
        if r.free > 0 and (not best or r.free > best.free or (r.free == best.free and r.goal_m < best.goal_m)) then best = r end
    end
    return best
end

--- Stations as badges around the arrow (for the big arrow view): up to three with free docks, nearest first.
-- { slot, kind = "dock", free, dist, dir, id }. Where one lies is snapped to the five directions ahead.
function NavState.dockMarks(rows)
    local list = {}
    for _, r in ipairs(rows or {}) do
        if r.x and r.y then
            list[#list + 1] = { r = r, d = math.sqrt(r.x * r.x + r.y * r.y) }
        end
    end
    table.sort(list, function(a, b) return a.d < b.d end)
    local marks, taken = {}, {}
    for _, e in ipairs(list) do
        if #marks < 3 and e.r.free > 0 then
            local angle = math.deg(math.atan2(e.r.x, e.r.y)) -- 0 = straight ahead, positive = right
            local dir = math.max(-90, math.min(90, math.floor(angle / 45 + (angle >= 0 and 0.5 or -0.5)) * 45))
            local slot = SLOTS[dir]
            if slot and not taken[slot] then
                taken[slot] = true
                marks[#marks + 1] = { slot = slot, kind = "dock", free = e.r.free, dist = metres(e.d), dir = dir, id = e.r.id }
            end
        end
    end
    return marks
end

local function xy(p)
    if type(p) ~= "table" then return nil end
    local x, y = tonumber(p[1]), tonumber(p[2])
    if x and y then return { x, y } end
end

--- The route ahead in metres right/ahead of the rider: { points, turn, places }.
function NavState.pathModel(path, pois)
    if type(path) ~= "table" or type(path.points) ~= "table" then return nil end
    local points = {}
    for _, p in ipairs(path.points) do points[#points + 1] = xy(p) end
    if #points < 2 then return nil end
    local places = {}
    for _, poi in ipairs(type(pois) == "table" and pois or {}) do
        local at = xy(poi.at)
        if at and PLACE_NAMES[str(poi.kind)] and tonumber(poi.dist_m) and #places < 3 then
            places[#places + 1] = { x = at[1], y = at[2], kind = str(poi.kind), dist = metres(tonumber(poi.dist_m)),
                id = tonumber(poi.id) and string.format("%.0f", tonumber(poi.id)) or nil }
        end
    end
    local streets = {}
    for _, st in ipairs(type(path.streets) == "table" and path.streets or {}) do
        local pts = {}
        for _, p in ipairs(type(st) == "table" and type(st.p) == "table" and st.p or {}) do pts[#pts + 1] = xy(p) end
        if #pts >= 2 then streets[#streets + 1] = { major = st.major == true, points = pts } end
    end
    return { points = points, turn = xy(path.turn), places = places, streets = streets }
end

-- Clip the segment a-b to the box 0..w x 0..h (Liang-Barsky); returns x0, y0, x1, y1 or nil.
local function clipSegment(ax, ay, bx, by, w, h)
    local t0, t1, dx, dy = 0, 1, bx - ax, by - ay
    for _, e in ipairs({ { -dx, ax }, { dx, w - ax }, { -dy, ay }, { dy, h - ay } }) do
        local p, q = e[1], e[2]
        if p == 0 then
            if q < 0 then return nil end
        else
            local r = q / p
            if p < 0 then if r > t1 then return nil end if r > t0 then t0 = r end
            else if r < t0 then return nil end if r < t1 then t1 = r end end
        end
    end
    return ax + t0 * dx, ay + t0 * dy, ax + t1 * dx, ay + t1 * dy
end

--- How many streets to show: "all", "main" or "off" (the older on/off switch still counts).
-- `settings` is anything with readSetting (KOReader's G_reader_settings, or a stand-in).
function NavState.streetLevel(settings)
    local v = settings and settings:readSetting("ridedisplay_street_level")
    if v == "all" or v == "main" or v == "off" then return v end
    if settings and settings:readSetting("ridedisplay_streets") == false then return "off" end
    return "all"
end
function NavState.nextStreetLevel(level) return ({ all = "main", main = "off", off = "all" })[level] or "all" end
function NavState.filterStreets(streets, level)
    if level == "all" then return streets end
    local out = {}
    if level == "main" then for _, s in ipairs(streets or {}) do if s.major then out[#out + 1] = s end end end
    return out
end

--- The route and the streets around it as polylines in pixels, for a reader that only draws lines.
-- The rider is at (w / 2, h * 0.78), up is ahead, `scale` is pixels per metre. Lines are cut to the box
-- and each is { major, points = { x, y, x, y, ... } } (whole pixels); the route comes first, as `route`.
-- @param path  NavState.pathModel's result
function NavState.mapLines(path, w, h, scale, max_points)
    if type(path) ~= "table" or not path.points then return nil end
    local cx, cy, budget = w / 2, h * 0.78, max_points or 450
    local function project(points, major)
        local out, cur = {}, nil
        for i = 1, #points - 1 do
            local a, b = points[i], points[i + 1]
            local x0, y0, x1, y1 = clipSegment(cx + a[1] * scale, cy - a[2] * scale, cx + b[1] * scale, cy - b[2] * scale, w, h)
            if x0 then
                x0, y0, x1, y1 = math.floor(x0 + 0.5), math.floor(y0 + 0.5), math.floor(x1 + 0.5), math.floor(y1 + 0.5)
                if cur and cur[#cur - 1] == x0 and cur[#cur] == y0 then
                    cur[#cur + 1], cur[#cur + 2] = x1, y1
                else
                    cur = { x0, y0, x1, y1 }
                    out[#out + 1] = { major = major, points = cur }
                end
            else
                cur = nil
            end
        end
        return out
    end
    local route = project(path.points, true)
    local lines, used = {}, 0
    for _, r in ipairs(route) do used = used + #r.points / 2 end
    -- Main streets first, so what is left out is the small stuff.
    for _, major in ipairs({ true, false }) do
        for _, st in ipairs(path.streets or {}) do
            if st.major == major then
                for _, l in ipairs(project(st.points, major)) do
                    if used + #l.points / 2 > budget then break end
                    used = used + #l.points / 2
                    lines[#lines + 1] = l
                end
            end
        end
    end
    local turn
    if path.turn then
        local x, y = cx + path.turn[1] * scale, cy - path.turn[2] * scale
        if x >= 0 and x <= w and y >= 0 and y <= h then turn = { math.floor(x + 0.5), math.floor(y + 0.5) } end
    end
    return { route = route, streets = lines, turn = turn, you = { math.floor(cx), math.floor(cy) } }
end

--- The third cell while Strava records. Its notification title reads like
-- "Ride · 42:10 · 12.6 km" and the text says "Auto-Paused" when you stop.
-- Time goes in the small label and distance in the big value, so both fit.
function NavState.stravaCell(title, text)
    local time, distance
    for part in (title:gsub("·", "\n") .. "\n"):gmatch("([^\n]*)\n") do
        part = part:match("^%s*(.-)%s*$")
        if part:match("^%d+:[%d:]+$") then time = part
        elseif part:match("^[%d%.,]+%s*km$") or part:match("^[%d%.,]+%s*mi$") then distance = part end
    end
    if time and distance then
        local label = text:lower():find("paus", 1, true) and "Paused " or "Strava "
        return { label .. time, distance }
    end
    -- Unknown wording: show whatever there is.
    local any = text ~= "" and text or title
    return any ~= "" and { "Strava", any } or nil
end

--- Build the screen model from a decoded state table.
-- @param state decoded JSON from the phone, or nil
-- @param err   error string when the request failed
-- @param ctx   reader-side info: clock, reader_battery, reader_charging, now (epoch seconds)
local function distanceMetres(text)
    local value, unit = splitDistance(text)
    value = tonumber((str(value):gsub(",", ".")))
    local factor = ({ m = 1, km = 1000, ft = 0.3048, mi = 1609.34, yd = 0.9144 })[str(unit)]
    return value and factor and value * factor or nil
end

--- Cheers at half way and on the last kilometre, once per route. Only when the line is
-- crossed while we're watching. `memory` is kept by the caller; returns a text or nil.
function NavState.cheer(state, memory)
    if type(state) ~= "table" then return nil end
    if state.status ~= "navigating" then
        for key in pairs(memory) do memory[key] = nil end
        return nil
    end
    local done = tonumber(state.completion_percent)
    local left = distanceMetres(state.dist_to_target)
    local text
    if left and left <= 1000 and memory.far and not memory.last then
        memory.last, text = true, "Last kilometre!"
    elseif done and done >= 50 and memory.before_half and not memory.half then
        memory.half = true
        if left and left > 1000 then
            text = "Half way! " .. str(state.dist_to_target):gsub("\194\160", " ") .. " to go"
        end
    end
    if left and left > 1000 then memory.far = true end
    if done and done < 50 then memory.before_half = true end
    return text
end

--- Seconds without an answer before the screen says so; shorter gaps are ridden through.
NavState.STALE_AFTER = 20

--- "No data for 24 s" / "No data for 2 min". Steps of 10 s, then whole minutes, so the
-- screen isn't redrawn at every poll while the phone stays away.
function NavState.staleLabel(age)
    age = math.max(0, math.floor(age))
    if age < 60 then return string.format("No data for %d s", math.floor(age / 10) * 10) end
    return string.format("No data for %d min", math.floor(age / 60))
end

--- The last navigation screen, with the phone silent for `age` seconds: no distance and
-- no arrow (they can't be trusted any more), only the last street and the numbers.
-- @param last the last model of a working navigation screen
function NavState.stale(last, age, ctx)
    local m = {}
    for k, v in pairs(last) do m[k] = v end
    for _, k in ipairs({ "call", "message", "docks", "panel", "apps", "drawer", "confirm", "marks", "notes",
            "path", "map_big", "banner", "profile", "progress", "image", "icon", "dist_value", "dist_unit" }) do
        m[k] = nil
    end
    m.stale = NavState.staleLabel(age)
    if ctx and ctx.clock and m.header and m.header[1] then
        local header = {}
        for i, item in ipairs(m.header) do header[i] = item end
        header[1] = { text = ctx.clock }
        m.header = header
    end
    return m
end

--- The emergency screens (countdown, sending, sent, failed), taking the whole screen.
-- `sos` is the phone's own account of where the alert is; nothing here decides anything.
function NavState.sosModel(sos, header)
    local names = {}
    for _, n in ipairs(type(sos.ok) == "table" and #sos.ok > 0 and sos.ok or sos.to or {}) do
        if str(n) ~= "" then names[#names + 1] = str(n) end
    end
    local m = { mode = "sos", phase = str(sos.phase), header = header, to = #names > 0 and table.concat(names, ", ") or "your contacts",
        dial = sos.dial == true, number = str(sos.number) ~= "" and str(sos.number) or "112" }
    if m.phase == "countdown" then m.left = math.max(0, math.floor(tonumber(sos.left) or 0)) end
    if m.phase == "sent" and tonumber(sos.sent_at) then m.sent = os.date("%H:%M", math.floor(tonumber(sos.sent_at) / 1000)) end
    return m
end

--- The addresses to try when looking for the phone: this reader's own /24 network, in batches
-- of `size`, without the reader itself. Returns nil if `ip` isn't a plain IPv4 address.
function NavState.scanBatches(ip, size)
    local a, b, c, d = str(ip):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
    if not a or tonumber(d) > 255 or tonumber(a) > 255 or tonumber(b) > 255 or tonumber(c) > 255 then return nil end
    local prefix = a .. "." .. b .. "." .. c .. "."
    local batches, batch = {}, {}
    for host = 1, 254 do
        if host ~= tonumber(d) then
            batch[#batch + 1] = prefix .. host
            if #batch >= size then batches[#batches + 1], batch = batch, {} end
        end
    end
    if #batch > 0 then batches[#batches + 1] = batch end
    return batches
end

--- Contact with the phone was lost while an alert was running: the reader cannot tell what was sent.
function NavState.sosLost(header)
    return { mode = "sos", phase = "lost", header = header, to = "", dial = false }
end

local BIKE_TYPES = { city = "City", road = "Road", gravel = "Gravel", cargo = "Cargo", folding = "Folding", ebike = "E-bike" }
NavState.BIKE_ORDER = { "city", "road", "gravel", "cargo", "folding", "ebike" }
NavState.BIKE_ICONS = { city = "bike_city", road = "bike_road", gravel = "bike_gravel", cargo = "bike_cargo",
    folding = "bike_folding", ebike = "bike_ebike" }

--- The chip on the ready screen, and the nearest stations when riding a shared bike.
function NavState.bikeModel(bike)
    local kind, type_ = str(bike.kind), str(bike.type)
    local chip
    if kind == "own" then chip = "My bike · " .. (BIKE_TYPES[type_] or "City")
    elseif kind == "shared" then chip = "Shared" .. (str(bike.city) ~= "" and (" · " .. str(bike.city)) or " bike")
    else chip = "Which bike?" end
    local near = {}
    if kind == "shared" and type(bike.near) == "table" then
        for _, st in ipairs(bike.near) do
            near[#near + 1] = { id = str(st.id), text = string.format("%s · %d bikes, %d docks", str(st.name),
                tonumber(st.bikes) or 0, tonumber(st.free) or 0), name = str(st.name),
                bikes = math.floor(tonumber(st.bikes) or 0), free = math.floor(tonumber(st.free) or 0) }
        end
    end
    local apps = {}
    if type(bike.apps) == "table" then
        for _, a in ipairs(bike.apps) do
            if str(a.id) ~= "" then apps[#apps + 1] = { id = str(a.id), name = str(a.name) } end
        end
    end
    local note = kind == "shared" and bike.none_near == true and "No shared bikes near you right now" or nil
    return { chip = chip, apps = apps, note = note, icon = kind == "shared" and "bike_shared" or NavState.BIKE_ICONS[type_] or "bike_city", near = near }
end

--- The picker: own or shared, the type of an own bike, and whether to remember it for this city.
function NavState.bikePick(bike)
    local types = {}
    for _, t in ipairs(NavState.BIKE_ORDER) do
        types[#types + 1] = { id = t, name = BIKE_TYPES[t], icon = NavState.BIKE_ICONS[t], on = str(bike.type) == t }
    end
    return { kind = str(bike.kind), shared_here = bike.shared_here == true, city = str(bike.city),
        remember = bike.remember == true, types = types }
end

function NavState.model(state, err, ctx)
    ctx = ctx or {}
    local model = baseModel(state, err)
    model.media = mediaModel(state)
    model.call = callModel(state)
    model.message = messageModel(state)

    local header = {}
    if ctx.clock then header[#header + 1] = { text = ctx.clock } end
    if type(state) == "table" and str(state.rain) ~= "" then header[#header + 1] = { text = str(state.rain), low = true } end
    local phone = type(state) == "table" and type(state.phone) == "table" and state.phone or {}
    header[#header + 1] = percent("Phone", phone.battery, phone.charging == true)
    header[#header + 1] = percent("Reader", ctx.reader_battery, ctx.reader_charging)
    if ctx.sleep_on then header[#header + 1] = { text = "Sleep on" } end
    if type(state) == "table" and state.focus == true then header[#header + 1] = { text = "Focus" } end
    -- A cheer takes the header's words for a few seconds.
    if ctx.cheer then header = { { text = ctx.cheer, low = true } } end
    if type(state) == "table" and str(state.route_problem) ~= "" then model.route_problem = str(state.route_problem) end
    model.header = header
    -- The emergency button: its ring in the header, and its screens over everything else.
    local sos = type(state) == "table" and type(state.sos) == "table" and state.sos or nil
    if sos and str(sos.phase) ~= "" and sos.phase ~= "idle" then return NavState.sosModel(sos, header) end
    if sos and sos.ready == true then model.sos_button = true end
    -- A newer plugin version is waiting: a small bar on the ready screen, never while riding.
    if ctx.update and model.mode == "message" and model.title == "Ready" then model.update = ctx.update end

    -- Saved places to start a route from, on the "Ready" screen.
    model.can_open_apps = type(state) == "table" and state.can_open_apps == true
    if model.mode == "message" and (model.title == "Ready" or model.summary) and type(state.places) == "table" then
        local places = {}
        for _, name in ipairs(state.places) do
            if str(name) ~= "" then places[#places + 1] = str(name) end
        end
        if #places > 0 then model.places = places end
    end

    if model.mode == "message" and model.title == "Ready" then model.settings_button = true end
    -- "My bike": a chip on the ready screen, and the picker behind it.
    if model.mode == "message" and model.title == "Ready" and type(state) == "table" and type(state.bike) == "table" then
        model.bike = NavState.bikeModel(state.bike)
        if ctx.bike_open then model.bikepick, model.places = NavState.bikePick(state.bike), nil end
    end

    -- What the rider switched on, in their order (all of it with an older Velin).
    local order = type(state) == "table" and type(state.display) == "table" and state.display
        or { "speed", "map", "pois", "sky", "media", "strava", "comms" }
    local shown = {}
    for _, key in ipairs(order) do shown[str(key)] = true end
    if not shown.media then model.media, model.hide_media = nil, true end
    if not shown.comms then model.call, model.message = nil, nil end

    -- Speed and Strava follow "To go" and "Arrive"; without either, the street stays.
    if model.mode == "nav" then
        local extra = {}
        for _, key in ipairs(order) do
            if str(key) == "speed" and tonumber(state.speed_kmh) then
                extra[#extra + 1] = { "km/h", tostring(math.floor(tonumber(state.speed_kmh) + 0.5)) }
            elseif str(key) == "strava" and type(state.strava) == "table" then
                extra[#extra + 1] = NavState.stravaCell(str(state.strava.title), str(state.strava.text))
            end
        end
        if state.strava_start == true then
            extra[#extra + 1] = { "Strava", "", action = "strava" }
        end
        if #extra > 0 then
            model.cells[3] = nil
            for _, cell in ipairs(extra) do model.cells[#model.cells + 1] = cell end
        end
    end

    -- Where the sun is judged: the destination if known, else where you are.
    local lat, lon
    if type(state) == "table" then
        lat = tonumber(state.dest_lat) or tonumber(state.sun_lat)
        lon = tonumber(state.dest_lon) or tonumber(state.sun_lon)
    end
    if lat and lon and ctx.now then model.dark = NavState.isDark(lat, lon, ctx.now) end

    -- How much of the route is done (CoMaps says; other apps don't).
    if model.mode == "nav" and tonumber(state.completion_percent) then
        model.progress = math.max(0, math.min(100, math.floor(tonumber(state.completion_percent)))) / 100
    end

    if model.mode == "nav" then model.profile = NavState.profileModel(state.profile) end

    -- A newer Velin: it has the place button.
    model.places_button = type(state) == "table" and type(state.display) == "table"
    if model.mode == "nav" and shown.map and not model.call and not model.message then
        model.path = NavState.pathModel(state.path, shown.pois and state.pois or nil)
        -- The big line is the normal view; a tap switches to the big arrow and back.
        if model.path and not ctx.arrow_view then model.map_big = true end
    end

    -- The list pulled up from below, only when the player has one and nothing more urgent is up.
    if ctx.queue_open and model.media and model.media.queue and not model.call and not model.panel then
        model.drawer = model.media.queue
    end

    -- App tiles, only if switched on in Velin.
    if type(state) == "table" and type(state.apps) == "table" and #state.apps > 0 then
        model.apps_button = true
        if ctx.apps_open and not model.call then
            local rows = {}
            for i, app in ipairs(state.apps) do
                rows[#rows + 1] = { id = tostring(i - 1), name = str(app.name), kind = str(app.kind) }
            end
            model.apps, model.drawer = rows, nil
        end
    end
    if model.places_button and ctx.places_open then
        model.panel, model.drawer = NavState.placePanel(state, model), nil
    end

    if model.mode == "nav" then
        -- Places go around the arrow when their direction is known.
        local marks
        local climbing = model.profile and model.profile.climb
        local list = {}
        for _, poi in ipairs(type(state.pois) == "table" and state.pois or {}) do list[#list + 1] = poi end
        local parking = shown.pois and type(state.parking) == "table" and state.parking or nil
        if parking then
            table.insert(list, 1, { kind = "parking", dist_m = parking.dist_m, dir = parking.dir })
        end
        if shown.pois and not model.call and not model.message and not climbing then
            marks = NavState.placeMarks(list, model.dist_value, model.dist_unit)
            if marks and #marks > 0 then model.marks = marks end
        end
        -- One group of lines per kind, in the rider's order; two lines fit.
        local groups = {}
        -- A roof before the rain and a place to lock up come first.
        local pressing = {}
        for _, poi in ipairs(shown.pois and list or {}) do
            if str(poi.kind) == "shelter" and tonumber(poi.dist_m) then
                pressing[#pressing + 1] = "Shelter on your way: " .. metres(tonumber(poi.dist_m))
            end
        end
        if parking and tonumber(parking.goal_m) then
            pressing[#pressing + 1] = "Bike parking " .. metres(tonumber(parking.goal_m)) .. " from goal"
        end
        if #pressing > 0 then groups[#groups + 1] = pressing end
        for _, key in ipairs(order) do
            if str(key) == "pois" then
                -- Without directions the places are named in a line instead.
                local places = NavState.placeNotes(not marks and not climbing and state.pois or nil, state.dock)
                if #places > 0 then groups[#groups + 1] = places end
            elseif str(key) == "sky" then
                local sky = {}
                sky[#sky + 1] = NavState.daylightNote(lat, lon, ctx.now, tonumber(state.time_left_s))
                sky[#sky + 1] = NavState.windNote(state.wind, state.heading)
                if #sky > 0 then groups[#groups + 1] = { table.concat(sky, " · ") } end
            end
        end
        local notes = {}
        for n, group in ipairs(groups) do
            local room = 2 - #notes - (#groups - n) -- leave a line for each later group
            for i = 1, math.min(#group, room) do notes[#notes + 1] = group[i] end
        end
        if #notes > 0 then model.notes = notes end
    end
    if model.mode == "nav" and shown.pois and not model.call and not model.message then
        model.docks = NavState.dockList(state.docks)
        if model.docks then
            model.marks, model.notes = nil, nil -- the stations take that room
            local mapped = false
            for _, row in ipairs(model.docks.rows) do
                if row.id == ctx.dock_ask then model.confirm = row end
                if row.x and row.y then mapped = true end
            end
            local best = NavState.dockBest(model.docks.rows)
            if mapped and model.path and not ctx.arrow_view then
                -- On the map: a dot with the number of free docks for each station, the best one suggested.
                model.docks.on_map = true
                model.docks.best = best and best.id or nil
                model.path.docks = {}
                for _, row in ipairs(model.docks.rows) do
                    if row.x and row.y then
                        model.path.docks[#model.path.docks + 1] = { id = row.id, x = row.x, y = row.y, free = row.free,
                            best = best ~= nil and best.id == row.id }
                    end
                end
            elseif mapped then
                -- The big arrow without the map: badges around the arrow (free docks, distance, direction).
                local marks = NavState.dockMarks(model.docks.rows)
                if #marks > 0 then
                    model.docks.badges = true
                    model.marks = marks
                end
            end
        end
    end

    -- A tapped place: ask first, as it replaces the route.
    if ctx.place_ask and type(state) == "table" then
        for _, list in ipairs({ state.pois or {}, state.nearby or {} }) do
            for _, poi in ipairs(type(list) == "table" and list or {}) do
                local id = tonumber(poi.id) and string.format("%.0f", tonumber(poi.id))
                if id == ctx.place_ask and PLACE_NAMES[str(poi.kind)] and tonumber(poi.dist_m) and not model.confirm then
                    model.confirm = { title = "Ride there?", name = PLACE_NAMES[str(poi.kind)],
                        text = metres(tonumber(poi.dist_m)) .. " away"
                            .. (model.mode == "nav" and "\nThis replaces your route in CoMaps." or ""),
                        action = "place/" .. id }
                end
            end
        end
    end

    -- A destination shared to Velin: ask before it replaces anything.
    if type(state) == "table" and type(state.pending) == "table" and not model.confirm and not model.call
            and str(state.pending.id) ~= "" and str(state.pending.id) ~= str(ctx.pending_skip) then
        local name = str(state.pending.name)
        model.confirm = { title = "Ride there?", name = name ~= "" and name or "Shared place",
            text = "Shared from your phone" .. (model.mode == "nav" and "\nThis replaces your route in CoMaps." or ""),
            action = "place/" .. str(state.pending.id),
            decline = model.mode == "nav" and "Keep my route" or "Not now" }
        -- Which app guides there, and keeping it for later.
        local apps = {}
        for _, a in ipairs(type(state.pending.apps) == "table" and state.pending.apps or {}) do
            if str(a.id) ~= "" then apps[#apps + 1] = { id = str(a.id), name = str(a.name) ~= "" and str(a.name) or str(a.id) } end
        end
        if #apps > 0 then
            model.confirm.apps = apps
            model.confirm.save = "save/" .. str(state.pending.id)
            model.confirm.decline = "Not now"
        end
    end

    return model
end

-- Stable text form of a model, to tell whether the screen would change.
local function serialize(v, out)
    local t = type(v)
    if t == "table" then
        local entries = {}
        for k, val in pairs(v) do entries[#entries + 1] = { tostring(k), val } end
        table.sort(entries, function(a, b) return a[1] < b[1] end)
        out[#out + 1] = "{"
        for _, e in ipairs(entries) do
            out[#out + 1] = e[1] .. "="
            serialize(e[2], out)
            out[#out + 1] = ","
        end
        out[#out + 1] = "}"
    else
        out[#out + 1] = t .. ":" .. tostring(v)
    end
    return out
end

function NavState.key(model)
    return table.concat(serialize(model, {}))
end

--- True when two models would draw the same screen.
function NavState.same(a, b)
    if a == nil or b == nil then return false end
    return NavState.key(a) == NavState.key(b)
end

--- Is it dark (sun below the horizon) at lat/lon at the given UTC epoch?
-- Standard sunrise equation; good to a few minutes, which is plenty for a frontlight.
function NavState.isDark(lat, lon, epoch)
    local rad, deg = math.pi / 180, 180 / math.pi
    local jd = epoch / 86400 + 2440587.5
    local n = math.floor(jd - 2451545.0 + 0.0008 + 0.5)
    local jstar = n - lon / 360
    local M = (357.5291 + 0.98560028 * jstar) % 360
    local C = 1.9148 * math.sin(M * rad) + 0.02 * math.sin(2 * M * rad) + 0.0003 * math.sin(3 * M * rad)
    local lambda = (M + C + 180 + 102.9372) % 360
    local transit = 2451545.0 + jstar + 0.0053 * math.sin(M * rad) - 0.0069 * math.sin(2 * lambda * rad)
    local sin_d = math.sin(lambda * rad) * math.sin(23.4397 * rad)
    local cos_d = math.cos(math.asin(sin_d))
    local cos_w = (math.sin(-0.833 * rad) - math.sin(lat * rad) * sin_d) / (math.cos(lat * rad) * cos_d)
    if cos_w > 1 then return true end    -- polar night
    if cos_w < -1 then return false end  -- midnight sun
    local w = math.acos(cos_w) * deg
    local rise, set = transit - w / 360, transit + w / 360
    return jd < rise or jd > set
end

--- The action of the first region containing (x, y). Regions: { x, y, w, h, action }.
function NavState.findRegion(regions, x, y)
    for _, r in ipairs(regions or {}) do
        if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then return r.action end
    end
    return nil
end

--- Which control-row button a tap hit. The row is the bottom `row_h` pixels;
-- `btn_w`-wide buttons sit at its right end: prev, play/pause, next, volume -, volume +.
-- Returns a phone command like "media/toggle", or nil.
function NavState.hitTest(x, y, w, h, row_h, btn_w, media)
    if not media or not media.controls then return nil end
    if y < h - row_h or x < 0 or x > w then return nil end
    local slot = math.floor((w - x) / btn_w) -- 0 = rightmost
    local next_cmd, prev_cmd = "next", "prev"
    if media.skip then next_cmd, prev_cmd = "fwd30", "back30" end
    local cmd = ({ [0] = "volup", "voldown", next_cmd, "toggle", prev_cmd })[slot]
    return cmd and ("media/" .. cmd) or nil
end

--- The media buttons, left to right, as icon names.
function NavState.mediaButtons(media)
    if not media or not media.controls then return {} end
    return {
        media.skip and "media_back30" or "media_prev",
        media.playing and "media_pause" or "media_play",
        media.skip and "media_fwd30" or "media_next",
        "vol_down",
        "vol_up",
    }
end

--- Which header items fit in `available` pixels, given each item's width; in priority order.
function NavState.fitHeader(widths, gap, available)
    local used, count = 0, 0
    for i, wd in ipairs(widths) do
        local need = wd + (i > 1 and gap or 0)
        if used + need > available then break end
        used, count = used + need, i
    end
    return count
end

--- The default gateway from /proc/net/route text (the phone, on its hotspot).
function NavState.gatewayFromRoute(text)
    for line in str(text):gmatch("[^\n]+") do
        local iface, dest, gw = line:match("^(%S+)%s+(%x+)%s+(%x+)")
        if iface and dest == "00000000" and gw ~= "00000000" then
            -- Little-endian hex: "0102A8C0" -> 192.168.2.1
            local b = {}
            for i = 7, 1, -2 do b[#b + 1] = tonumber(gw:sub(i, i + 1), 16) end
            return table.concat(b, ".")
        end
    end
    return nil
end

return NavState
