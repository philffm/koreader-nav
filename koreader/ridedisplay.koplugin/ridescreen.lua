--[[--
Fullscreen ride display.

Top to bottom: header (clock, batteries, Focus), call banner when the phone
rings, navigation (design A) or a status message, message strip, and the
control row (media + rotate). Polls the phone, redraws only on change, keeps
the reader awake, and switches night mode at sunset. Close (top right), long-press or Back closes.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local PluginShare = require("pluginshare")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local bit = require("bit")
local logger = require("logger")
local InfoMessage = require("ui/widget/infomessage")
local NavState = require("navstate")
local Screen = Device.screen

local BOLD = "NotoSans-Bold.ttf"
local REGULAR = "NotoSans-Regular.ttf"
local FULL_REFRESH_EVERY = 20 -- clear e-ink ghosting every N redraws
local WHITE, BLACK = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK

local RideScreen = InputContainer:extend{
    fetch = nil,        -- function() -> state table or nil, error string
    command = nil,      -- function(path) e.g. "media/toggle", "call/answer"
    set_night = nil,    -- function(dark) switches night mode + frontlight
    image_file = nil,   -- function(path) -> local file of the phone's arrow picture, or nil
    icons_dir = nil,
    interval = 2,       -- seconds between polls
    on_close = nil,
}

-- Font size as a fraction of the screen's short side, so text is the same size in both orientations.
local function face(name, frac)
    local scale = Screen:scaleBySize(1000) / 1000
    local short = math.min(Screen:getWidth(), Screen:getHeight())
    return Font:getFace(name, math.max(8, math.floor(short * frac / scale)))
end

function RideScreen:init()
    -- The ride display has its own orientation; the reader's comes back on close.
    self.orig_rotation = Screen:getRotationMode()
    local saved = G_reader_settings:readSetting("ridedisplay_rotation")
    if saved and saved ~= self.orig_rotation then Screen:setRotationMode(saved) end
    self:updateDimen()
    self.covers_fullscreen = true
    if Device:isTouchDevice() then
        local whole = function() return self.dimen end
        -- Holding closes the display, except on the SOS button, where it starts the alert.
        self.ges_events.HoldPress = { GestureRange:new{ ges = "hold", range = whole } }
        self.ges_events.HoldRelease = { GestureRange:new{ ges = "hold_release", range = whole } }
        self.ges_events.TapControl = { GestureRange:new{ ges = "tap", range = whole } }
        -- As in KOReader: a swipe up or down along the left edge changes the front light.
        self.ges_events.EdgeSwipe = { GestureRange:new{ ges = "swipe", range = whole } }
    end
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
        -- Page-turn keys (Kindle Oasis, Kobo Libra) and Bluetooth remotes that send them.
        self.key_events.KeyPlayPause = { { Device.input.group.PgFwd } }
        self.key_events.KeyNext = { { Device.input.group.PgBack } }
    end
    self.redraws = 0
    self.regions = {}
    self.line_cache = {}
    self.model = NavState.model(nil, "Connecting…", self:context())
    self[1] = self:build(self.model)

    -- Stay awake for the whole ride.
    self.keep_awake = G_reader_settings:nilOrTrue("ridedisplay_keep_awake")
    if self.keep_awake then
        UIManager:preventStandby()
        self.prev_pause_auto_suspend = PluginShare.pause_auto_suspend
        PluginShare.pause_auto_suspend = true
    end

    self.poll_task = function() self:poll() end
    self.watch_task = function() self:watch() end
    self.last_poll_at = os.time()
    UIManager:scheduleIn(0.5, self.poll_task)
    UIManager:scheduleIn(15, self.watch_task)
end

function RideScreen:updateDimen()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local short = math.min(self.dimen.w, self.dimen.h)
    self.row_h = math.floor(short * 0.15)
    self.header_h = math.floor(short * 0.09)
    self.btn_w = math.floor(short * 0.115)
    self.line = math.max(2, math.floor(short * 0.005))
end

--- Reader-side facts for the model: clock, battery, time.
function RideScreen:context()
    local powerd = Device:getPowerDevice()
    local ok, capacity = pcall(powerd.getCapacity, powerd)
    local ok2, charging = pcall(powerd.isCharging, powerd)
    return {
        clock = os.date("%H:%M"),
        reader_battery = ok and capacity or nil,
        reader_charging = ok2 and charging or false,
        now = os.time(),
        update = self.update_version and self.update_version() or nil,
        dock_ask = self.dock_ask_until and os.time() < self.dock_ask_until and self.dock_ask or nil,
        arrow_view = self.arrow_view,
        pending_skip = self.pending_skip,
        place_ask = self.place_ask_until and os.time() < self.place_ask_until and self.place_ask or nil,
        cheer = self.cheer_until and os.time() < self.cheer_until and self.cheer_text or nil,
        queue_open = self.queue_until ~= nil and os.time() < self.queue_until,
        apps_open = self.apps_until ~= nil and os.time() < self.apps_until,
        sleep_on = not self.keep_awake,
        bike_open = self.bike_until ~= nil and os.time() < self.bike_until,
        places_open = self.places_until ~= nil and os.time() < self.places_until,
    }
end

function RideScreen:show(model, force_full)
    self.model = model
    -- What was decided, once per change: so a missing map can be explained from the log.
    local why = string.format("mode=%s map_big=%s path=%s call=%s message=%s docks=%s panel=%s arrow_view=%s",
        tostring(model.mode), tostring(model.map_big), tostring(model.path ~= nil), tostring(model.call ~= nil),
        tostring(model.message ~= nil), tostring(model.docks ~= nil), tostring(model.panel ~= nil), tostring(self.arrow_view))
    if why ~= self.last_why then
        self.last_why = why
        logger.info("RideDisplay: " .. why)
    end
    -- Every redraw builds all widgets anew; the old ones hold bitmaps (icons, text) that
    -- must be released, or a long ride with a moving map slowly eats the reader's memory.
    local old = self[1]
    self[1] = self:build(model)
    if old and old.free then pcall(old.free, old) end
    self.redraws = self.redraws + 1
    if self.redraws % 20 == 0 then collectgarbage() end
    local mode = "ui"
    if force_full or self.redraws % FULL_REFRESH_EVERY == 0 or model.mode ~= "nav" then mode = "full" end
    UIManager:setDirty(self, mode)
end

--- One round of asking the phone and redrawing. An error anywhere in it is logged with its stack
-- and the next round is scheduled anyway, so one bad moment can never stop the display for good.
function RideScreen:poll()
    self.last_poll_at = os.time()
    local ok, err = xpcall(function() self:pollOnce() end, debug.traceback)
    if not ok then
        logger.warn("RideDisplay: poll failed: " .. tostring(err))
        UIManager:unschedule(self.poll_task)
        UIManager:scheduleIn(5, self.poll_task)
    end
end

--- Every 15 s: if no round has started for 20 s, say so in the log and start one. Every 5 min a
-- line saying the display is alive, so a gap in the log means the reader itself was asleep.
function RideScreen:watch()
    local ok, err = pcall(self.watchOnce, self)
    if not ok then logger.warn("RideDisplay: watchdog failed: " .. tostring(err)) end
    UIManager:scheduleIn(15, self.watch_task)
end

function RideScreen:watchOnce()
    local now = os.time()
    -- The monotonic clock stands still while the device sleeps, the boot clock does not: if only
    -- the second one moved during a stall, the reader was asleep; if both moved, it was busy.
    local mono, boot = 0, 0
    pcall(function()
        local ktime = require("ui/time")
        mono = ktime.to_s(ktime.monotonic())
        boot = ktime.to_s(ktime.boottime())
    end)
    if now - (self.last_poll_at or now) > 20 then
        local gap = self.last_watch_at and (now - self.last_watch_at) or 0
        local slept = self.last_mono and boot > 0 and ((boot - self.last_boot) - (mono - self.last_mono)) or -1
        logger.warn(string.format("RideDisplay: polling had stopped for %d s (watchdog itself %d s apart, asleep about %d s), starting it again",
            now - self.last_poll_at, gap, slept))
        self:poll()
    end
    self.last_watch_at, self.last_mono, self.last_boot = now, mono, boot
    if now - (self.last_alive_log or 0) >= 300 then
        self.last_alive_log = now
        local mem = self.memory and self.memory() or nil
        logger.info(string.format("RideDisplay: alive, last poll %d s ago, last answer %s s ago%s",
            now - (self.last_poll_at or now), self.last_ok and tostring(now - self.last_ok) or "never",
            mem and string.format(", memory %d MB available, swap %d%% used, this reader %d MB", mem.avail_mb, mem.swap_pct, mem.own_mb) or ""))
    end
end

function RideScreen:pollOnce()
    UIManager:unschedule(self.poll_task)
    local ok, state, err = pcall(self.fetch)
    if not ok then
        logger.warn("RideDisplay: fetch failed", state)
        state, err = nil, "Request failed"
    end
    if state then
        self.last_ok = os.time()
        -- Back after being unreachable: a "looking for the phone" dialog is of no use any more.
        if self.was_down ~= false and self.on_connected then pcall(self.on_connected) end
    end
    self.was_down = not state
    self.cheers = self.cheers or {}
    local cheer = NavState.cheer(state, self.cheers)
    if cheer then self.cheer_text, self.cheer_until = cheer, os.time() + 10 end
    self.last_pending = state and type(state.pending) == "table" and tostring(state.pending.id) or nil
    local model = NavState.model(state, err, self:context())

    -- The phone stays silent in the middle of a ride: a short gap changes nothing, a longer one
    -- says so, with no arrow and distance that could be taken for live.
    if state then
        self.last_nav = model.mode == "nav" and not model.stale and model or nil
    elseif self.model and self.model.mode == "sos" then
        -- The reader cannot know what happened to the alert: say so at once, no matter how short the gap.
        model = NavState.sosLost(self.model.header)
    elseif self.last_nav and self.last_ok then
        local age = os.time() - self.last_ok
        if age < NavState.STALE_AFTER then
            model = self.model
        else
            model = NavState.stale(self.last_nav, age, self:context())
        end
    end

    -- The settings pages stay put; a ride, a call or an alert closes them.
    if self.settings_page then
        if model.mode == "message" and not model.call and not model.message then
            self.model = model
            UIManager:scheduleIn(state and self.interval or math.max(self.interval, 5), self.poll_task)
            return
        end
        self.settings_page = nil
    end

    -- Night mode follows sunset at the destination; keep the last answer between routes.
    if model.dark ~= nil then self.dark = model.dark end
    if self.dark ~= nil and self.dark ~= self.applied_dark and self.set_night then
        self.applied_dark = self.dark
        self.set_night(self.dark)
        self:show(model, true)
    elseif not NavState.same(model, self.model) then
        -- A new call or message: flash the whole screen so it's noticed. Also when a
        -- route starts or ends, so e-ink keeps no shadow of the old screen.
        local alert = model.mode ~= self.model.mode
            or (model.stale ~= nil) ~= (self.model.stale ~= nil)
            or (model.mode == "sos" and model.phase ~= self.model.phase)
            or (model.call and not self.model.call)
            or (model.message and (not self.model.message or self.model.message.id ~= model.message.id))
        self:show(model, alert)
    end
    -- Kindle's own screensaver timer ignores KOReader's autosuspend pause.
    if self.keep_awake and Device:isKindle() and Device.powerd.resetT1Timeout then
        Device.powerd:resetT1Timeout()
    end
    -- Phone unreachable: back off so blocked requests don't make taps unresponsive.
    -- During an alert, look every second and never back off.
    if model.mode == "sos" then
        UIManager:scheduleIn(1, self.poll_task)
    else
        UIManager:scheduleIn(state and self.interval or math.max(self.interval, 5), self.poll_task)
    end
end

-- SOS needs about 3 s of holding in all: the hold gesture fires after half a second, then this long.
local SOS_HOLD = 2.5

function RideScreen:onHoldPress(_, ges)
    local action = NavState.findRegion(self.regions, ges.pos.x, ges.pos.y)
    if action == "sos" then
        self:cancelSosHold()
        self.sos_timer = function()
            self.sos_timer = nil
            self:sendCommand("sos/start")
        end
        UIManager:scheduleIn(SOS_HOLD, self.sos_timer)
        return true
    end
    -- On the alert screens a stray hold must not leave the display.
    if self.model.mode == "sos" then return true end
    return self:onClose()
end

function RideScreen:onHoldRelease()
    if self.sos_timer then
        self:cancelSosHold()
        return true
    end
end

function RideScreen:cancelSosHold()
    if self.sos_timer then
        UIManager:unschedule(self.sos_timer)
        self.sos_timer = nil
    end
end

function RideScreen:onTapControl(_, ges)
    local media = self.model.media
    local action = NavState.findRegion(self.regions, ges.pos.x, ges.pos.y)
        or NavState.hitTest(math.min(ges.pos.x, self.dimen.w - self:margin()), ges.pos.y,
            self.dimen.w - self:margin(), self.dimen.h, self.row_h, self.btn_w, media)
    if action == "close" then
        self:onClose()
    elseif action == "rotate" then
        self:rotate()
    elseif action == "scan" then
        if self.on_scan then self.on_scan() end
    elseif action == "settings" or (action and action:match("^settings/")) then
        self:onSettingsTap(action)
    elseif action == "places/more" or action == "places/back" then
        self.places_all = action == "places/more"
        self:show(self.model, true)
    elseif action == "bike" then
        self.bike_until = not self.model.bikepick and os.time() + 60 or nil
        self:poll()
    elseif action == "sos" then
        UIManager:show(InfoMessage:new{ text = "Hold SOS for 3 seconds to send an alert.", timeout = 3 })
    elseif action == "update" then
        if self.on_update then self.on_update() end
    elseif action and action:match("^dockask/") then
        -- Ask first: going to a dock replaces the route.
        self.dock_ask, self.dock_ask_until = action:sub(9), os.time() + 20
        self:poll()
    elseif action and action:match("^placeask/") then
        self.place_ask, self.place_ask_until = action:sub(10), os.time() + 20
        self.places_until = nil
        self:poll()
    elseif action == "dockno" then
        self.dock_ask, self.place_ask = nil, nil
        self.pending_skip = self.last_pending -- a shared destination that was declined stays away
        self:poll()
    elseif action == "map" then
        self.arrow_view = not self.arrow_view
        self:poll()
    elseif action == "apps" then
        self.apps_until = not self.model.apps and os.time() + 30 or nil
        self.places_until, self.queue_until = nil, nil
        self:poll()
    elseif action == "queue" then
        self.queue_until = not self.model.drawer and os.time() + 30 or nil
        self:poll()
    elseif action == "places" then
        -- Open or close the list here; opening also asks the phone to look places up.
        if self.model.panel then
            self.places_until = nil
            self:poll()
        else
            self.places_until, self.queue_until, self.apps_until = os.time() + 30, nil, nil
            self:sendCommand("places")
        end
    elseif action then
        if action:match("^media/queue/") then self.queue_until = nil end
        if action:match("^dock/") then self.dock_ask = nil end
        if action:match("^place/") then self.place_ask = nil end
        if action:match("^save/") then self.pending_skip = self.last_pending end
        if action:match("^app/") then self.apps_until = nil end
        if action:match("^bike/") and not action:match("^bike/go/") then self.bike_until = os.time() + 60 end
        self:sendCommand(action)
    end
    return true
end

--- Turn the screen a quarter clockwise: upright → right → upside down → left → upright.
-- Any handlebar mount works, cable up or down.
function RideScreen:rotate()
    local new = bit.band(Screen:getRotationMode() + 1, 3)
    Screen:setRotationMode(new)
    G_reader_settings:saveSetting("ridedisplay_rotation", new)
    self:updateDimen()
    self:show(self.model, true)
end

function RideScreen:sendCommand(action)
    local ok, done = pcall(self.command, action)
    if not ok then logger.warn("RideDisplay: command failed", action, done) end
    self:poll() -- show the result right away
    local text = NavState.feedback(action, ok and done == true, self.model)
    if text then UIManager:show(InfoMessage:new{ text = text, timeout = 3 }) end
end

--- Swipe along the left edge: up for brighter, down for dimmer, a full screen height is the whole range.
function RideScreen:onEdgeSwipe(_, ges)
    if not Device:hasFrontlight() or not ges.pos or ges.pos.x > self.dimen.w * 0.12 then return false end
    local dir = ges.direction
    if dir ~= "north" and dir ~= "south" then return false end
    local powerd = Device:getPowerDevice()
    local max = powerd.fl_max or 24
    local steps = math.max(1, math.floor((ges.distance or 0) / self.dimen.h * max + 0.5))
    local level = powerd:frontlightIntensity() + (dir == "north" and steps or -steps)
    powerd:setIntensity(math.max(0, math.min(max, level)))
    if level > 0 and not powerd:isFrontlightOn() then powerd:turnOnFrontlight() end
    return true
end

function RideScreen:onKeyPlayPause()
    self:sendCommand("media/toggle")
    return true
end

function RideScreen:onKeyNext()
    local media = self.model.media
    self:sendCommand(media and media.skip and "media/fwd30" or "media/next")
    return true
end

-- A filled rectangle with round corners.
local function roundRect(bb, x, y, w, h, r, colour)
    r = math.max(0, math.min(r, math.floor(h / 2), math.floor(w / 2)))
    for row = 0, h - 1 do
        local edge = math.min(row, h - 1 - row)
        local inset = 0
        if edge < r then inset = r - math.floor(math.sqrt(r * r - (r - edge - 0.5) ^ 2) + 0.5) end
        bb:paintRect(x + inset, y + row, w - 2 * inset, 1, colour)
    end
end

-- A rounded card around one child, centred. `invert` makes it black with the child in white:
-- the child is drawn black on white and the card is then flipped, so icons need no white copies.
local Card = Widget:extend{ width = 0, height = 0, radius = 20, border = 3, invert = false, child = nil }

function Card:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

function Card:paintTo(bb, x, y)
    local w, h, r, border = self.width, self.height, self.radius, self.border
    if not self.invert then
        roundRect(bb, x, y, w, h, r, BLACK)
        roundRect(bb, x + border, y + border, w - 2 * border, h - 2 * border, r - border, WHITE)
    else
        bb:paintRect(x, y, w, h, WHITE)
    end
    if self.child then
        local size = self.child:getSize()
        self.child:paintTo(bb, x + math.floor((w - size.w) / 2), y + math.floor((h - size.h) / 2))
    end
    if self.invert then
        bb:invertRect(x, y, w, h)
        -- Cut the corners back out of the flipped rectangle.
        r = math.min(r, math.floor(h / 2), math.floor(w / 2))
        for row = 0, r - 1 do
            local inset = r - math.floor(math.sqrt(r * r - (r - row - 0.5) ^ 2) + 0.5)
            for _, ry in ipairs({ y + row, y + h - 1 - row }) do
                bb:paintRect(x, ry, inset, 1, WHITE)
                bb:paintRect(x + w - inset, ry, inset, 1, WHITE)
            end
        end
    end
end

function Card:free()
    if self.child and self.child.free then self.child:free() end
end

-- A thin black rule, and a row of boxes (full ones are bikes): how many bikes a station has.
local Rule = Widget:extend{ width = 0, height = 2 }
function Rule:getSize() return Geom:new{ w = self.width, h = self.height } end
function Rule:paintTo(bb, x, y) bb:paintRect(x, y, self.width, self.height, BLACK) end

-- A white sheet over the whole screen, whatever its content measures: settings must never show the screen behind.
local Sheet = Widget:extend{ dimen = nil, child = nil }
function Sheet:getSize() return self.dimen end
function Sheet:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, WHITE)
    if self.child then self.child:paintTo(bb, x, y) end
end
function Sheet:free() if self.child and self.child.free then self.child:free() end end

local Gauge = Widget:extend{ width = 0, height = 0, filled = 0, total = 12 }
function Gauge:getSize() return Geom:new{ w = self.width, h = self.height } end
function Gauge:paintTo(bb, x, y)
    local gap = math.max(3, math.floor(self.width / 130))
    local seg = math.floor((self.width - (self.total - 1) * gap) / self.total)
    local border = math.max(2, math.floor(self.height / 12))
    for i = 0, self.total - 1 do
        local sx = x + i * (seg + gap)
        bb:paintRect(sx, y, seg, self.height, BLACK)
        if i >= self.filled then bb:paintRect(sx + border, y + border, seg - 2 * border, self.height - 2 * border, WHITE) end
    end
end

-- Pixel pictures for the "no data" card: the dino that stands in Chrome's offline page, and a cactus.
local DINO = { "..........#######", "..........##.#####", "..........#######.", "..........#######.",
    "..........####...", "#........#####...", "#.......######...", "##.....#######.#.", "###...#########..",
    "####.##########..", ".###############.", "..#############..", "...###########...", "....#########....",
    "......###.##.....", "......##...#.....", "......#....#.....", "......##...##...." }
local CACTUS = { "...##...", ".#.##.#.", ".#.##.#.", ".#.##.#.", ".#.##.#.", ".###..#.", "...####.",
    "...##...", "...##...", "...##...", "...##...", "...##..." }

-- A picture of black squares, `scale` pixels each.
local Sprite = Widget:extend{ rows = nil, scale = 4 }

function Sprite:getSize()
    return Geom:new{ w = #self.rows[1] * self.scale, h = #self.rows * self.scale }
end

function Sprite:paintTo(bb, x, y)
    local s = self.scale
    for r, row in ipairs(self.rows) do
        local from
        for c = 1, #row + 1 do
            local on = row:sub(c, c) == "#"
            if on and not from then from = c end
            if not on and from then
                bb:paintRect(x + (from - 1) * s, y + (r - 1) * s, (c - from) * s, s, BLACK)
                from = nil
            end
        end
    end
end

local function hline(w, thickness)
    return LineWidget:new{ dimen = Geom:new{ w = w, h = thickness } }
end

function RideScreen:icon(name, size)
    return ImageWidget:new{
        file = self.icons_dir .. "/" .. name .. ".svg",
        width = size, height = size, alpha = true,
        original_in_nightmode = false, -- black icons turn white with the rest of the screen
    }
end

--- The turn arrow: the phone's picture (Google Maps…) if there is one, else our own icon.
function RideScreen:arrow(model, size)
    local file = model.image and self.image_file and self.image_file(model.image)
    if file then
        return ImageWidget:new{ file = file, width = size, height = size, scale_factor = 0,
            alpha = true, original_in_nightmode = false }
    end
    return self:icon(model.icon, size)
end

--- A bordered text button; registers its tap region at (x, y).
-- A pill-shaped button: black by default, outlined when `inverted`.
function RideScreen:button(text, w, h, x, y, action, inverted)
    table.insert(self.regions, { x = x, y = y, w = w, h = h, action = action })
    local m = math.floor(h * 0.08)
    local card_w, card_h = w - 2 * m, h - 2 * m
    local inner_w, inner_h = card_w - 6 * self.line, card_h - 4 * self.line
    local label = TextWidget:new{ text = text, face = face(BOLD, 0.045) }
    if label:getSize().w > inner_w then
        label:free()
        -- Long names (saved places) wrap onto two smaller lines, then end in "…".
        label = TextBoxWidget:new{ text = text, face = face(BOLD, 0.036), width = inner_w,
            alignment = "center", height = inner_h, height_adjust = true, height_overflow_show_ellipsis = true }
    end
    return CenterContainer:new{ dimen = Geom:new{ w = w, h = h },
        Card:new{ width = card_w, height = card_h, radius = math.floor(card_h / 2), border = self.line * 2,
            invert = not inverted, child = label } }
end

--- "350 m": the large number and its small unit on one baseline.
function RideScreen:distance(value, unit, size, unit_size)
    local number = TextWidget:new{ text = value, face = face(BOLD, size) }
    local suffix = TextWidget:new{ text = " " .. unit, face = face(BOLD, unit_size) }
    -- Both are bottom-aligned boxes: lift the unit by the difference below the baselines.
    local function below(widget)
        return widget.getBaseline and widget:getSize().h - widget:getBaseline() or 0
    end
    local lift = math.max(0, math.floor(below(number) - below(suffix) + 0.5))
    return HorizontalGroup:new{ align = "bottom", number,
        VerticalGroup:new{ align = "left", suffix, VerticalSpan:new{ width = lift } } }
end

--- The black card at the top of a screen, `h` high with its margin.
function RideScreen:blackCard(child, h)
    local short = math.min(self.dimen.w, self.dimen.h)
    local m = self:margin()
    return CenterContainer:new{ dimen = Geom:new{ w = self.dimen.w, h = h },
        Card:new{ width = self.dimen.w - 2 * m, height = h - m, radius = math.floor(short * 0.06),
            invert = true, child = child } }
end

function RideScreen:buildHeader(header)
    local w, h = self.dimen.w, self.header_h
    local pad = math.floor(h * 0.4)
    local gap = pad * 2

    -- Rotate and close at the right, as square icon buttons.
    local icon = math.floor(h * 0.6)
    local function square(name, action, x)
        table.insert(self.regions, { x = x, y = 0, w = h, h = h, action = action })
        return CenterContainer:new{ dimen = Geom:new{ w = h, h = h }, self:icon(name, icon) }
    end
    local model = self.model_for_header or {}
    local mic, pin = model.can_open_apps, model.places_button
    local tiles = model.apps_button
    local sos = model.sos_button
    local gear = model.settings_button
    local n_sq = 2 + (mic and 1 or 0) + (pin and 1 or 0) + (tiles and 1 or 0) + (gear and 1 or 0)
    local buttons = HorizontalGroup:new{ align = "center" }
    local x = w - n_sq * h - self.line
    if tiles then
        -- The app screen's button is black, so it stands apart from the actions.
        table.insert(self.regions, { x = x, y = 0, w = h, h = h, action = "apps" })
        local side = math.floor(h * 0.84)
        table.insert(buttons, CenterContainer:new{ dimen = Geom:new{ w = h, h = h },
            Card:new{ width = side, height = side, radius = math.floor(side * 0.25), border = 0, invert = true,
                child = self:icon("apps", math.floor(side * 0.66)) } })
        x = x + h
    end
    if pin then
        table.insert(buttons, square("pin", "places", x))
        x = x + h
    end
    if mic then
        table.insert(buttons, square("mic", "assistant", x))
        x = x + h
    end
    if gear then table.insert(buttons, square("gear", "settings", x)) end
    table.insert(buttons, square("rotate", "rotate", w - 2 * h - self.line))
    table.insert(buttons, HorizontalSpan:new{ width = self.line })
    table.insert(buttons, square("close", "close", w - h))

    -- Only the items that fit, in priority order, so nothing runs under the buttons.
    local widgets, widths = {}, {}
    for i, item in ipairs(header) do
        local text = TextWidget:new{ text = item.text, face = face(item.low and BOLD or REGULAR, 0.035),
            fgcolor = item.low and WHITE or BLACK }
        if item.low then
            text = FrameContainer:new{ background = BLACK, bordersize = 0, radius = math.floor(h * 0.3),
                padding = math.floor(pad / 3), padding_left = pad, padding_right = pad, text }
        end
        widgets[i], widths[i] = text, text:getSize().w
    end
    local buttons_w = n_sq * h + self.line
    local sos_w = sos and h or 0
    local available = w - buttons_w - 2 * pad - sos_w
    local count = NavState.fitHeader(widths, gap, available)
    local row = HorizontalGroup:new{ align = "center" }
    if sos then
        -- SOS sits at the far left edge, as far from the close button as the screen allows. Hold 3 s.
        table.insert(self.regions, { x = 0, y = 0, w = h, h = h, action = "sos" })
        local side = math.floor(h * 0.84)
        table.insert(row, CenterContainer:new{ dimen = Geom:new{ w = h, h = h },
            Card:new{ width = side, height = side, radius = math.floor(side / 2), border = self.line * 2,
                child = TextWidget:new{ text = "SOS", face = face(BOLD, 0.022) } } })
    end
    table.insert(row, HorizontalSpan:new{ width = pad })
    for i = 1, count do
        table.insert(row, widgets[i])
        if i < count then table.insert(row, HorizontalSpan:new{ width = gap }) end
    end
    for i = count + 1, #widgets do widgets[i]:free() end

    return HorizontalGroup:new{
        align = "center",
        LeftContainer:new{ dimen = Geom:new{ w = w - buttons_w, h = h }, row },
        buttons,
    }
end

--- Black banner for a call, with Decline/Answer (or Hang up) buttons. Returns widget, height.
function RideScreen:buildCall(call, y)
    local w = self.dimen.w
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.04)
    local m = self:margin()
    local btn_h = math.floor(short * 0.13)
    local inner = w - 2 * m - 2 * pad
    local title = VerticalGroup:new{
        align = "left",
        TextWidget:new{ text = call.title, face = face(REGULAR, 0.04) },
        TextWidget:new{ text = call.name, face = face(BOLD, 0.08), max_width = inner },
    }
    local title_h = title:getSize().h
    local by = y + pad + title_h + pad
    -- Drawn in normal colours inside the black card, which flips them.
    local buttons
    if call.ringing then
        local bw = math.floor(inner / 2)
        buttons = HorizontalGroup:new{
            self:button("Decline", bw, btn_h, m + pad, by, "call/decline", true),
            self:button("Answer", bw, btn_h, m + pad + bw, by, "call/answer", false),
        }
    else
        buttons = HorizontalGroup:new{
            self:button("Hang up", inner, btn_h, m + pad, by, "call/decline", true),
        }
    end
    local h = pad + title_h + pad + btn_h + pad + m
    return self:blackCard(VerticalGroup:new{ align = "left", title, VerticalSpan:new{ width = pad }, buttons }, h), h
end

--- Message strip above the controls: sender, first line, Reply / ✕. Returns widget, height.
function RideScreen:buildMessage(msg, y)
    local w = self.dimen.w
    local short = math.min(w, self.dimen.h)
    local h = math.floor(short * 0.17)
    local pad = math.floor(short * 0.03)
    local m = self:margin()
    local bw = math.floor(short * 0.2)
    local n_btn = msg.can_reply and 2 or 1
    local text_w = w - 2 * m - n_btn * bw - 3 * pad
    local text = VerticalGroup:new{
        align = "left",
        TextWidget:new{ text = msg.from, face = face(BOLD, 0.038), max_width = text_w },
        TextBoxWidget:new{ text = msg.text, face = face(REGULAR, 0.04), width = text_w,
            height = math.floor(short * 0.052), height_overflow_show_ellipsis = true },
    }
    local x = w - m - pad - n_btn * bw
    local row = HorizontalGroup:new{ align = "center",
        LeftContainer:new{ dimen = Geom:new{ w = text_w + pad, h = h - 2 * m }, text } }
    if msg.can_reply then
        table.insert(row, self:button("Reply", bw, h - 2 * m, x, y + m, "message/reply", false))
        x = x + bw
    end
    table.insert(row, self:button("×", bw, h - 2 * m, x, y + m, "message/dismiss", true))
    return CenterContainer:new{ dimen = Geom:new{ w = w, h = h },
        Card:new{ width = w - 2 * m, height = h - m, radius = math.floor(short * 0.05), border = self.line,
            child = row } }, h
end

local function direction(dir)
    return "dir_" .. (dir % 360)
end

-- The route ahead as a thick line, seen from above, riding direction up. The rider
-- sits near the bottom; one scale for both directions so the bends are true.
--- Remembers where it was painted, so a tap there can be told apart.
local TapSpot = Widget:extend{ region = nil, child = nil }

function TapSpot:getSize()
    return self.child:getSize()
end

function TapSpot:paintTo(bb, x, y)
    local size = self.child:getSize()
    self.region.x, self.region.y, self.region.w, self.region.h = x, y, size.w, size.h
    self.child:paintTo(bb, x, y)
end

function TapSpot:free()
    if self.child.free then self.child:free() end
end

local RouteLine = Widget:extend{ width = 0, height = 0, path = nil, thick = 10, places = false, screen = nil }

function RouteLine:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

--- The line itself (no rider, no places): drawn once per shape, then copied. A new
-- screen is built whenever anything changes (even the km/h), so without this the
-- same line was painted again and again.
function RouteLine:lineKey()
    local parts = { self.width, self.height, self.thick }
    for _, p in ipairs(self.path.points) do parts[#parts + 1] = p[1] .. "," .. p[2] end
    if self.path.turn then parts[#parts + 1] = "t" .. self.path.turn[1] .. "," .. self.path.turn[2] end
    for _, st in ipairs(self.path.streets or {}) do
        local a, b = st.points[1], st.points[#st.points]
        parts[#parts + 1] = "s" .. a[1] .. "," .. a[2] .. "," .. b[1] .. "," .. b[2] .. "," .. #st.points
    end
    return table.concat(parts, " ")
end

function RouteLine:paintTo(bb, x, y)
    local started = os.clock()
    local w, h, t = self.width, self.height, self.thick
    local margin = t * 3
    local far, side = 150, 40
    for _, p in ipairs(self.path.points) do
        far, side = math.max(far, p[2]), math.max(side, math.abs(p[1]))
    end
    -- The stations around the goal belong in the picture too (up to a point: a far one stays at the edge).
    for _, d in ipairs(self.path.docks or {}) do
        far, side = math.max(far, math.min(d.y + 30, far * 1.4)), math.max(side, math.min(math.abs(d.x) + 30, side * 2))
    end
    local scale = math.min((h - 2 * margin) / far, (w / 2 - margin) / side)
    local function geometry(x0, y0)
        local ox, oy = x0 + w / 2, y0 + h - margin
        local function to(px, py) return math.floor(ox + px * scale), math.floor(oy - py * scale) end
        local function dot(target, cx, cy, r, colour)
            for dy = -r, r do
                local half = math.floor(math.sqrt(r * r - dy * dy))
                local row = cy + dy
                if row >= y0 and row < y0 + h then
                    local from, till = math.max(x0, cx - half), math.min(x0 + w, cx + half + 1)
                    if till > from then target:paintRect(from, row, till - from, 1, colour) end
                end
            end
        end
        return to, dot
    end
    local r = math.max(2, math.floor(t / 2))
    local points = self.path.points
    local function drawLine(target, x0, y0)
        local to, dot = geometry(x0, y0)
        -- The streets around, thin and behind the route; the route gets a white edge so they do not run into it.
        local streets = self.path.streets
        if streets and #streets > 0 then
            local major_t, minor_t = math.max(2, math.floor(t * 0.12)), math.max(1, math.floor(t * 0.07))
            for _, st in ipairs(streets) do
                local th = st.major and major_t or minor_t
                local pts = st.points
                for i = 1, #pts - 1 do
                    local ax, ay = to(pts[i][1], pts[i][2])
                    local bx, by = to(pts[i + 1][1], pts[i + 1][2])
                    if not ((ax < x0 and bx < x0) or (ax >= x0 + w and bx >= x0 + w)
                        or (ay < y0 and by < y0) or (ay >= y0 + h and by >= y0 + h)) then
                        local steps = math.max(1, math.floor(math.max(math.abs(bx - ax), math.abs(by - ay)) / th))
                        for step = 0, steps do
                            local px = math.floor(ax + (bx - ax) * step / steps - th / 2)
                            local py = math.floor(ay + (by - ay) * step / steps - th / 2)
                            if px >= x0 and py >= y0 and px + th <= x0 + w and py + th <= y0 + h then
                                target:paintRect(px, py, th, th, BLACK)
                            end
                        end
                    end
                end
            end
            local halo = r + math.max(3, math.floor(t * 0.35))
            for i = 1, #points - 1 do
                local ax, ay = to(points[i][1], points[i][2])
                local bx, by = to(points[i + 1][1], points[i + 1][2])
                local steps = math.max(1, math.floor(math.max(math.abs(bx - ax), math.abs(by - ay)) / math.max(1, halo / 2)))
                for step = 0, steps do
                    dot(target, math.floor(ax + (bx - ax) * step / steps), math.floor(ay + (by - ay) * step / steps), halo, WHITE)
                end
            end
        end
        for i = 1, #points - 1 do
            local ax, ay = to(points[i][1], points[i][2])
            local bx, by = to(points[i + 1][1], points[i + 1][2])
            -- Circles half a radius apart: a smooth band, not a scalloped one.
            local steps = math.max(1, math.floor(math.max(math.abs(bx - ax), math.abs(by - ay)) / math.max(1, r / 2)))
            for st = 0, steps do
                dot(target, math.floor(ax + (bx - ax) * st / steps), math.floor(ay + (by - ay) * st / steps), r, BLACK)
            end
        end
        if self.path.turn then
            local tx, ty = to(self.path.turn[1], self.path.turn[2])
            dot(target, tx, ty, t, BLACK)
            dot(target, tx, ty, math.floor(t * 0.55), WHITE)
        end
    end
    local screen = self.screen
    local cache = screen and screen.line_cache
    if cache then
        local key = self:lineKey()
        if cache.key ~= key or not cache.bb then
            local ok, picture = pcall(Blitbuffer.new, w, h, bb:getType())
            if ok and picture then
                picture:fill(WHITE)
                drawLine(picture, 0, 0)
                if cache.bb then cache.bb:free() end
                cache.bb, cache.key = picture, key
            else
                cache.bb, cache.key = nil, nil
            end
        end
        if cache.bb then bb:blitFrom(cache.bb, x, y, 0, 0, w, h) else drawLine(bb, x, y) end
    else
        drawLine(bb, x, y)
    end
    local to = geometry(x, y)
    if screen then
        screen.paint_ms = (screen.paint_ms or 0) + (os.clock() - started) * 1000
        screen.paints = (screen.paints or 0) + 1
        if screen.paints % 30 == 0 then
            logger.info(string.format("RideDisplay: route line %.1f ms per paint (%d paints)",
                screen.paint_ms / screen.paints, screen.paints))
        end
    end
    -- The rider: an arrowhead with a white edge, so it shows on the line.
    local size = math.floor(t * 2.2)
    local cx, cy = to(0, 0)
    for pass = 1, 2 do
        local grow = pass == 1 and math.floor(t / 3) or 0
        local colour = pass == 1 and WHITE or BLACK
        for row = -grow, size + grow do
            local half = math.floor(math.max(0, row) * 0.7) + grow
            local notch = row > size * 0.7 and math.floor((row - size * 0.7) * 1.6) - grow or 0
            local ry = cy - math.floor(size / 2) + row
            if ry >= y and ry < y + h then
                if notch > 0 and half > notch then
                    bb:paintRect(cx - half, ry, half - notch, 1, colour)
                    bb:paintRect(cx + notch, ry, half - notch, 1, colour)
                else
                    bb:paintRect(cx - half, ry, 2 * half + 1, 1, colour)
                end
            end
        end
    end
    if not self.places then return end
    -- Each place goes beside its spot, where it covers neither the line nor another place.
    local icon = math.floor(t * 2.4)
    local gap = math.floor(t * 0.6)
    local taken = {}
    do
        local cx0, cy0 = to(0, 0)
        taken[1] = { cx0 - icon, cy0 - icon, cx0 + icon, cy0 + icon } -- the rider
    end
    local function free(l, top_, r_, bottom)
        for _, box in ipairs(taken) do
            if l < box[3] and r_ > box[1] and top_ < box[4] and bottom > box[2] then return false end
        end
        for i = 1, #points - 1 do
            local ax, ay = to(points[i][1], points[i][2])
            local bx, by = to(points[i + 1][1], points[i + 1][2])
            for s = 0, 8 do
                local sx, sy = ax + (bx - ax) * s / 8, ay + (by - ay) * s / 8
                if sx > l - t and sx < r_ + t and sy > top_ - t and sy < bottom + t then return false end
            end
        end
        return true
    end
    -- Stations: a black dot with the free docks in it (dashed ring and 0 when none), the suggested one ringed.
    local _, dot = geometry(x, y)
    local rr = math.floor(t * 1.5)
    for _, d in ipairs(self.path.docks or {}) do
        local sx, sy = to(d.x, d.y)
        sx = math.max(x + rr + 3, math.min(x + w - rr - 3, sx))
        sy = math.max(y + rr + 3, math.min(y + h - rr - 3, sy))
        local ring = math.max(3, math.floor(t / 4))
        if d.best then dot(bb, sx, sy, rr + 3 * ring, BLACK); dot(bb, sx, sy, rr + 2 * ring, WHITE) end
        if d.free > 0 then
            dot(bb, sx, sy, rr + ring, WHITE)
            dot(bb, sx, sy, rr, BLACK)
        else
            dot(bb, sx, sy, rr + ring, BLACK)
            dot(bb, sx, sy, rr, WHITE)
        end
        local number = TextWidget:new{ text = tostring(d.free), face = face(BOLD, 0.045), fgcolor = d.free > 0 and WHITE or BLACK }
        local nw, nh = number:getSize().w, number:getSize().h
        number:paintTo(bb, sx - math.floor(nw / 2), sy - math.floor(nh / 2))
        number:free()
        table.insert(taken, { sx - rr - 2 * ring, sy - rr - 2 * ring, sx + rr + 2 * ring, sy + rr + 2 * ring })
        if d.region then
            local r = d.region
            r.x, r.y, r.w, r.h = sx - rr - 2 * ring, sy - rr - 2 * ring, 2 * (rr + 2 * ring), 2 * (rr + 2 * ring)
        end
    end
    for _, place in ipairs(self.path.places) do
        local sx, sy = to(place.x, place.y)
        local label = TextWidget:new{ text = place.dist, face = face(BOLD, 0.036) }
        local lw, lh = label:getSize().w, label:getSize().h
        local bw, bh = icon + lw + 4 * gap, math.max(icon, lh) + 2 * gap
        local side = place.x < 0 and -1 or 1
        local px, py
        for _, try in ipairs({ { side, 0 }, { -side, 0 }, { side * 2, 0 }, { -side * 2, 0 }, { side, -1 },
                { side, 1 }, { -side, -1 }, { -side, 1 }, { side * 3, 0 }, { -side * 3, 0 } }) do
            -- Kept inside the picture: a place beyond the edge shows at the edge.
            local cx = math.max(x + bw / 2, math.min(x + w - bw / 2, sx + try[1] * bw))
            local cy = math.max(y + bh / 2, math.min(y + h - bh / 2, sy + try[2] * bh))
            if free(cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2) then
                px, py = math.floor(cx), math.floor(cy)
                break
            end
        end
        if px then
            table.insert(taken, { px - bw / 2, py - bh / 2, px + bw / 2, py + bh / 2 })
            local picture = self.screen:icon("poi_" .. place.kind, icon)
            local left, top_y = px - math.floor(bw / 2), py - math.floor(bh / 2)
            local border = math.max(2, math.floor(t / 5))
            roundRect(bb, left, top_y, bw, bh, math.floor(bh / 2), BLACK)
            roundRect(bb, left + border, top_y + border, bw - 2 * border, bh - 2 * border,
                math.floor(bh / 2) - border, WHITE)
            picture:paintTo(bb, left + math.floor(gap * 1.5), py - math.floor(icon / 2))
            label:paintTo(bb, left + math.floor(gap * 2.5) + icon, py - math.floor(lh / 2))
            picture:free()
            if place.region then -- a little larger than the label, for gloves
                local r = place.region
                r.x, r.y, r.w, r.h = left - border * 3, top_y - border * 3, bw + border * 6, bh + border * 6
            end
        end
        label:free()
    end
end

--- The side margin of the cards.
function RideScreen:margin()
    return math.floor(math.min(self.dimen.w, self.dimen.h) * 0.022)
end

--- How far along: a little bike rides to the flag; solid behind it, dotted ahead.
-- With the route's heights, the hills are the bar: filled is climbed, the outline is to come.
local Rider = Widget:extend{ width = 0, height = 0, progress = 0, line = 3, bike = nil, flag = nil, heights = nil }

function Rider:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

function Rider:paintHills(bb, x, y)
    local line, hs, n = self.line, self.heights, #self.heights
    local lo, hi = hs[1], hs[1]
    for i = 2, n do lo, hi = math.min(lo, hs[i]), math.max(hi, hs[i]) end
    local span = math.max(20, hi - lo) -- flat routes stay flat
    local bike_w, bike_h, flag = 0, 0, self.flag:getSize()
    if self.bike then bike_w, bike_h = self.bike:getSize().w, self.bike:getSize().h end
    local bottom = y + self.height
    local room = self.height - math.max(bike_h, flag.h) - line
    local length = self.width - flag.w
    local function surface(px)
        local pos = math.max(0, math.min(1, px / math.max(1, length - 1))) * (n - 1)
        local i = math.min(n - 1, math.floor(pos) + 1)
        local value = hs[i] + (hs[i + 1] - hs[i]) * (pos - (i - 1))
        return bottom - math.floor((value - lo) / span * (room - 2 * line)) - 2 * line
    end
    local cut = math.floor(length * self.progress)
    local before = surface(0)
    for px = 0, length - 1 do
        local top = surface(px)
        if px < cut then
            bb:paintRect(x + px, top, 1, bottom - top, BLACK)
        else
            -- Join steep steps, so the outline has no holes.
            bb:paintRect(x + px, math.min(top, before), 1, math.abs(top - before) + line, BLACK)
        end
        before = top
    end
    if self.bike then
        local left = math.max(0, math.min(length - bike_w, cut - math.floor(bike_w / 2)))
        local wheel = math.floor(bike_w / 5)
        local ground = math.min(surface(left + wheel), surface(left + bike_w - wheel))
        self.bike:paintTo(bb, x + left, ground - bike_h)
    end
    self.flag:paintTo(bb, x + self.width - flag.w, surface(length - 1) - flag.h)
end

function Rider:paintTo(bb, x, y)
    if self.heights then return self:paintHills(bb, x, y) end
    local line, h = self.line, self.height
    local bike, flag = self.bike:getSize(), self.flag:getSize()
    local ground = y + h - line
    local length = self.width - flag.w - bike.w - line * 2
    local at = x + math.floor(length * self.progress)
    bb:paintRect(x, ground - line, at - x + math.floor(bike.w / 2), line, BLACK)
    local dot = math.max(2, math.floor(line * 0.8))
    for dx = at + bike.w + line, x + self.width - flag.w, dot * 4 do
        bb:paintRect(dx, ground - dot, dot, dot, BLACK)
    end
    self.bike:paintTo(bb, at, ground - line - bike.h)
    self.flag:paintTo(bb, x + self.width - flag.w, ground - flag.h)
end

function Rider:free()
    if self.bike then self.bike:free() end
    self.flag:free()
end

--- "race", "folding", "cargo", "hand" or "none", chosen in the plugin's menu.
function RideScreen:riderName()
    local name = G_reader_settings and G_reader_settings:readSetting("ridedisplay_rider")
    return (name == "folding" or name == "cargo" or name == "hand" or name == "none") and name or "race"
end

--- A black button inside the numbers card: a play triangle over a word.
function RideScreen:cellButton(cell, w, h)
    local short = math.min(self.dimen.w, self.dimen.h)
    local region = { x = 0, y = 0, w = 0, h = 0, action = cell.action }
    table.insert(self.regions, region)
    local size = math.floor(h * 0.42)
    return TapSpot:new{ region = region, child = Card:new{ width = w, height = h, invert = true,
        radius = math.floor(short * 0.035), border = 0,
        child = VerticalGroup:new{ align = "center",
            ImageWidget:new{ file = self.icons_dir .. "/media_play.svg", width = size, height = size,
                alpha = true, original_in_nightmode = false },
            TextWidget:new{ text = cell[1], face = face(BOLD, 0.028), max_width = w },
        } } }
end

--- Room the rider takes at the bottom of the numbers card.
function RideScreen:riderHeight(progress, profile)
    local short = math.min(self.dimen.w, self.dimen.h)
    if profile then return math.floor(short * 0.12) end -- hills show with or without a rider
    return progress and self:riderName() ~= "none" and math.floor(short * 0.06) or 0
end

--- Arrival, distance to go, speed…: large values over small labels, in one card `h` high.
function RideScreen:statsCard(cells, h, progress, profile)
    local short = math.min(self.dimen.w, self.dimen.h)
    local m = self:margin()
    local width = self.dimen.w - 2 * m
    local cell_w = math.floor((width - 2 * m) / #cells)
    local rider_h = self:riderHeight(progress, profile)
    local row = HorizontalGroup:new{ align = "center" }
    for _, cell in ipairs(cells) do
        table.insert(row, CenterContainer:new{ dimen = Geom:new{ w = cell_w, h = h - m - rider_h },
            cell.action and self:cellButton(cell, cell_w - m, h - m * 2 - rider_h) or VerticalGroup:new{ align = "center",
                TextWidget:new{ text = cell[2] ~= "" and cell[2] or "–", face = face(BOLD, 0.052),
                    max_width = cell_w - m },
                TextWidget:new{ text = cell[1], face = face(BOLD, 0.028), max_width = cell_w - m },
            } })
    end
    local inside = row
    if rider_h > 0 then
        local size = math.floor(short * 0.051)
        local function picture(name, w, ph)
            return ImageWidget:new{ file = self.icons_dir .. "/" .. name .. ".svg", width = w, height = ph,
                alpha = true, original_in_nightmode = false }
        end
        inside = VerticalGroup:new{ align = "center", row,
            Rider:new{ width = width - 4 * m, height = rider_h, line = self.line,
                progress = profile and profile.done or progress, heights = profile and profile.heights,
                bike = self:riderName() ~= "none"
                    and picture("bike_" .. self:riderName(), math.floor(size * 48 / 34), size) or nil,
                flag = picture("flag", math.floor(size * 24 / 34), size) } }
    end
    return CenterContainer:new{ dimen = Geom:new{ w = self.dimen.w, h = h },
        Card:new{ width = width, height = h - math.floor(m / 2), radius = math.floor(short * 0.05),
            border = self.line, child = inside } }
end

--- The map filling the body, the next turn in a black card on top; a tap goes back. `y` is the top.
function RideScreen:placeTaps(path)
    -- How many streets: all, the main ones, or none.
    local level = NavState.streetLevel(G_reader_settings)
    if level ~= "all" and path.streets and #path.streets > 0 then
        local copy = {}
        for k, v in pairs(path) do copy[k] = v end
        copy.streets = NavState.filterStreets(path.streets, level)
        path = copy
    end
    for _, place in ipairs(path.places or {}) do
        if place.id then place.region = self:placeRegion(place.id) end
    end
    for _, dock in ipairs(path.docks or {}) do
        dock.region = self:placeRegion(dock.id, "dockask/")
    end
    return path
end

function RideScreen:buildMap(model, h, y)
    local w, line = self.dimen.w, self.line
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.04)
    local m = self:margin()
    local top_h, strip_h = math.floor(short * 0.25), math.floor(short * 0.15) + self:riderHeight(model.progress)
    local note = model.notes and model.notes[1]
    local note_h = note and math.floor(short * 0.065) or 0
    -- The suggested station, one bar with Go under the map (the map's dots are for choosing another).
    local best_row
    if model.docks and model.docks.on_map and model.docks.best then
        for _, r in ipairs(model.docks.rows) do if r.id == model.docks.best then best_row = r end end
    end
    local bar_h = best_row and math.floor(short * 0.12) or 0
    local map_h = h - top_h - strip_h - note_h - bar_h
    local text_w = math.floor(w * 0.62)
    local street = model.banner or (model.instruction:gsub("\n", " "))
    local label = TextWidget:new{ text = street, face = face(BOLD, 0.04) }
    local long = label:getSize().w > text_w
    if long then
        label:free()
        label = TextBoxWidget:new{ text = street, face = face(BOLD, 0.034), width = text_w,
            height = math.floor(short * 0.1), height_adjust = true, height_overflow_show_ellipsis = true }
    end
    local turn = HorizontalGroup:new{ align = "center",
        self:arrow(model, math.floor(top_h * 0.66)),
        HorizontalSpan:new{ width = pad },
        VerticalGroup:new{ align = "left",
            self:distance(model.dist_value, model.dist_unit, long and 0.09 or 0.112, 0.048),
            label,
        },
    }
    table.insert(self.regions, { x = 0, y = y, w = w, h = top_h + map_h, action = "map" })
    return VerticalGroup:new{ align = "left",
        CenterContainer:new{ dimen = Geom:new{ w = w, h = top_h },
            Card:new{ width = w - 2 * m, height = top_h - m, radius = math.floor(short * 0.06),
                invert = true, child = turn } },
        RouteLine:new{ width = w, height = map_h, path = self:placeTaps(model.path), thick = math.floor(short * 0.026),
            places = true, screen = self },
        note and CenterContainer:new{ dimen = Geom:new{ w = w, h = note_h },
            TextWidget:new{ text = note, face = face(BOLD, 0.038), max_width = w - 2 * pad } }
            or VerticalSpan:new{ width = 0 },
        best_row and self:dockBar(best_row, w, bar_h, y + top_h + map_h + note_h) or VerticalSpan:new{ width = 0 },
        self:statsCard(model.cells, strip_h, model.progress),
    }
end

--- "Best dock: name · 8 free · 170 m from goal" and Go; Go starts the route there (the bar is the question).
function RideScreen:dockBar(d, w, h, y)
    local m = self:margin()
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.03)
    local go_w = math.floor(short * 0.2)
    local text_w = w - 2 * m - go_w - 3 * pad
    local text = VerticalGroup:new{ align = "left",
        TextWidget:new{ text = d.name, face = face(BOLD, 0.037), max_width = text_w },
        TextWidget:new{ text = string.format("%d free · %s from goal", d.free, d.goal), face = face(REGULAR, 0.03), max_width = text_w },
    }
    local go = self:button("Go", go_w, h - m, w - m - go_w - pad, y + math.floor(m / 2), "dock/" .. d.id, false)
    return CenterContainer:new{ dimen = Geom:new{ w = w, h = h },
        Card:new{ width = w - 2 * m, height = h - m, radius = math.floor((h - m) / 2), border = self.line,
            child = HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = pad },
                LeftContainer:new{ dimen = Geom:new{ w = text_w, h = h - m - 2 * self.line }, text },
                HorizontalSpan:new{ width = pad }, go } } }
end

-- A filled height profile. The part before `done` is only outlined.
local Profile = Widget:extend{ width = 0, height = 0, heights = nil, done = 0, line = 2 }

function Profile:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

function Profile:paintTo(bb, x, y)
    local h, n = self.heights, #self.heights
    local lo, hi = h[1], h[1]
    for i = 2, n do lo, hi = math.min(lo, h[i]), math.max(hi, h[i]) end
    local span = math.max(20, hi - lo) -- flat routes stay flat
    local line, cut = self.line, math.floor(self.width * self.done)
    for px = 0, self.width - 1 do
        local pos = px / math.max(1, self.width - 1) * (n - 1)
        local i = math.min(n - 1, math.floor(pos) + 1)
        local value = h[i] + (h[i + 1] - h[i]) * (pos - (i - 1))
        local bar = math.floor((value - lo) / span * (self.height - 3 * line)) + 2 * line
        if px < cut then
            bb:paintRect(x + px, y + self.height - bar, 1, line, BLACK)
            bb:paintRect(x + px, y + self.height - line * 2, 1, line * 2, BLACK)
        else
            bb:paintRect(x + px, y + self.height - bar, 1, bar, BLACK)
        end
    end
end

--- The steep stretch coming up: its shape, length and gradient. Returns widget, height.
function RideScreen:climbCard(climb, w)
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.03)
    local m = self:margin()
    local h = math.floor(short * 0.22)
    local width = w - 2 * m
    local text_w = math.floor(width * 0.33)
    local row = HorizontalGroup:new{
        align = "center",
        Profile:new{ width = width - text_w - 4 * pad, height = h - 3 * pad, heights = climb.heights, line = self.line },
        HorizontalSpan:new{ width = pad },
        LeftContainer:new{
            dimen = Geom:new{ w = text_w + pad, h = h - 2 * m },
            VerticalGroup:new{
                align = "left",
                TextWidget:new{ text = "Climb ahead", face = face(REGULAR, 0.033), max_width = text_w },
                TextWidget:new{ text = climb.length, face = face(BOLD, 0.055), max_width = text_w },
                TextWidget:new{ text = "+" .. climb.up .. " m · " .. climb.grade .. " %", face = face(BOLD, 0.038),
                    max_width = text_w },
            },
        },
    }
    return CenterContainer:new{ dimen = Geom:new{ w = w, h = h },
        Card:new{ width = width, height = h - math.floor(m / 2), radius = math.floor(short * 0.05),
            border = self.line, child = row } }, h
end

--- One place: its symbol, which way, and how far.
--- A tap area for a place, ahead of the larger areas around it. Filled in when painted.
function RideScreen:placeRegion(id, prefix)
    local region = { x = 0, y = 0, w = 0, h = 0, action = (prefix or "placeask/") .. id }
    table.insert(self.regions, 1, region)
    return region
end

function RideScreen:mark(mark, w, h)
    local card = self:markCard(mark, w, h)
    if not mark.id then return card end
    if mark.kind == "dock" then
        return TapSpot:new{ region = self:placeRegion(mark.id, "dockask/"), child = card }
    end
    return TapSpot:new{ region = self:placeRegion(mark.id), child = card }
end

--- A station as a badge: a black disc with the free docks, the way to it and how far.
function RideScreen:dockBadge(mark, h)
    local disc = math.floor(h * 0.42)
    local number = TextWidget:new{ text = tostring(mark.free), face = face(BOLD, 0.05) }
    return CenterContainer:new{ dimen = Geom:new{ w = disc, h = disc },
        Card:new{ width = disc, height = disc, radius = math.floor(disc / 2), invert = true, child = number } }
end

function RideScreen:markCard(mark, w, h)
    local line = self.line
    local icon = math.floor(h * 0.42)
    local picture = function() return mark.kind == "dock" and self:dockBadge(mark, h) or self:icon("poi_" .. mark.kind, icon) end
    return Card:new{ width = w, height = h, radius = math.floor(h * 0.28), border = line,
        child = VerticalGroup:new{
            align = "center",
            mark.dir and HorizontalGroup:new{ align = "center", picture(),
                HorizontalSpan:new{ width = line * 3 }, self:icon(direction(mark.dir), math.floor(icon * 0.8)) }
                or picture(),
            TextWidget:new{ text = mark.dist, face = face(BOLD, 0.04), max_width = w - 4 * line },
        } }
end

--- Size of a place box.
function RideScreen:markSize()
    local short = math.min(self.dimen.w, self.dimen.h)
    return math.floor(short * 0.175), math.floor(short * 0.155)
end

--- The pin button's list, in place of the directions (the next turn stays on top).
function RideScreen:buildPanel(panel, h, y)
    local w, line = self.dimen.w, self.line
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.04)
    local col = VerticalGroup:new{ align = "center" }
    local used = 0
    local function add(widget, height)
        table.insert(col, widget)
        used = used + height
    end
    local head_h = math.floor(short * 0.1)
    add(self:blackCard(TextWidget:new{ text = panel.turn or "Nearby", face = face(BOLD, 0.045),
        max_width = w - 4 * pad }, head_h), head_h)

    local close_h = math.floor(short * 0.12)
    local gap = math.floor(short * 0.015)
    local columns = 2
    local rows = math.max(1, math.ceil(#panel.rows / columns))
    local tile_h = math.min(math.floor(short * 0.13), math.floor((h - used - close_h - gap) / rows) - gap)
    local tile_w = math.floor((w - (columns + 1) * gap) / columns)
    local icon = math.floor(tile_h * 0.6)
    local text_w = tile_w - 2 * icon - 4 * gap - 2 * line
    local function card(row)
        local arrow = row.dir and self:icon(direction(row.dir), math.floor(icon * 0.85))
            or HorizontalSpan:new{ width = math.floor(icon * 0.85) }
        return Card:new{ width = tile_w, height = tile_h, radius = math.floor(tile_h * 0.3), border = line,
            child = HorizontalGroup:new{ align = "center",
                self:icon("poi_" .. row.kind, icon),
                HorizontalSpan:new{ width = gap },
                LeftContainer:new{ dimen = Geom:new{ w = text_w, h = tile_h - 2 * line },
                    VerticalGroup:new{ align = "left",
                        TextWidget:new{ text = row.dist, face = face(BOLD, 0.045), max_width = text_w },
                        TextWidget:new{ text = row.name, face = face(REGULAR, 0.03), max_width = text_w },
                    } },
                HorizontalSpan:new{ width = gap },
                arrow,
            } }
    end
    local function tile(row)
        if not row.id then return card(row) end
        return TapSpot:new{ region = self:placeRegion(row.id), child = card(row) }
    end
    if #panel.rows > 0 then add(VerticalSpan:new{ width = gap }, gap) end
    for r = 1, math.ceil(#panel.rows / columns) do
        local group = HorizontalGroup:new{ align = "top" }
        for c = 1, columns do
            local row = panel.rows[(r - 1) * columns + c]
            if c > 1 then table.insert(group, HorizontalSpan:new{ width = gap }) end
            table.insert(group, row and tile(row) or HorizontalSpan:new{ width = tile_w })
        end
        add(group, tile_h)
        add(VerticalSpan:new{ width = gap }, gap)
    end
    if panel.empty then
        local box = TextBoxWidget:new{ text = panel.empty, face = face(REGULAR, 0.045),
            width = w - 4 * pad, alignment = "center" }
        local box_h = box:getSize().h + 2 * pad
        add(CenterContainer:new{ dimen = Geom:new{ w = w, h = box_h }, box }, box_h)
    end
    local rest = math.max(0, h - used - close_h)
    add(VerticalSpan:new{ width = rest }, rest)
    add(CenterContainer:new{ dimen = Geom:new{ w = w, h = close_h },
        self:button("Back to the ride", w - 2 * pad, close_h, pad, y + h - close_h, "places", true) }, close_h)
    return col
end

--- The picked apps as big tiles; a tap opens one on the phone.
function RideScreen:buildApps(apps, h, y)
    local w, line = self.dimen.w, self.line
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.04)
    local gap = math.floor(short * 0.02)
    local close_h = math.floor(short * 0.12)
    local columns = w > self.dimen.h and 3 or 2
    local rows = math.max(1, math.ceil(#apps / columns))
    local tile_h = math.min(math.floor(short * 0.3), math.floor((h - close_h) / rows) - gap)
    local tile_w = math.floor((w - (columns + 1) * gap) / columns)
    local icon = math.floor(tile_h * 0.4)
    local col = VerticalGroup:new{ align = "center", VerticalSpan:new{ width = gap } }
    local used = gap
    for r = 1, rows do
        local group = HorizontalGroup:new{ align = "top" }
        for c = 1, columns do
            local app = apps[(r - 1) * columns + c]
            if c > 1 then table.insert(group, HorizontalSpan:new{ width = gap }) end
            if app then
                table.insert(self.regions, { x = gap + (c - 1) * (tile_w + gap), y = y + used,
                    w = tile_w, h = tile_h, action = "app/" .. app.id })
                table.insert(group, Card:new{ width = tile_w, height = tile_h,
                    radius = math.floor(tile_h * 0.2), border = line,
                    child = VerticalGroup:new{ align = "center",
                        self:icon(app.kind == "nav" and "dir_0" or "media_play", icon),
                        TextWidget:new{ text = app.name, face = face(BOLD, 0.042), max_width = tile_w - pad },
                    } })
            else
                table.insert(group, HorizontalSpan:new{ width = tile_w })
            end
        end
        table.insert(col, group)
        table.insert(col, VerticalSpan:new{ width = gap })
        used = used + tile_h + gap
    end
    local rest = math.max(0, h - used - close_h)
    table.insert(col, VerticalSpan:new{ width = rest })
    table.insert(col, CenterContainer:new{ dimen = Geom:new{ w = w, h = close_h },
        self:button("Back to the ride", w - 2 * pad, close_h, pad, y + h - close_h, "apps", true) })
    return col
end

--- Heights of the dock card's heading and rows.
function RideScreen:dockSizes()
    local short = math.min(self.dimen.w, self.dimen.h)
    return math.floor(short * 0.065), math.floor(short * 0.12)
end

--- Bike docks at the destination; a tap on a station asks to ride there. `y` is the card's top.
function RideScreen:dockCard(docks, y, count)
    local w, line = self.dimen.w, self.line
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.025)
    local m = self:margin()
    local head_h, row_h = self:dockSizes()
    local num_w, go_w = math.floor(short * 0.11), math.floor(short * 0.14)
    local text_w = w - 2 * m - num_w - go_w - 4 * pad
    local col = VerticalGroup:new{ align = "left",
        VerticalSpan:new{ width = 2 * line },
        CenterContainer:new{ dimen = Geom:new{ w = w, h = head_h },
            TextWidget:new{ text = "Bike docks at your destination · " .. docks.updated, face = face(BOLD, 0.036),
                max_width = w - 2 * pad } },
    }
    local row_y = y + 2 * line + head_h
    for i = 1, math.min(count, #docks.rows) do
        local d = docks.rows[i]
        local row = HorizontalGroup:new{ align = "center",
            CenterContainer:new{ dimen = Geom:new{ w = num_w, h = row_h - 3 * line },
                TextWidget:new{ text = tostring(d.free), face = face(BOLD, 0.065) } },
            HorizontalSpan:new{ width = pad },
            LeftContainer:new{ dimen = Geom:new{ w = text_w, h = row_h - 3 * line },
                VerticalGroup:new{ align = "left",
                    TextWidget:new{ text = d.name, face = face(BOLD, 0.038), max_width = text_w },
                    TextWidget:new{ text = "docks free · " .. d.bikes .. " bikes · " .. d.goal .. " from goal",
                        face = face(REGULAR, 0.028), max_width = text_w },
                } },
            HorizontalSpan:new{ width = pad },
            Card:new{ width = go_w, height = math.floor(row_h * 0.66), radius = math.floor(row_h * 0.33),
                invert = true, child = TextWidget:new{ text = "Go", face = face(BOLD, 0.042) } },
        }
        table.insert(col, CenterContainer:new{ dimen = Geom:new{ w = w, h = row_h + line },
            Card:new{ width = w - 2 * m, height = row_h - line, radius = math.floor(row_h * 0.35), border = line,
                child = row } })
        table.insert(self.regions, { x = 0, y = row_y, w = w, h = row_h + line, action = "dockask/" .. d.id })
        row_y = row_y + row_h + line
    end
    return col
end

--- "Ride to this dock?", in place of the directions.
function RideScreen:buildConfirm(dock, h, y)
    local w = self.dimen.w
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.06)
    local btn_h = math.floor(short * 0.14)
    local text = VerticalGroup:new{ align = "center",
        TextWidget:new{ text = dock.title or "Ride to this dock?", face = face(BOLD, 0.065) },
        TextWidget:new{ text = dock.name, face = face(BOLD, 0.05), max_width = w - 3 * pad },
        TextBoxWidget:new{ text = dock.text or (dock.free .. " docks free · " .. dock.goal .. " from your destination\n"
            .. "This replaces your route in CoMaps."), face = face(REGULAR, 0.038), width = w - 3 * pad,
            alignment = "center" },
    }
    if dock.apps then
        -- Shared destination: one pill per app that can guide there, then keep it or drop it.
        local rows = 2 -- save, decline
        local text_h = h - (rows + 1) * btn_h - pad
        local by = y + text_h
        local n = #dock.apps
        local gap = math.floor(pad / 3)
        local cw = math.floor((w - 2 * pad - (n - 1) * gap) / n)
        local chips = HorizontalGroup:new{}
        for i, app in ipairs(dock.apps) do
            if i > 1 then table.insert(chips, HorizontalSpan:new{ width = gap }) end
            table.insert(chips, self:button(app.name, cw, btn_h, pad + (i - 1) * (cw + gap), by,
                dock.action .. "/" .. app.id, i ~= 1))
        end
        return VerticalGroup:new{ align = "center",
            self:blackCard(text, text_h),
            HorizontalGroup:new{ HorizontalSpan:new{ width = pad }, chips },
            self:button("Save for later", w - 2 * pad, btn_h, pad, by + btn_h, dock.save, true),
            self:button(dock.decline or "Not now", w - 2 * pad, btn_h, pad, by + 2 * btn_h, "dockno", true),
            VerticalSpan:new{ width = pad },
        }
    end
    local text_h = h - 2 * btn_h - pad
    local by = y + text_h
    return VerticalGroup:new{ align = "center",
        self:blackCard(text, text_h),
        self:button("Yes, navigate there", w - 2 * pad, btn_h, pad, by, dock.action or ("dock/" .. dock.id), false),
        self:button(dock.decline or "Keep my route", w - 2 * pad, btn_h, pad, by + btn_h, "dockno", true),
        VerticalSpan:new{ width = pad },
    }
end

--- "Up next", pulled up from below; the next turn stays in view above it.
function RideScreen:buildDrawer(model, h, y)
    local w, line = self.dimen.w, self.line
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.03)
    local head_h = math.floor(short * 0.09)
    local top_h = math.floor(h * 0.35)
    local count = math.min(#model.drawer, math.max(1, math.floor((h - top_h - head_h) / math.floor(short * 0.11))))
    local row_h = math.floor(short * 0.12)
    row_h = math.min(row_h, math.floor((h - top_h - head_h - 2 * line) / count) - line)
    top_h = h - head_h - 2 * line - count * (row_h + line)

    local top
    if model.mode == "nav" then
        local text_w = math.floor(w * 0.52)
        top = HorizontalGroup:new{ align = "center",
            self:arrow(model, math.floor(math.min(top_h * 0.8, w * 0.28))),
            HorizontalSpan:new{ width = pad * 2 },
            VerticalGroup:new{ align = "left",
                TextWidget:new{ text = model.dist_value .. " " .. model.dist_unit, face = face(BOLD, 0.12) },
                TextBoxWidget:new{ text = model.instruction, face = face(BOLD, 0.045), width = text_w,
                    height = math.floor(top_h * 0.4), height_adjust = true, height_overflow_show_ellipsis = true },
            },
        }
    else
        top = TextWidget:new{ text = model.title, face = face(BOLD, 0.07) }
    end

    local col = VerticalGroup:new{ align = "left",
        self:blackCard(top, top_h),
        VerticalSpan:new{ width = line * 2 },
    }
    table.insert(self.regions, { x = 0, y = y + top_h, w = w, h = head_h + 2 * line, action = "queue" })
    table.insert(col, HorizontalGroup:new{ align = "center",
        HorizontalSpan:new{ width = pad },
        LeftContainer:new{ dimen = Geom:new{ w = math.floor(w / 2) - pad, h = head_h },
            TextWidget:new{ text = "Up next", face = face(BOLD, 0.04) } },
        CenterContainer:new{ dimen = Geom:new{ w = w - math.floor(w / 2), h = head_h },
            TextWidget:new{ text = "▼ Close", face = face(BOLD, 0.04) } },
    })
    local row_y = y + top_h + 2 * line + head_h
    for i = 1, count do
        local item = model.drawer[i]
        local text_w = w - 4 * pad - math.floor(short * 0.06)
        local m = self:margin()
        local num_w = math.floor(short * 0.06)
        text_w = w - 2 * m - num_w - 3 * pad
        table.insert(col, CenterContainer:new{ dimen = Geom:new{ w = w, h = row_h + line },
            Card:new{ width = w - 2 * m, height = row_h - line, radius = math.floor(row_h * 0.35), border = line,
                child = HorizontalGroup:new{ align = "center",
                    LeftContainer:new{ dimen = Geom:new{ w = num_w, h = row_h - 3 * line },
                        TextWidget:new{ text = tostring(i), face = face(BOLD, 0.04) } },
                    HorizontalSpan:new{ width = pad },
                    LeftContainer:new{ dimen = Geom:new{ w = text_w, h = row_h - 3 * line },
                        VerticalGroup:new{ align = "left",
                            TextWidget:new{ text = item.title, face = face(BOLD, 0.038), max_width = text_w },
                            TextWidget:new{ text = item.artist, face = face(REGULAR, 0.028), max_width = text_w },
                        } },
                } } })
        table.insert(self.regions, { x = 0, y = row_y, w = w, h = row_h + line, action = "media/queue/" .. item.id })
        row_y = row_y + row_h + line
    end
    return col
end

--- Bottom row: track text on the left, media buttons on the right.
function RideScreen:buildControls(media, drawer_open)
    local w, h, b = self.dimen.w, self.row_h, self.btn_w
    local icon = math.floor(b * 0.6)
    local m = self:margin()
    local card_w, card_h = w - 2 * m, h - m
    local buttons = HorizontalGroup:new{ align = "center" }
    local names = NavState.mediaButtons(media)
    for _, name in ipairs(names) do
        local picture = self:icon(name, icon)
        if name == "play" or name == "pause" then
            local size = math.floor(card_h * 0.78)
            picture = Card:new{ width = size, height = size, radius = math.floor(size / 2), invert = true,
                child = picture }
        end
        table.insert(buttons, CenterContainer:new{ dimen = Geom:new{ w = b, h = card_h - 2 * self.line }, picture })
    end

    local pad = math.floor(b * 0.3)
    local text_w = card_w - #names * b - 2 * pad
    -- A player with a list: tapping the title pulls it up.
    local handle = media and media.queue and not drawer_open and "▲ " or ""
    if media and media.queue then
        table.insert(self.regions, { x = 0, y = self.dimen.h - h, w = w - m - #names * b, h = h, action = "queue" })
    end
    local inside = HorizontalGroup:new{
        align = "center",
        HorizontalSpan:new{ width = pad },
        LeftContainer:new{
            dimen = Geom:new{ w = text_w, h = card_h - 2 * self.line },
            -- With a length known, the time left gets a line of its own, so it's never cut off.
            media and media.left and VerticalGroup:new{ align = "left",
                TextWidget:new{ text = handle .. media.text, face = face(BOLD, 0.034), max_width = text_w },
                TextWidget:new{ text = media.left, face = face(REGULAR, 0.03), max_width = text_w },
            } or TextBoxWidget:new{
                text = handle .. (media and media.text or ""),
                face = face(BOLD, 0.034),
                width = text_w,
                height = card_h - 4 * self.line, height_adjust = true, height_overflow_show_ellipsis = true,
            },
        },
        HorizontalSpan:new{ width = pad },
        buttons,
    }
    return CenterContainer:new{ dimen = Geom:new{ w = w, h = h },
        Card:new{ width = card_w, height = card_h, radius = math.floor(card_h / 2), border = self.line,
            child = inside } }
end


function RideScreen:buildStatus(model, h, y)
    local w = self.dimen.w
    local short = math.min(w, self.dimen.h)
    local has_places = model.places and #model.places > 0
    local col = VerticalGroup:new{
        align = "center",
        TextWidget:new{ text = model.title, face = face(BOLD, has_places and 0.07 or 0.09) },
    }
    -- With places the screen says what to do by showing them: no intro line.
    if not has_places then
        table.insert(col, VerticalSpan:new{ width = math.floor(short * 0.02) })
        table.insert(col, TextBoxWidget:new{ text = model.detail or "", face = face(REGULAR, 0.045),
            width = math.floor(w * 0.8), alignment = "center" })
    end
    if model.summary then
        col = Card:new{ width = w - 2 * self:margin(), height = math.floor(short * 0.3),
            radius = math.floor(short * 0.06), invert = true, child = col }
    end
    -- "My bike": a black pill with the bike and the name, and for a shared bike the nearest stations, two at most,
    -- one row each: name and numbers, a row of boxes (bikes) and one Walk button. Which map app Walk opens is
    -- chosen in the settings ("Walk with").
    local chip_h, chip_block = 0, nil
    local function walkApp(apps)
        local want = G_reader_settings:readSetting("ridedisplay_walk_app")
        for _, a in ipairs(apps) do if a.id == want then return a end end
        return apps[1]
    end
    if model.bike then
        local bp, bgap = math.floor(short * 0.06), math.floor(short * 0.02)
        local ch = math.floor(short * 0.12)
        local b = { ch = ch, bp = bp, gap = bgap, sh = math.floor(short * 0.1), walk_w = math.floor(w * 0.27), stations = {} }
        local h_total = ch + bgap
        if model.bike.note then
            b.note = TextWidget:new{ text = model.bike.note, face = face(REGULAR, 0.036), max_width = w - 2 * bp }
            h_total = h_total + b.note:getSize().h + bgap
        end
        b.app = walkApp(model.bike.apps or {})
        for si, st in ipairs(model.bike.near or {}) do
            if si > 2 then break end
            local text_w = w - 2 * bp - b.walk_w - bgap
            local name = TextWidget:new{ text = st.name or st.text, face = face(BOLD, 0.04), max_width = text_w }
            local sub = TextWidget:new{ text = string.format("%d bikes · %d docks", st.bikes or 0, st.free or 0),
                face = face(REGULAR, 0.032), max_width = text_w }
            local total = math.max(1, (st.bikes or 0) + (st.free or 0))
            local gauge = Gauge:new{ width = text_w, height = math.floor(short * 0.03), total = 12,
                filled = math.floor((st.bikes or 0) / total * 12 + 0.5) }
            local rule = Rule:new{ width = w - 2 * bp, height = math.max(2, self.line) }
            local text_h = name:getSize().h + sub:getSize().h + gauge.height + bgap
            local row_h = math.max(text_h, b.sh)
            local height = rule:getSize().h + bgap + row_h + bgap
            b.stations[#b.stations + 1] = { st = st, name = name, sub = sub, gauge = gauge, rule = rule, text_w = text_w, row_h = row_h, h = height }
            h_total = h_total + height
        end
        b.h = h_total
        chip_h, chip_block = h_total, b
    end
    local function chipWidget(x_top)
        local b = chip_block
        local g = VerticalGroup:new{ align = "center" }
        local pill_w = math.floor(w * 0.74)
        local m = math.floor(b.ch * 0.08)
        local label = TextWidget:new{ text = model.bike.chip, face = face(BOLD, 0.045), max_width = pill_w - b.ch * 2 }
        local caret = TextWidget:new{ text = "▾", face = face(BOLD, 0.045) }
        local row = HorizontalGroup:new{ align = "center", self:icon(model.bike.icon or "bike_city", math.floor(b.ch * 0.6)),
            HorizontalSpan:new{ width = b.gap }, label, HorizontalSpan:new{ width = b.gap }, caret }
        table.insert(self.regions, { x = math.floor((w - pill_w) / 2), y = x_top, w = pill_w, h = b.ch, action = "bike" })
        table.insert(g, CenterContainer:new{ dimen = Geom:new{ w = w, h = b.ch }, Card:new{ width = pill_w, height = b.ch - 2 * m,
            radius = math.floor((b.ch - 2 * m) / 2), border = self.line * 2, invert = true, child = row } })
        local sy = x_top + b.ch
        local function gap() table.insert(g, VerticalSpan:new{ width = b.gap }); sy = sy + b.gap end
        local function left(widget, height)
            table.insert(g, HorizontalGroup:new{ HorizontalSpan:new{ width = b.bp }, widget })
            sy = sy + height
        end
        gap()
        if b.note then left(b.note, b.note:getSize().h); gap() end
        for _, e in ipairs(b.stations) do
            left(e.rule, e.rule:getSize().h); gap()
            local action = "bike/go/" .. e.st.id .. (b.app and ("/" .. b.app.id) or "")
            local walk = self:button("Walk", b.walk_w, b.sh, b.bp + e.text_w + b.gap, sy + math.floor((e.row_h - b.sh) / 2), action, false)
            table.insert(g, HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = b.bp },
                VerticalGroup:new{ align = "left", e.name, e.sub, e.gauge }, HorizontalSpan:new{ width = b.gap }, walk })
            sy = sy + e.row_h
            gap()
        end
        return g
    end
    if model.scan and not model.places then
        -- No phone found at the saved address: a button to look for it on this network.
        local bp, bh, bgap = math.floor(short * 0.06), math.floor(short * 0.15), math.floor(short * 0.04)
        local col_h = col:getSize().h
        local top = y + math.max(0, math.floor((h - (col_h + bgap + bh)) / 2))
        local find = self:button("Find the phone", w - 2 * bp, bh, bp, top + col_h + bgap, "scan", false)
        return CenterContainer:new{ dimen = Geom:new{ w = w, h = h },
            VerticalGroup:new{ align = "center", col, VerticalSpan:new{ width = bgap }, find } }
    end
    if not model.places then
        if chip_block then
            local col_h = col:getSize().h
            local top = y + math.max(0, math.floor((h - (col_h + chip_block.gap + chip_h)) / 2))
            return CenterContainer:new{ dimen = Geom:new{ w = w, h = h },
                VerticalGroup:new{ align = "center", col, VerticalSpan:new{ width = chip_block.gap },
                    chipWidget(top + col_h + chip_block.gap) } }
        end
        return CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, col }
    end

    -- Saved places first, two per row: tap to start a cycling route. Below them the bike chip and its stations.
    -- When not all places fit, the last cell says "More places" and opens the full list.
    local pad = math.floor(short * 0.03)
    local gap = math.floor(short * 0.025)
    local bw = math.floor((w - 2 * pad - gap) / 2)
    local bh = math.floor(short * 0.14)
    local title_h = col:getSize().h
    local hint
    if not model.can_open_apps then
        hint = TextBoxWidget:new{ text = "To start routes from here, allow “opening apps” in Velin.",
            face = face(REGULAR, 0.035), width = w - 2 * pad, alignment = "center" }
    end
    local hint_h = hint and (pad + hint:getSize().h) or 0
    local n = #model.places
    local rows, more, back
    local show_all = self.places_all and n > 0
    if show_all then
        -- The whole list, and a button back.
        local avail = math.floor((h - title_h - 3 * pad - bh + gap) / (bh + gap))
        rows = math.max(1, math.min(math.ceil(n / 2), avail))
        back = true
    else
        local reserve = title_h + pad + (chip_block and (chip_h + pad) or 0) + hint_h
        local fit = math.max(2, math.floor((h - reserve + gap) / (bh + gap)))
        rows = math.min(math.ceil(n / 2), fit)
        more = math.ceil(n / 2) > fit
    end
    local cells = rows * 2
    local grid_h = rows * bh + (rows - 1) * gap
    local show_chip = chip_block and not show_all
    local total = title_h + pad + grid_h + (back and (pad + bh) or 0) + (show_chip and (chip_h + pad) or 0) + hint_h
    -- With the bikes below, start at the top; without them the list sits in the middle.
    local top = y + math.max(0, (chip_block or more) and math.min(pad, math.floor((h - total) / 2)) or math.floor((h - total) / 2))
    local grid = VerticalGroup:new{ align = "left" }
    local gy = top + title_h + pad
    for r = 1, rows do
        local row = HorizontalGroup:new{ align = "center" }
        for c = 1, 2 do
            local i = (r - 1) * 2 + c
            local x = pad + (c - 1) * (bw + gap)
            local btn
            if more and i == cells then
                btn = self:button("More places ›", bw, bh, x, gy, "places/more", true)
            elseif model.places[i] then
                btn = self:button(model.places[i], bw, bh, x, gy, "route/" .. (i - 1), true)
            end
            if btn then
                table.insert(row, btn)
                if c == 1 then table.insert(row, HorizontalSpan:new{ width = gap }) end
            end
        end
        table.insert(grid, row)
        if r < rows then table.insert(grid, VerticalSpan:new{ width = gap }) end
        gy = gy + bh + gap
    end
    local all = VerticalGroup:new{ align = "center", col, VerticalSpan:new{ width = pad }, grid }
    if back then
        table.insert(all, VerticalSpan:new{ width = pad })
        table.insert(all, self:button("Back", w - 2 * pad, bh, pad, gy - gap + pad, "places/back", false))
    end
    if show_chip then
        table.insert(all, VerticalSpan:new{ width = pad })
        table.insert(all, chipWidget(top + title_h + pad + grid_h + pad))
    end
    if hint then
        table.insert(all, VerticalSpan:new{ width = pad })
        table.insert(all, hint)
    end
    return VerticalGroup:new{
        align = "center",
        VerticalSpan:new{ width = top - y },
        CenterContainer:new{ dimen = Geom:new{ w = w, h = total }, all },
        VerticalSpan:new{ width = math.max(0, h - total - (top - y)) },
    }
end

-- ---- Settings: big rows in plain words, a keypad for the code and the address ----

local function setting(key) return G_reader_settings:readSetting(key) end

function RideScreen:settingsContent(page)
    local function toggle(label, sub, key)
        return { label = label, sub = sub, on = G_reader_settings:nilOrTrue(key), action = "settings/flip/" .. key }
    end
    if page == "home" then
        local okv, version = pcall(require, "rideversion")
        return "Settings", {
            { label = "Phone connection", sub = "Address, pairing code, find the phone", action = "settings/go/connection", arrow = true },
            { label = "Screen", sub = "Night mode, staying awake, rotation", action = "settings/go/screen", arrow = true },
            toggle("Check for updates daily", "Looks at GitHub once a day", "ridedisplay_update_check"),
            { label = "About", sub = "Velin for KOReader " .. (okv and tostring(version) or ""), action = nil },
        }
    elseif page == "connection" then
        local reachable = self.last_ok and os.time() - self.last_ok < 15
        return "Phone connection", {
            { label = "Status", sub = reachable and "The phone answers" or "No answer from the phone", value = reachable and "OK" or "–" },
            { label = "Find the phone", sub = "Searches this Wi-Fi for the app", action = "settings/scan", arrow = true },
            { label = "Phone address", sub = setting("ridedisplay_host") or "Automatic (hotspot)", value = "edit", action = "settings/key/address" },
            { label = "Pairing code", sub = setting("ridedisplay_code") and "Set" or "Off · only if the app asks for it", value = "edit", action = "settings/key/code" },
        }
    elseif page == "screen" then
        local light = {}
        if Device:hasFrontlight() then
            local powerd = Device:getPowerDevice()
            local okp, level = pcall(powerd.frontlightIntensity, powerd)
            local on = powerd:isFrontlightOn()
            light = {
                { label = "Front light", sub = on and ("Level " .. tostring(okp and level or "?") .. " of " .. tostring(powerd.fl_max or "?")) or "Off",
                    on = on, action = "settings/light/toggle" },
                { label = "Brighter", value = "+", action = "settings/light/up" },
                { label = "Dimmer", value = "–", action = "settings/light/down" },
            }
        end
        local rows = {
            toggle("Night mode at sunset", "Dark screen and light on after dark", "ridedisplay_auto_night"),
            { label = "Street map", sub = ({ all = "All streets", main = "Main streets only", off = "Off" })[NavState.streetLevel(G_reader_settings)],
                value = "›", action = "settings/cycle/streets" },
            toggle("Keep awake while riding", "Applies the next time the display opens", "ridedisplay_keep_awake"),
            toggle("Start when I join Wi-Fi", "Opens the display when a ride is running", "ridedisplay_auto_open"),
            { label = "Turn the screen", sub = "A quarter turn, like the rotate button", value = "↻", action = "settings/rotate" },
        }
        local walk = self:walkRow()
        if walk then table.insert(rows, 1, walk) end
        for i = #light, 1, -1 do table.insert(rows, 1, light[i]) end
        return "Screen", rows
    end
end

-- "Walk with": which map app the Walk button on a bike station opens (only when there is a choice).
function RideScreen:walkRow()
    local apps = self.model and self.model.bike and self.model.bike.apps or {}
    if #apps < 2 then return nil end
    local want, name = G_reader_settings:readSetting("ridedisplay_walk_app"), apps[1].name
    for _, a in ipairs(apps) do if a.id == want then name = a.name end end
    return { label = "Walk with", sub = name, value = "›", action = "settings/cycle/walk" }
end

function RideScreen:onSettingsTap(action)
    local verb, arg = action:match("^settings/(%a+)/?(.*)$")
    if action == "settings" then
        self.settings_page, self.settings_stack = "home", {}
    elseif verb == "back" then
        if self.settings_page == "keypad" then self.settings_page = self.settings_return or "home"
        elseif self.settings_page == "home" then self.settings_page = nil
        else self.settings_page = "home" end
    elseif verb == "go" then
        self.settings_page = arg
    elseif verb == "cycle" and arg == "walk" then
        local apps = self.model and self.model.bike and self.model.bike.apps or {}
        local want, idx = G_reader_settings:readSetting("ridedisplay_walk_app"), 1
        for i, a in ipairs(apps) do if a.id == want then idx = i end end
        if #apps > 0 then G_reader_settings:saveSetting("ridedisplay_walk_app", apps[idx % #apps + 1].id) end
        if G_reader_settings.flush then G_reader_settings:flush() end
    elseif verb == "cycle" and arg == "streets" then
        G_reader_settings:saveSetting("ridedisplay_street_level", NavState.nextStreetLevel(NavState.streetLevel(G_reader_settings)))
        if G_reader_settings.flush then G_reader_settings:flush() end
    elseif verb == "flip" then
        G_reader_settings:flipNilOrTrue(arg)
        if G_reader_settings.flush then G_reader_settings:flush() end
    elseif verb == "light" then
        local powerd = Device:getPowerDevice()
        if arg == "toggle" then
            powerd:toggleFrontlight()
        else
            local step = math.max(1, math.floor((powerd.fl_max or 24) / 12))
            local level = powerd:frontlightIntensity() + (arg == "up" and step or -step)
            powerd:setIntensity(math.max(0, math.min(powerd.fl_max or 24, level)))
        end
    elseif verb == "rotate" then
        self:rotate()
        return
    elseif verb == "scan" then
        self.settings_page = nil
        self:show(self.model, true)
        if self.on_scan then self.on_scan() end
        return
    elseif verb == "key" then
        self.settings_return = self.settings_page
        self.keypad = { key = arg, text = "", title = arg == "code" and "Pairing code" or "Phone address",
            help = arg == "code" and "The six digits shown in the phone app" or "For example 192.168.0.201" }
        self.settings_page = "keypad"
    elseif verb == "press" then
        local k = self.keypad
        if arg == "del" then k.text = k.text:sub(1, -2)
        elseif #k.text < 15 then k.text = k.text .. arg end
    elseif verb == "save" then
        local k = self.keypad
        local name = k.key == "code" and "ridedisplay_code" or "ridedisplay_host"
        G_reader_settings:saveSetting(name, k.text ~= "" and k.text or nil)
        if G_reader_settings.flush then G_reader_settings:flush() end
        self.settings_page = self.settings_return or "connection"
    end
    self:show(self.model, true)
end

function RideScreen:buildSettings()
    local w, h = self.dimen.w, self.dimen.h
    local short = math.min(w, h)
    local pad, gap = math.floor(short * 0.04), math.floor(short * 0.025)
    local col = VerticalGroup:new{ align = "left" }
    local used = 0
    local function add(widget, height) table.insert(col, widget); used = used + height end
    local head_h = math.floor(short * 0.14)
    local back = self:button("‹", head_h, head_h, pad, 0, "settings/back", true)
    local title_text = self.settings_page == "keypad" and self.keypad.title or select(1, self:settingsContent(self.settings_page))
    local title = TextWidget:new{ text = title_text, face = face(BOLD, 0.06) }
    add(HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = pad }, back,
        HorizontalSpan:new{ width = gap }, title }, head_h)
    add(LineWidget:new{ dimen = Geom:new{ w = w, h = self.line * 2 }, background = BLACK }, self.line * 2)

    if self.settings_page == "keypad" then
        local k = self.keypad
        local shown = TextWidget:new{ text = (k.text ~= "" and k.text or "–"), face = face(BOLD, 0.11) }
        local help = TextWidget:new{ text = k.help, face = face(REGULAR, 0.032), max_width = w - 2 * pad }
        local top_h = shown:getSize().h + help:getSize().h + 2 * gap
        add(CenterContainer:new{ dimen = Geom:new{ w = w, h = top_h }, VerticalGroup:new{ align = "center", help, shown } }, top_h)
        local keys = { "1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "del" }
        local foot_h = math.floor(short * 0.14)
        local kh = math.floor((h - used - foot_h - 2 * gap) / 4) - gap
        local kw = math.floor((w - 2 * pad - 2 * gap) / 3)
        for r = 1, 4 do
            local row = HorizontalGroup:new{ align = "center" }
            for c = 1, 3 do
                local key = keys[(r - 1) * 3 + c]
                if c > 1 then table.insert(row, HorizontalSpan:new{ width = gap }) end
                table.insert(row, self:button(key == "del" and "Del" or key, kw, kh,
                    pad + (c - 1) * (kw + gap), used, "settings/press/" .. key, true))
            end
            add(CenterContainer:new{ dimen = Geom:new{ w = w, h = kh + gap }, row }, kh + gap)
        end
        local half = math.floor((w - 2 * pad - gap) / 2)
        local fy = h - foot_h
        add(VerticalSpan:new{ width = math.max(0, fy - used) }, math.max(0, fy - used))
        add(CenterContainer:new{ dimen = Geom:new{ w = w, h = foot_h }, HorizontalGroup:new{ align = "center",
            self:button("Cancel", half, foot_h, pad, fy, "settings/back", true),
            HorizontalSpan:new{ width = gap },
            self:button("Save", half, foot_h, pad + half + gap, fy, "settings/save", false) } }, foot_h)
        return col
    end

    local _, rows = self:settingsContent(self.settings_page)
    local rh = math.floor(short * 0.145)
    for _, row in ipairs(rows) do
        local right
        if row.on ~= nil then
            right = Card:new{ width = math.floor(short * 0.17), height = math.floor(short * 0.09), radius = math.floor(short * 0.045),
                border = self.line * 2, invert = row.on,
                child = TextWidget:new{ text = row.on and "ON" or "OFF", face = face(BOLD, 0.036) } }
        elseif row.value then
            right = TextWidget:new{ text = row.value, face = face(BOLD, 0.045) }
        elseif row.arrow then
            right = TextWidget:new{ text = "›", face = face(BOLD, 0.07) }
        end
        local right_w = right and right:getSize().w or 0
        local text_w = w - 2 * pad - right_w - gap
        local lines = VerticalGroup:new{ align = "left",
            TextWidget:new{ text = row.label, face = face(BOLD, 0.045), max_width = text_w } }
        if row.sub then
            table.insert(lines, TextWidget:new{ text = row.sub, face = face(REGULAR, 0.03), max_width = text_w })
        end
        local line_group = HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = pad },
            LeftContainer:new{ dimen = Geom:new{ w = text_w, h = rh }, lines },
            HorizontalSpan:new{ width = gap } }
        if right then table.insert(line_group, right) end
        if row.action then
            table.insert(self.regions, { x = 0, y = used, w = w, h = rh, action = row.action })
        end
        add(line_group, rh)
        add(LineWidget:new{ dimen = Geom:new{ w = w, h = self.line }, background = BLACK }, self.line)
    end
    return col
end

--- "Riding today": own bike or a shared one, the type of an own bike, remember it for this city.
function RideScreen:buildBikePick(pick, h, y)
    local w = self.dimen.w
    local short = math.min(w, self.dimen.h)
    local pad, gap = math.floor(short * 0.04), math.floor(short * 0.025)
    local col = VerticalGroup:new{ align = "center" }
    local used = 0
    local function add(widget, height) table.insert(col, widget); used = used + height end
    local title = TextWidget:new{ text = "Riding today", face = face(BOLD, 0.07) }
    add(CenterContainer:new{ dimen = Geom:new{ w = w, h = title:getSize().h + pad }, title }, title:getSize().h + pad)
    -- Own / shared: two big cards with a picture, the chosen one filled (black).
    local ch = math.floor(short * 0.36)
    local half = math.floor((w - 2 * pad - gap) / 2)
    local on_type
    for _, t in ipairs(pick.types) do if t.on then on_type = t end end
    local function card(x, name, sub1, sub2, icon, action, chosen)
        table.insert(self.regions, { x = x, y = y + used, w = half, h = ch, action = action })
        return Card:new{ width = half, height = ch, radius = math.floor(ch * 0.1), border = self.line * 2, invert = chosen,
            child = VerticalGroup:new{ align = "center", self:icon(icon, math.floor(ch * 0.46)),
                TextWidget:new{ text = name, face = face(BOLD, 0.042), max_width = half - gap },
                TextWidget:new{ text = sub1, face = face(REGULAR, 0.03), max_width = half - gap },
                TextWidget:new{ text = sub2, face = face(REGULAR, 0.03), max_width = half - gap } } }
    end
    local row = HorizontalGroup:new{ align = "top",
        card(pad, on_type and ("My " .. on_type.name:lower() .. " bike") or "My bike", "Own bike", "Parking at your goal",
            on_type and on_type.icon or "bike_city", "bike/kind/own", pick.kind == "own"),
        HorizontalSpan:new{ width = gap },
        card(pad + half + gap, pick.city ~= "" and pick.city or "Shared", pick.shared_here and ("Shared · " .. pick.city) or "None near you",
            pick.shared_here and "Bikes and docks near you" or "", "bike_shared", "bike/kind/shared", pick.kind == "shared") }
    add(CenterContainer:new{ dimen = Geom:new{ w = w, h = ch + gap }, row }, ch + gap)
    if pick.kind == "own" then
        local columns = 3
        local tile_w = math.floor((w - 2 * pad - (columns - 1) * gap) / columns)
        local tile_h = math.floor(short * 0.25)
        for r = 1, 2 do
            local group = HorizontalGroup:new{ align = "top" }
            for c = 1, columns do
                local t = pick.types[(r - 1) * columns + c]
                if c > 1 then table.insert(group, HorizontalSpan:new{ width = gap }) end
                table.insert(self.regions, { x = pad + (c - 1) * (tile_w + gap), y = y + used,
                    w = tile_w, h = tile_h, action = "bike/type/" .. t.id })
                table.insert(group, Card:new{ width = tile_w, height = tile_h, radius = math.floor(tile_h * 0.2),
                    border = self.line * (t.on and 4 or 1),
                    child = VerticalGroup:new{ align = "center",
                        self:icon(t.icon, math.floor(tile_h * 0.48)),
                        TextWidget:new{ text = t.name, face = face(BOLD, 0.04), max_width = tile_w - gap } } })
            end
            add(CenterContainer:new{ dimen = Geom:new{ w = w, h = tile_h + gap }, group }, tile_h + gap)
        end
    elseif pick.shared_here then
        -- Remember it for this city, or ask each time: two rows, the active one marked ON.
        local rh = math.floor(short * 0.11)
        for _, opt in ipairs({ { pick.city .. ": remember this", "on", pick.remember }, { "Ask me each time", "off", not pick.remember } }) do
            local label = TextWidget:new{ text = opt[1], face = face(BOLD, 0.04), max_width = w - 2 * pad - math.floor(short * 0.3) }
            local pill_w = math.floor(short * 0.26)
            table.insert(self.regions, { x = pad, y = y + used, w = w - 2 * pad, h = rh, action = "bike/remember/" .. opt[2] })
            add(CenterContainer:new{ dimen = Geom:new{ w = w, h = rh + gap }, HorizontalGroup:new{ align = "center", label,
                HorizontalSpan:new{ width = w - 2 * pad - label:getSize().w - pill_w },
                Card:new{ width = pill_w, height = rh - gap, radius = math.floor((rh - gap) / 2), border = self.line * 2, invert = opt[3],
                    child = TextWidget:new{ text = opt[3] and "ON" or "OFF", face = face(BOLD, 0.04) } } } }, rh + gap)
        end
    end
    local close_h = math.floor(short * 0.14)
    local rest = math.max(0, h - used - close_h)
    add(VerticalSpan:new{ width = rest }, rest)
    add(CenterContainer:new{ dimen = Geom:new{ w = w, h = close_h },
        self:button("Done", w - 2 * pad, close_h, pad, y + h - close_h, "bike", false) }, close_h)
    return col
end

--- The phone has been silent for a while: a black strip says so, and the card shows a dino
-- and the last street instead of the arrow and the distance. The numbers stay below.
function RideScreen:buildStale(model, h, y)
    local w = self.dimen.w
    local short = math.min(w, self.dimen.h)
    local m = self:margin()
    local strip_h = math.floor(short * 0.15)
    local stats = self:statsCard(model.cells, strip_h, nil, nil)

    local bar_text = TextWidget:new{ text = model.stale .. " · may be out of date", face = face(BOLD, 0.04),
        fgcolor = WHITE, max_width = w - 2 * m }
    local bar_h = math.floor(short * 0.085)
    local bar = FrameContainer:new{ background = BLACK, bordersize = 0, padding = 0, margin = 0,
        CenterContainer:new{ dimen = Geom:new{ w = w, h = bar_h }, bar_text } }

    local card_h = h - bar_h - strip_h
    local scale = math.max(2, math.floor(math.min(short * 0.22, card_h * 0.4) / #DINO))
    local sprites = HorizontalGroup:new{ align = "bottom",
        Sprite:new{ rows = DINO, scale = scale }, HorizontalSpan:new{ width = scale * 2 },
        Sprite:new{ rows = CACTUS, scale = scale } }
    local street = TextBoxWidget:new{ text = (model.street or "") ~= "" and model.street or model.instruction or "",
        face = face(BOLD, 0.07), bold = true, width = math.floor(w * 0.8), alignment = "center" }
    local content = VerticalGroup:new{ align = "center", sprites,
        VerticalSpan:new{ width = math.floor(short * 0.04) }, street }
    local card = CenterContainer:new{ dimen = Geom:new{ w = w, h = card_h },
        Card:new{ width = w - 2 * m, height = card_h - m, radius = math.floor(short * 0.06),
            border = self.line * 2, invert = false, child = content } }

    return VerticalGroup:new{ align = "center", bar, card, stats }
end

function RideScreen:buildNav(model, h, compact, y)
    local w = self.dimen.w
    local landscape = w > h * 1.2
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.04)
    local line = self.line

    -- The numbers, in the same card as in the map view.
    local strip_h = math.floor(short * 0.15) + self:riderHeight(model.progress, model.profile)
    local strip = self:statsCard(model.cells, strip_h, model.progress, model.profile)

    -- Short lines about what's ahead: places, daylight, wind. Left out while a call takes the room.
    local notes, notes_h = nil, 0
    if model.notes and not compact then
        local note_h = math.floor(short * 0.065)
        notes = VerticalGroup:new{ align = "center" }
        for _, text in ipairs(model.notes) do
            table.insert(notes, CenterContainer:new{
                dimen = Geom:new{ w = w, h = note_h },
                TextWidget:new{ text = text, face = face(BOLD, 0.038), max_width = w - 2 * pad },
            })
            notes_h = notes_h + note_h
        end
        table.insert(notes, 1, hline(w, line))
        notes_h = notes_h + line
    end

    -- Landscape has no room around the arrow: the places go in a row below it. The same
    -- goes for upright when the route preview takes the lower half.
    local bw, bh = self:markSize()
    local marks = not compact and model.marks or nil
    local preview = not compact and not landscape and model.path or nil
    local row_places = marks
    local row_h = row_places and bh + pad or 0
    if row_places then marks = nil end

    -- The route's profile takes the progress bar's place; a climb gets a card of its own.
    local profile, climb = model.profile, nil
    local bar_h = 0
    if profile and not compact then
        if profile.climb then
            local card, card_h = self:climbCard(profile.climb, w)
            climb = VerticalGroup:new{ align = "left", hline(w, line), card }
            notes = notes and VerticalGroup:new{ align = "center", climb, notes } or climb
            notes_h = notes_h + card_h + line
        end
    end

    -- Close to the goal the stations go where the notes were, and the arrow moves aside.
    if model.docks and not model.docks.on_map and not model.docks.badges and not compact then
        compact = true
        preview, row_places, row_h = nil, nil, 0 -- the stations get the room
        profile, bar_h = nil, 0
        local rows = landscape and 2 or 3
        local head_h, row_h = self:dockSizes()
        local card_h = 2 * line + head_h + math.min(rows, #model.docks.rows) * (row_h + line)
        notes = self:dockCard(model.docks, y + h - strip_h - bar_h - card_h, rows)
        notes_h = card_h
    end

    -- Main area: arrow, distance, instruction. Side by side in landscape or when a call takes space.
    local main_h = h - strip_h - notes_h - bar_h - row_h
    -- The preview gets what the directions can spare; too little and it stays away.
    local map_h = 0
    if preview then
        local need = math.floor(short * (row_places and 0.47 or 0.62))
        map_h = math.min(math.floor(short * 0.4), main_h - need - line)
        if map_h < math.floor(short * 0.2) then map_h = 0 else main_h = main_h - map_h - line end
    end
    local side = landscape or compact or (row_places and map_h > 0) or main_h < short * 0.78
    local text_w = side and math.floor(w * 0.54) or (w - 2 * pad - 2 * self:margin())
    -- Keep a band at the top for places, so they never cover the arrow.
    local band = marks and bh or 0
    local arrow = math.floor(side and math.min(w * 0.28, main_h * 0.72)
        or math.min(w * 0.45, main_h - short * 0.5))
    local big, small = compact and 0.15 or 0.22, compact and 0.05 or 0.06
    if side then
        -- Distance and two lines of street name have to fit the height that's left.
        local room = main_h / short - (model.banner and 0.08 or 0)
        small = math.min(small, math.max(0.04, room * 0.15))
        big = math.min(big, math.max(0.09, (room - 2 * small * 1.4 - 0.02) / 1.4))
    end
    local dist = self:distance(model.dist_value, model.dist_unit, big, big * 0.4)
    local instruction = TextBoxWidget:new{
        text = model.instruction, face = face(BOLD, small), bold = true,
        width = text_w, alignment = side and "left" or "center",
    }
    -- Side by side: only limit the street name when it really is too tall, so it stays centred.
    local room = math.max(math.floor(short * small * 1.5), main_h - dist:getSize().h - 2 * self:margin())
    if side and instruction:getSize().h > room then
        instruction:free()
        instruction = TextBoxWidget:new{ text = model.instruction, face = face(BOLD, small), bold = true,
            width = text_w, height = room, height_adjust = true, height_overflow_show_ellipsis = true }
    end
    local banner
    if model.banner then
        banner = FrameContainer:new{
            background = BLACK, bordersize = 0, padding = math.floor(pad / 2),
            TextWidget:new{ text = model.banner, face = face(BOLD, 0.045), fgcolor = WHITE },
        }
    end

    local main
    if side then
        local text_col = VerticalGroup:new{ align = "left" }
        if banner then table.insert(text_col, banner) end
        table.insert(text_col, dist)
        table.insert(text_col, instruction)
        main = HorizontalGroup:new{ align = "center",
            self:arrow(model, arrow), HorizontalSpan:new{ width = pad * 2 }, text_col }
    else
        main = VerticalGroup:new{ align = "center" }
        if banner then
            table.insert(main, banner)
            table.insert(main, VerticalSpan:new{ width = pad })
        end
        table.insert(main, self:arrow(model, arrow))
        table.insert(main, dist)
        table.insert(main, instruction)
    end

    local area = self:blackCard(main, main_h)
    if marks then
        local edge, low = math.floor(pad / 2), bh + math.floor(pad / 2)
        local at = {
            upleft = { edge, 0 }, up = { math.floor((w - bw) / 2), 0 }, upright = { w - bw - edge, 0 },
            left = { edge, low }, right = { w - bw - edge, low },
        }
        area = OverlapGroup:new{
            allow_mirroring = false, -- left and right are real directions here
            dimen = Geom:new{ w = w, h = main_h },
            VerticalGroup:new{ align = "center", VerticalSpan:new{ width = band },
                self:blackCard(main, main_h - band) },
        }
        for _, m in ipairs(marks) do
            local box = self:mark(m, bw, bh)
            box.overlap_offset = at[m.slot]
            table.insert(area, box)
        end
    end

    local below = VerticalGroup:new{ align = "center" }
    if row_places then
        local row = HorizontalGroup:new{ align = "center" }
        for i, m in ipairs(row_places) do
            if i > 1 then table.insert(row, HorizontalSpan:new{ width = pad * 2 }) end
            table.insert(row, self:mark(m, bw, bh))
        end
        table.insert(below, CenterContainer:new{ dimen = Geom:new{ w = w, h = row_h }, row })
    end
    if map_h > 0 then
        table.insert(self.regions, { x = 0, y = y + main_h + row_h, w = w, h = map_h + line, action = "map" })
        table.insert(below, hline(w, line))
        table.insert(below, RouteLine:new{ width = w, height = map_h, path = self:placeTaps(model.path),
            thick = math.floor(short * 0.018), screen = self })
    end

    return VerticalGroup:new{
        align = "center",
        area,
        below,
        notes or VerticalSpan:new{ width = 0 },
        strip,
    }
end

--- The emergency screens: a black banner, a few plain words, and big buttons.
function RideScreen:buildSos(model)
    local w, h = self.dimen.w, self.dimen.h
    local short = math.min(w, h)
    local pad = math.floor(short * 0.06)
    local gap = math.floor(short * 0.03)
    local phase = model.phase
    local banner_text = ({ countdown = "EMERGENCY ALERT", sending = "SENDING THE ALERT", sent = "ALERT SENT",
        failed = "ALERT NOT SENT", lost = "NO CONTACT WITH THE PHONE" })[phase] or "EMERGENCY"
    local function words(text, size, bold)
        return TextBoxWidget:new{ text = text, face = face(bold and BOLD or REGULAR, size),
            width = w - 2 * pad, alignment = "center" }
    end
    local items = {}
    local function say(text, size, bold) items[#items + 1] = { widget = words(text, size, bold) } end
    local function btn(text, bh, action, outline)
        items[#items + 1] = { button = text, h = bh, action = action, outline = outline }
    end
    local big, small = math.floor(short * 0.2), math.floor(short * 0.11)

    if phase == "countdown" then
        items[#items + 1] = { widget = TextWidget:new{ text = tostring(model.left or 0), face = face(BOLD, 0.32) } }
        say("Sending your position to", 0.05, false)
        say(model.to, 0.06, true)
        btn("CANCEL", big, "sos/cancel", false)
        btn("Send now", small, "sos/now", true)
    elseif phase == "sending" then
        say("Sending to", 0.05, false)
        say(model.to, 0.07, true)
        say("Call " .. (model.number or "112") .. " if you need help right now.", 0.045, false)
    elseif phase == "sent" then
        say(model.to .. " have your position", 0.07, true)
        say((model.sent and ("Sent " .. model.sent .. ". ") or "") .. "It updates every minute until you stop it.", 0.045, false)
        if model.dial then btn("Call " .. (model.number or "112"), big, "sos/dial", false) end
        btn("Stop sharing", small, "sos/stop", true)
    elseif phase == "failed" then
        say("The alert did not go out.", 0.07, true)
        say("Check the signal on your phone. Call " .. (model.number or "112") .. " if you need help.", 0.045, false)
        if model.dial then btn("Call " .. (model.number or "112"), big, "sos/dial", false) end
        btn("Try again", small, "sos/start", true)
        btn("Close", small, "sos/stop", true)
    else -- lost
        say("This screen cannot tell whether the alert was sent.", 0.06, true)
        say("Call the emergency number yourself if you need help.", 0.05, false)
        btn("Close", small, "close", true)
    end

    -- The banner, then everything else centred in what is left.
    local banner_h = math.floor(self.header_h * 1.5)
    local total = 0
    for i, it in ipairs(items) do
        it.height = it.button and it.h or it.widget:getSize().h
        total = total + it.height + (i > 1 and gap or 0)
    end
    local top = banner_h + math.max(gap, math.floor((h - banner_h - total) / 2))
    local stack = VerticalGroup:new{ align = "center" }
    table.insert(stack, FrameContainer:new{ background = BLACK, bordersize = 0, padding = 0, margin = 0,
        CenterContainer:new{ dimen = Geom:new{ w = w, h = banner_h },
            TextWidget:new{ text = banner_text, face = face(BOLD, 0.05), fgcolor = WHITE, max_width = w - 2 * pad } } })
    table.insert(stack, VerticalSpan:new{ width = top - banner_h })
    local y = top
    for i, it in ipairs(items) do
        if it.button then
            table.insert(stack, self:button(it.button, w - 2 * pad, it.h, pad, y, it.action, it.outline))
        else
            table.insert(stack, CenterContainer:new{ dimen = Geom:new{ w = w, h = it.height }, it.widget })
        end
        y = y + it.height
        if i < #items then
            table.insert(stack, VerticalSpan:new{ width = gap })
            y = y + gap
        end
    end
    return Sheet:new{ dimen = self.dimen:copy(), child = stack }
end

function RideScreen:build(model)
    self.regions = {}
    if model.mode ~= "message" or not model.places then self.places_all = nil end
    if self.settings_page then
        -- A white sheet over the whole screen: the pages draw no background of their own.
        return Sheet:new{ dimen = self.dimen:copy(), child = self:buildSettings() }
    end
    if model.mode == "sos" then return self:buildSos(model) end
    local w, h, line = self.dimen.w, self.dimen.h, self.line
    local stack = VerticalGroup:new{ align = "left" }
    local y = 0

    self.model_for_header = model
    table.insert(stack, self:buildHeader(model.header or {}))
    table.insert(stack, VerticalSpan:new{ width = line })
    y = y + self.header_h + line

    local call_h = 0
    if model.call then
        local widget
        widget, call_h = self:buildCall(model.call, y)
        table.insert(stack, widget)
        y = y + call_h
    end

    -- Without music controls the bottom row is gone and the directions get the room.
    -- No music bar when there is no media at all (no phone, nothing playing) or it is switched off.
    local no_bar = model.hide_media or not model.media
    local row_h = no_bar and 0 or self.row_h + line

    local msg_h = 0
    local msg_widget
    if model.message then
        local msg_y = h - row_h - math.floor(math.min(w, h) * 0.17)
        msg_widget, msg_h = self:buildMessage(model.message, msg_y)
        msg_h = msg_h + line
    end

    -- A new plugin version is waiting (ready screen only): a thin bar above the controls.
    local update_h = model.update and math.floor(math.min(w, h) * 0.12) or 0
    local body_h = h - y - msg_h - row_h - update_h
    if model.drawer then
        table.insert(stack, self:buildDrawer(model, body_h, y))
    elseif model.apps then
        table.insert(stack, self:buildApps(model.apps, body_h, y))
    elseif model.bikepick then
        table.insert(stack, self:buildBikePick(model.bikepick, body_h, y))
    elseif model.confirm then
        table.insert(stack, self:buildConfirm(model.confirm, body_h, y))
    elseif model.panel then
        table.insert(stack, self:buildPanel(model.panel, body_h, y))
    elseif model.map_big and not (model.docks and not model.docks.on_map) then
        table.insert(stack, self:buildMap(model, body_h, y))
    elseif model.stale then
        table.insert(stack, self:buildStale(model, body_h, y))
    elseif model.mode == "nav" then
        table.insert(stack, self:buildNav(model, body_h, model.call ~= nil, y))
    else
        table.insert(stack, self:buildStatus(model, body_h, y))
    end

    if model.update then
        local top = y + body_h
        table.insert(self.regions, { x = 0, y = top, w = w, h = update_h, action = "update" })
        local label = TextWidget:new{ text = "Update " .. model.update .. " available", face = face(BOLD, 0.042) }
        local pill = FrameContainer:new{ bordersize = self.line * 2, radius = math.floor(update_h * 0.3),
            padding = math.floor(update_h * 0.1), margin = 0,
            TextWidget:new{ text = "Update", face = face(BOLD, 0.042) } }
        table.insert(stack, CenterContainer:new{ dimen = Geom:new{ w = w, h = update_h },
            HorizontalGroup:new{ align = "center", label, HorizontalSpan:new{ width = math.floor(w * 0.05) }, pill } })
    end
    if msg_widget then
        table.insert(stack, hline(w, line))
        table.insert(stack, msg_widget)
    end
    if not no_bar then
        table.insert(stack, VerticalSpan:new{ width = line })
        table.insert(stack, self:buildControls(model.media, model.drawer ~= nil))
    end

    return FrameContainer:new{
        dimen = self.dimen:copy(),
        background = WHITE, bordersize = 0, padding = 0, margin = 0,
        stack,
    }
end

function RideScreen:onShow()
    UIManager:setDirty(self, "full")
end

function RideScreen:onClose()
    UIManager:close(self)
    return true
end

function RideScreen:onCloseWidget()
    self:cancelSosHold()
    if self.line_cache and self.line_cache.bb then self.line_cache.bb:free() end
    self.line_cache = {}
    UIManager:unschedule(self.poll_task)
    UIManager:unschedule(self.watch_task)
    if Screen:getRotationMode() ~= self.orig_rotation then Screen:setRotationMode(self.orig_rotation) end
    if self.keep_awake then
        UIManager:allowStandby()
        PluginShare.pause_auto_suspend = self.prev_pause_auto_suspend
    end
    if self.on_close then self.on_close() end
    UIManager:setDirty(nil, "full")
end

-- A slow screen, tap or poll goes into the log with how long it held the reader (a freeze is then traceable).
do
    local gettime = require("socket").gettime
    for _, name in ipairs({ "show", "onTapControl", "pollOnce" }) do
        local f = RideScreen[name]
        RideScreen[name] = function(self, ...)
            local t0 = gettime()
            local r = table.pack(f(self, ...))
            local took = gettime() - t0
            if took > 1.5 then logger.warn(string.format("RideDisplay: %s took %.1f s", name, took)) end
            return table.unpack(r, 1, r.n)
        end
    end
end

return RideScreen
