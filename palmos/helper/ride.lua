-- ride.lua: what Velin sends (JSON) -> the lines the Ride app draws, through velin-nav's navstate.lua
-- (ride/navstate.lua, an unchanged copy of koreader/ridedisplay.koplugin/navstate.lua: tools/sync-palmos.sh).
--   lua ride.lua model STATE.json [age=seconds] [skip=id]   -> "key|value..." lines, Windows-1252
--   lua ride.lua error TEXT                                 -> the same for "no phone"
--   lua ride.lua gateway < /proc/net/route                  -> the phone's address on its hotspot
package.path = "./ride/?.lua;" .. package.path
local NavState = require("navstate")
local mode = arg[1]
if mode == "gateway" then
  local g = NavState.gatewayFromRoute(io.read("*a"))
  if g then print(g) end
  os.exit(0)
end

local s, pos
local function utf8char(u)
  if u < 128 then return string.char(u) end
  if u < 2048 then return string.char(192 + math.floor(u / 64), 128 + u % 64) end
  return string.char(224 + math.floor(u / 4096), 128 + math.floor(u / 64) % 64, 128 + u % 64)
end
local esc = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" }
local function str()
  local out = {}
  pos = pos + 1
  while true do
    local i = s:find('["\\]', pos)
    if not i then error("bad JSON") end
    out[#out + 1] = s:sub(pos, i - 1)
    if s:sub(i, i) == '"' then pos = i + 1; return table.concat(out) end
    local c = s:sub(i + 1, i + 1)
    if c == "u" then out[#out + 1] = utf8char(tonumber(s:sub(i + 2, i + 5), 16) or 63); pos = i + 6
    else out[#out + 1] = esc[c] or c; pos = i + 2 end
  end
end
local function value()
  pos = s:find("[^ \t\r\n]", pos)
  local c = s:sub(pos, pos)
  if c == '"' then return str() end
  if c == "{" or c == "[" then
    local t, close, n = {}, c == "{" and "}" or "]", 0
    pos = s:find("[^ \t\r\n]", pos + 1)
    if s:sub(pos, pos) == close then pos = pos + 1; return t end
    while true do
      local k
      if c == "{" then pos = s:find('"', pos); k = str(); pos = s:find(":", pos, true) + 1
      else n = n + 1; k = n end
      t[k] = value()
      local i = s:find("[,%]}]", pos)
      pos = i + 1
      if s:sub(i, i) ~= "," then return t end
    end
  end
  local a, b = s:find("^[-+%.%w]+", pos)
  local w = s:sub(a, b); pos = b + 1
  if w == "true" then return true elseif w == "false" then return false elseif w == "null" then return nil end
  return tonumber(w)
end

local win = { [8364] = 128, [8230] = 133, [8216] = 145, [8217] = 146, [8220] = 147, [8221] = 148, [8226] = 149, [8211] = 150, [8212] = 151 }
local emoji = (pcall(require, "emoji") and require("emoji")) or function() end   -- emoji.lua: text for emoji
local function palm(t)   -- UTF-8 -> Windows-1252, no separators or newlines
  t = tostring(t or ""):gsub("[\r\n\t]", " "):gsub("|", "/")
  return (t:gsub("[\192-\255][\128-\191]*", function(ch)
    local b = { ch:byte(1, -1) }
    local u = b[1] % (#b == 2 and 32 or #b == 3 and 16 or 8)
    for i = 2, #b do u = u * 64 + b[i] % 64 end
    if u >= 160 and u < 256 then return string.char(u) end
    if win[u] then return string.char(win[u]) end
    return emoji(u) or "?"
  end))
end
local function put(...)
  local out = {}
  for i = 1, select("#", ...) do out[i] = palm((select(i, ...))) end
  io.write(table.concat(out, "|"), "\n")
end

local MAP_W, MAP_H = 402, 186
local street_level = "off"
local s_state
local model
if mode == "error" then
  model = NavState.model(nil, arg[2], {})
else
  local f = assert(io.open(arg[2], "rb"))
  s, pos = f:read("*a"), 1
  f:close()
  local ok, state = pcall(value)
  if not ok or type(state) ~= "table" then state = nil end
  s_state = state
  local age, skip = tonumber(arg[3] or ""), arg[4]
  local ui, ask, level = arg[5] or "", arg[6] or "", arg[7] or ""
  if level ~= "main" and level ~= "all" then level = "off" end
  street_level = level
  -- "d:<id>" is a station being asked about, a plain id a place
  local ctx = { now = os.time(), pending_skip = skip ~= "" and skip or nil, places_open = ui == "places", apps_open = ui == "apps", queue_open = ui == "queue",
    place_ask = ask ~= "" and ask:sub(1, 2) ~= "d:" and ask or nil, dock_ask = ask:sub(1, 2) == "d:" and ask:sub(3) or nil }
  model = NavState.model(state, not state and "Velin sent data this can't read" or nil, ctx)
  if age and age >= NavState.STALE_AFTER and model.mode == "nav" then model = NavState.stale(model, age, ctx) end
end

put("mode", model.mode)
if model.route_problem then put("rprob", model.route_problem) end
if model.dark then put("dark", "1") end
if model.media and model.media.queue then put("qbtn", "1") end
if model.drawer and model.media and model.media.queue then
  put("queue", "1")
  for i, q in ipairs(model.drawer) do
    if i <= 6 then put("qrow", q.id, q.artist ~= "" and (q.title .. " - " .. q.artist) or q.title) end
  end
end
if model.sos_button then put("sosbtn", "1") end
if model.places_button then put("pin", "1") end
if model.apps_button then put("appsbtn", "1") end
if model.panel then   -- the list behind the pin: kinds nearby, nearest first
  put("panel", "1")
  if model.panel.empty then put("pempty", model.panel.empty) end
  for i, r in ipairs(model.panel.rows or {}) do if i <= 6 then put("prow", r.id or "", r.name, r.dist) end end
end
if model.apps then
  put("apps", "1")
  for i, a in ipairs(model.apps) do if i <= 6 then put("arow", a.id, a.name) end end
end
if model.mode == "sos" then   -- the emergency screens: phase, seconds left, who, may it dial, the number, when sent
  put("sos", model.phase, model.left or "", model.to, model.dial and "1" or "0", model.number, model.sent or "")
end
for _, h in ipairs(model.header or {}) do put("head", h.text) end
if model.stale then put("stale", model.stale) end
if model.mode == "nav" then
  if model.icon then put("icon", model.icon) end
  if model.dist_value then put("dist", model.dist_value, model.dist_unit) end
  for line in tostring(model.instruction or model.street or ""):gmatch("[^\n]+") do put("instr", line) end
  if model.banner then put("banner", model.banner) end
  for _, c in ipairs(model.cells or {}) do put("cell", c[1], c[2], c.action or "") end
  if model.progress then put("progress", tostring(math.floor(model.progress * 100))) end
  for _, n in ipairs(model.notes or {}) do put("note", n) end
  -- The climb ahead: up to 48 heights scaled 0..100, where you are (percent), and the steep stretch just ahead.
  local pf = model.profile
  if pf and pf.heights and #pf.heights >= 3 then
    local lo, hi = math.huge, -math.huge
    for _, v in ipairs(pf.heights) do lo, hi = math.min(lo, v), math.max(hi, v) end
    local n, out = math.min(48, #pf.heights), {}
    for i = 1, n do
      local v = pf.heights[1 + math.floor((i - 1) * (#pf.heights - 1) / math.max(1, n - 1) + 0.5)]
      out[i] = math.floor((v - lo) / math.max(10, hi - lo) * 100 + 0.5)
    end
    put("prof", math.floor(pf.done * 100), table.concat(out, ","))
    if pf.climb then put("climb", pf.climb.length, pf.climb.up, pf.climb.grade) end
  end
  -- The street map: lines in the app's own pixels (a 402 x 232 box, you at the bottom), the route first.
  -- Pixels per metre: fixed, unless stations lie around the goal; then the picture is fitted to take them in.
  local scale = 0.62
  if model.path and model.path.docks then
    local far, side = 150, 40
    for _, p in ipairs(model.path.points) do far, side = math.max(far, p[2]), math.max(side, math.abs(p[1])) end
    for _, d in ipairs(model.path.docks) do
      far, side = math.max(far, math.min(d.y + 30, far * 1.4)), math.max(side, math.min(math.abs(d.x) + 30, side * 2))
    end
    scale = math.min(0.62, (MAP_H * 0.78 - 24) / far, (MAP_W / 2 - 24) / side)
  end
  local map = model.path and NavState.mapLines(model.path, MAP_W, MAP_H, scale, 420)
  if map then
    put("lvl", street_level)
    if street_level == "off" then map.streets = {}
    elseif street_level == "main" then
      local keep = {}
      for _, s in ipairs(map.streets) do if s.major then keep[#keep + 1] = s end end
      map.streets = keep
    end
    put("you", map.you[1], map.you[2])
    if map.turn then put("turn", map.turn[1], map.turn[2]) end
    for _, l in ipairs(map.route) do put("rt", table.concat(l.points, ",")) end
    for _, l in ipairs(map.streets) do put("st", l.major and "1" or "0", table.concat(l.points, ",")) end
    -- Stations: where they lie in the box, the free docks, whether it is the suggested one, its id.
    local cx, cy = MAP_W / 2, MAP_H * 0.78
    for i, d in ipairs(model.path.docks or {}) do
      if i <= 5 then
        local px = math.max(16, math.min(MAP_W - 16, math.floor(cx + d.x * scale)))
        local py = math.max(16, math.min(MAP_H - 16, math.floor(cy - d.y * scale)))
        put("dk", px, py, d.free, d.best and "1" or "0", d.id)
      end
    end
    -- Places along the way, as little boxes on the map: kind, distance, id.
    for i, pl in ipairs(model.path.places or {}) do
      if i <= 3 and pl.id then
        local px = math.max(30, math.min(MAP_W - 30, math.floor(cx + pl.x * scale)))
        local py = math.max(14, math.min(MAP_H - 14, math.floor(cy - pl.y * scale)))
        put("pl", px, py, pl.kind, pl.dist, pl.id)
      end
    end
  end
  -- The suggested station: a bar under the map with Go.
  if model.docks and model.docks.on_map and model.docks.best then
    for _, d in ipairs(model.docks.rows) do
      if d.id == model.docks.best then put("dbest", d.id, d.name, d.free, d.goal) end
    end
  end
  -- The big arrow without the map: places and stations as badges (slot, kind, distance, direction, id, free).
  for i, m in ipairs(model.marks or {}) do
    if i <= 3 then put("mark", m.slot, m.kind, m.dist, m.dir or "", m.id or "", m.free or "") end
  end
else
  put("title", model.title)
  for line in tostring(model.detail or ""):gmatch("[^\n]+") do put("detail", line) end
  for _, name in ipairs(model.places or {}) do put("place", name) end
  -- My bike: the chip, the nearest stations and the picker (the app opens the picker itself)
  local b = model.bike
  if b and not model.confirm then
    put("bike", b.chip, b.note or "")
    for _, ap in ipairs(b.apps or {}) do put("bapp", ap.id, ap.name) end
    for i, st in ipairs(b.near or {}) do if i <= 4 then put("bnear", st.id, st.text) end end
    local state = s_state
    local pk = state and type(state.bike) == "table" and NavState.bikePick(state.bike)
    if pk then
      put("pick", pk.kind, pk.shared_here and "1" or "0", pk.city, pk.remember and "1" or "0")
      for _, t in ipairs(pk.types) do put("ptype", t.id, t.name, t.on and "1" or "0") end
    end
  end
end
local m = model.media
if m then put("media", m.controls and "1" or "0", m.playing and "1" or "0", m.skip and "1" or "0", m.text) end
if model.call then put("call", model.call.ringing and "1" or "0", model.call.title, model.call.name) end
if model.message then put("msg", model.message.can_reply and "1" or "0", model.message.from, model.message.text) end
local c = model.confirm
if c and not c.action and c.id and c.goal then   -- a station: "Ride to this dock?"
  c = { action = "dock/" .. c.id, title = "Ride to this dock?", name = c.name, decline = "Keep my route" }
end
if c and c.action then
  put("confirm", c.action, c.title, c.name, c.decline or "No")
end
