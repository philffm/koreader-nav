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
        return { mode = "message", title = "No phone", detail = err or "No data yet" }
    end
    local status = str(state.status)
    if status == "no_permission" then
        return { mode = "message", title = "Grant access", detail = "Open RideLink on the phone and allow CoMaps access." }
    elseif status == "no_comaps" then
        return { mode = "message", title = "CoMaps not found", detail = "Install CoMaps on the phone." }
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
        return { text = "Media: allow access in RideLink", controls = false, playing = false }
    end
    local title, artist = str(m.title), str(m.artist)
    local text = "Nothing playing"
    if title ~= "" then
        text = artist ~= "" and (title .. " · " .. artist) or title
    end
    return { text = text, controls = true, playing = m.playing == true,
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

--- Build the screen model from a decoded state table.
-- @param state decoded JSON from the phone, or nil
-- @param err   error string when the request failed
-- @param ctx   reader-side info: clock, reader_battery, reader_charging, now (epoch seconds)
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
    if type(state) == "table" and state.focus == true then header[#header + 1] = { text = "Focus" } end
    model.header = header

    -- Saved places to start a route from, on the "Ready" screen.
    model.can_open_apps = type(state) == "table" and state.can_open_apps == true
    if model.mode == "message" and model.title == "Ready" and type(state.places) == "table" then
        local places = {}
        for _, name in ipairs(state.places) do
            if str(name) ~= "" then places[#places + 1] = str(name) end
        end
        if #places > 0 then model.places = places end
    end

    -- Strava replaces the street cell while it's recording.
    if model.mode == "nav" and type(state.strava) == "table" then
        local t = str(state.strava.text)
        if t == "" then t = str(state.strava.title) end
        if t ~= "" then model.cells[3] = { "Strava", t } end
    end

    if type(state) == "table" and tonumber(state.dest_lat) and tonumber(state.dest_lon) and ctx.now then
        model.dark = NavState.isDark(tonumber(state.dest_lat), tonumber(state.dest_lon), ctx.now)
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
