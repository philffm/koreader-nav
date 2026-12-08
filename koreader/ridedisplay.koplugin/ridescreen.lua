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
local PluginShare = require("pluginshare")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local bit = require("bit")
local logger = require("logger")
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
        self.ges_events.Close = { GestureRange:new{ ges = "hold", range = whole } }
        self.ges_events.TapControl = { GestureRange:new{ ges = "tap", range = whole } }
    end
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
        -- Page-turn keys (Kindle Oasis, Kobo Libra) and Bluetooth remotes that send them.
        self.key_events.KeyPlayPause = { { Device.input.group.PgFwd } }
        self.key_events.KeyNext = { { Device.input.group.PgBack } }
    end
    self.redraws = 0
    self.regions = {}
    self.model = NavState.model(nil, "Connecting…", self:context())
    self[1] = self:build(self.model)

    -- Stay awake for the whole ride.
    UIManager:preventStandby()
    self.prev_pause_auto_suspend = PluginShare.pause_auto_suspend
    PluginShare.pause_auto_suspend = true

    self.poll_task = function() self:poll() end
    UIManager:scheduleIn(0.5, self.poll_task)
end

function RideScreen:updateDimen()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local short = math.min(self.dimen.w, self.dimen.h)
    self.row_h = math.floor(short * 0.13)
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
    }
end

function RideScreen:show(model, force_full)
    self.model = model
    self[1] = self:build(model)
    self.redraws = self.redraws + 1
    local mode = "ui"
    if force_full or self.redraws % FULL_REFRESH_EVERY == 0 or model.mode ~= "nav" then mode = "full" end
    UIManager:setDirty(self, mode)
end

function RideScreen:poll()
    UIManager:unschedule(self.poll_task)
    local ok, state, err = pcall(self.fetch)
    if not ok then
        logger.warn("RideDisplay: fetch failed", state)
        state, err = nil, "Request failed"
    end
    local model = NavState.model(state, err, self:context())

    -- Night mode follows sunset at the destination; keep the last answer between routes.
    if model.dark ~= nil then self.dark = model.dark end
    if self.dark ~= nil and self.dark ~= self.applied_dark and self.set_night then
        self.applied_dark = self.dark
        self.set_night(self.dark)
        self:show(model, true)
    elseif not NavState.same(model, self.model) then
        -- A new call or message: flash the whole screen so it's noticed.
        local alert = (model.call and not self.model.call)
            or (model.message and (not self.model.message or self.model.message.id ~= model.message.id))
        self:show(model, alert)
    end
    -- Kindle's own screensaver timer ignores KOReader's autosuspend pause.
    if Device:isKindle() and Device.powerd.resetT1Timeout then
        Device.powerd:resetT1Timeout()
    end
    -- Phone unreachable: back off so blocked requests don't make taps unresponsive.
    UIManager:scheduleIn(state and self.interval or math.max(self.interval, 5), self.poll_task)
end

function RideScreen:onTapControl(_, ges)
    local media = self.model.media
    local action = NavState.findRegion(self.regions, ges.pos.x, ges.pos.y)
        or NavState.hitTest(ges.pos.x, ges.pos.y, self.dimen.w, self.dimen.h, self.row_h, self.btn_w, media)
    if action == "close" then
        self:onClose()
    elseif action == "rotate" then
        self:rotate()
    elseif action then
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
    local ok, err = pcall(self.command, action)
    if not ok then logger.warn("RideDisplay: command failed", action, err) end
    self:poll() -- show the result right away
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
function RideScreen:button(text, w, h, x, y, action, inverted)
    table.insert(self.regions, { x = x, y = y, w = w, h = h, action = action })
    local m = math.floor(h * 0.08)
    return FrameContainer:new{
        width = w, height = h, margin = m, padding = 0,
        bordersize = self.line * 2, radius = math.max(math.floor(h * 0.15), self.line * 6), -- smaller radii leave notches in thick borders
        background = inverted and WHITE or BLACK,
        CenterContainer:new{
            dimen = Geom:new{ w = w - 2 * m - 4 * self.line, h = h - 2 * m - 4 * self.line },
            TextWidget:new{ text = text, face = face(BOLD, 0.045), fgcolor = inverted and BLACK or WHITE },
        },
    }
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
    local n_sq = self.model_for_header and self.model_for_header.can_open_apps and 3 or 2
    local buttons = HorizontalGroup:new{ align = "center" }
    if n_sq == 3 then
        table.insert(buttons, square("mic", "assistant", w - 3 * h - self.line))
    end
    table.insert(buttons, square("rotate", "rotate", w - 2 * h - self.line))
    table.insert(buttons, LineWidget:new{ dimen = Geom:new{ w = self.line, h = h } })
    table.insert(buttons, square("close", "close", w - h))

    -- Only the items that fit, in priority order, so nothing runs under the buttons.
    local widgets, widths = {}, {}
    for i, item in ipairs(header) do
        local text = TextWidget:new{ text = item.text, face = face(item.low and BOLD or REGULAR, 0.035),
            fgcolor = item.low and WHITE or BLACK }
        if item.low then
            text = FrameContainer:new{ background = BLACK, bordersize = 0, padding = math.floor(pad / 4), text }
        end
        widgets[i], widths[i] = text, text:getSize().w
    end
    local buttons_w = n_sq * h + self.line
    local available = w - buttons_w - 2 * pad
    local count = NavState.fitHeader(widths, gap, available)
    local row = HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = pad } }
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
    local btn_h = math.floor(short * 0.13)
    local title = VerticalGroup:new{
        align = "left",
        TextWidget:new{ text = call.title, face = face(REGULAR, 0.04), fgcolor = WHITE },
        TextWidget:new{ text = call.name, face = face(BOLD, 0.08), fgcolor = WHITE, max_width = w - 2 * pad },
    }
    local title_h = title:getSize().h
    local by = y + pad + title_h + pad
    local buttons
    if call.ringing then
        local bw = math.floor((w - 2 * pad) / 2)
        buttons = HorizontalGroup:new{
            self:button("Decline", bw, btn_h, pad, by, "call/decline", false),
            self:button("Answer", bw, btn_h, pad + bw, by, "call/answer", true),
        }
    else
        buttons = HorizontalGroup:new{
            self:button("Hang up", w - 2 * pad, btn_h, pad, by, "call/decline", false),
        }
    end
    local h = pad + title_h + pad + btn_h + pad
    return FrameContainer:new{
        background = BLACK, bordersize = 0, margin = 0, padding = pad, padding_top = pad, width = w,
        VerticalGroup:new{ align = "left", title, VerticalSpan:new{ width = pad }, buttons },
    }, h
end

--- Message strip above the controls: sender, first line, Reply / ✕. Returns widget, height.
function RideScreen:buildMessage(msg, y)
    local w = self.dimen.w
    local short = math.min(w, self.dimen.h)
    local h = math.floor(short * 0.17)
    local pad = math.floor(short * 0.03)
    local bw = math.floor(short * 0.2)
    local n_btn = msg.can_reply and 2 or 1
    local text_w = w - n_btn * bw - 2 * pad
    local text = VerticalGroup:new{
        align = "left",
        TextWidget:new{ text = msg.from, face = face(BOLD, 0.038), max_width = text_w },
        TextBoxWidget:new{ text = msg.text, face = face(REGULAR, 0.04), width = text_w,
            height = h - math.floor(short * 0.07), height_overflow_show_ellipsis = true },
    }
    local x = w - n_btn * bw
    local row = HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = pad },
        LeftContainer:new{ dimen = Geom:new{ w = text_w + pad, h = h }, text } }
    if msg.can_reply then
        table.insert(row, self:button("Reply", bw, h, x, y, "message/reply", false))
        x = x + bw
    end
    table.insert(row, self:button("×", bw, h, x, y, "message/dismiss", true))
    return row, h
end

--- Bottom row: track text on the left, media buttons on the right.
function RideScreen:buildControls(media)
    local w, h, b = self.dimen.w, self.row_h, self.btn_w
    local icon = math.floor(b * 0.6)
    local buttons = HorizontalGroup:new{ align = "center" }
    local names = NavState.mediaButtons(media)
    for _, name in ipairs(names) do
        table.insert(buttons, CenterContainer:new{ dimen = Geom:new{ w = b, h = h }, self:icon(name, icon) })
    end

    local pad = math.floor(b * 0.25)
    local text_w = w - #names * b - 2 * pad
    return HorizontalGroup:new{
        align = "center",
        HorizontalSpan:new{ width = pad },
        LeftContainer:new{
            dimen = Geom:new{ w = text_w, h = h },
            TextBoxWidget:new{
                text = media and media.text or "",
                face = face(REGULAR, 0.038),
                width = text_w,
                height = h, height_adjust = true, height_overflow_show_ellipsis = true,
            },
        },
        HorizontalSpan:new{ width = pad },
        buttons,
    }
end

function RideScreen:buildStatus(model, h, y)
    local w = self.dimen.w
    local short = math.min(w, self.dimen.h)
    local col = VerticalGroup:new{
        align = "center",
        TextWidget:new{ text = model.title, face = face(BOLD, 0.09) },
        VerticalSpan:new{ width = math.floor(short * 0.02) },
        TextBoxWidget:new{ text = model.detail or "", face = face(REGULAR, 0.045),
            width = math.floor(w * 0.8), alignment = "center" },
    }
    if not model.places then
        return CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, col }
    end

    -- Saved places as big buttons, two per row: tap to start a cycling route in CoMaps.
    local pad = math.floor(short * 0.04)
    local gap = math.floor(short * 0.03)
    local bw = math.floor((w - 2 * pad - gap) / 2)
    local bh = math.floor(short * 0.15)
    local title_h = col:getSize().h
    local hint
    if not model.can_open_apps then
        hint = TextBoxWidget:new{ text = "To start routes from here, allow “opening apps” in RideLink.",
            face = face(REGULAR, 0.035), width = w - 2 * pad, alignment = "center" }
    end
    local rows = math.ceil(#model.places / 2)
    local grid_h = rows * bh + (rows - 1) * gap
    local total = title_h + pad + grid_h + (hint and (pad + hint:getSize().h) or 0)
    local top = y + math.max(0, math.floor((h - total) / 2))
    local grid = VerticalGroup:new{ align = "left" }
    local gy = top + title_h + pad
    for r = 1, rows do
        local row = HorizontalGroup:new{ align = "center" }
        for c = 1, 2 do
            local i = (r - 1) * 2 + c
            if model.places[i] then
                local x = pad + (c - 1) * (bw + gap)
                table.insert(row, self:button(model.places[i], bw, bh, x, gy, "route/" .. (i - 1), true))
                if c == 1 then table.insert(row, HorizontalSpan:new{ width = gap }) end
            end
        end
        table.insert(grid, row)
        if r < rows then table.insert(grid, VerticalSpan:new{ width = gap }) end
        gy = gy + bh + gap
    end
    local all = VerticalGroup:new{ align = "center", col, VerticalSpan:new{ width = pad }, grid }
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

function RideScreen:buildNav(model, h, compact)
    local w = self.dimen.w
    local landscape = w > h * 1.2
    local short = math.min(w, self.dimen.h)
    local pad = math.floor(short * 0.04)
    local line = self.line

    -- Info strip: three label/value cells.
    local strip_h = math.floor(short * 0.12)
    local cell_w = math.floor((w - 2 * line) / 3)
    local strip = HorizontalGroup:new{ align = "top" }
    for i, cell in ipairs(model.cells) do
        table.insert(strip, CenterContainer:new{
            dimen = Geom:new{ w = cell_w, h = strip_h },
            VerticalGroup:new{
                align = "center",
                TextWidget:new{ text = cell[1], face = face(REGULAR, 0.032) },
                TextWidget:new{ text = cell[2] ~= "" and cell[2] or "–", face = face(BOLD, 0.05),
                    max_width = cell_w - pad },
            },
        })
        if i < #model.cells then
            table.insert(strip, LineWidget:new{ dimen = Geom:new{ w = line, h = strip_h } })
        end
    end

    -- Main area: arrow, distance, instruction. Side by side in landscape or when a call takes space.
    local main_h = h - strip_h - 2 * line
    local side = landscape or compact
    local text_w = side and math.floor(w * 0.58) or (w - 2 * pad)
    local arrow = math.floor(side and math.min(w * 0.32, main_h * 0.8) or math.min(w * 0.5, main_h * 0.42))
    local big = compact and 0.15 or 0.22
    local dist = HorizontalGroup:new{
        align = "bottom",
        TextWidget:new{ text = model.dist_value, face = face(BOLD, big) },
        TextWidget:new{ text = " " .. model.dist_unit, face = face(BOLD, big * 0.4) },
    }
    local instruction = TextBoxWidget:new{
        text = model.instruction, face = face(BOLD, compact and 0.05 or 0.06), bold = true,
        width = text_w, alignment = side and "left" or "center",
        height = side and math.floor(main_h * 0.45) or nil, height_overflow_show_ellipsis = side or nil,
    }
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

    return VerticalGroup:new{
        align = "center",
        CenterContainer:new{ dimen = Geom:new{ w = w, h = main_h }, main },
        hline(w, line * 2),
        strip,
    }
end

function RideScreen:build(model)
    self.regions = {}
    local w, h, line = self.dimen.w, self.dimen.h, self.line
    local stack = VerticalGroup:new{ align = "left" }
    local y = 0

    self.model_for_header = model
    table.insert(stack, self:buildHeader(model.header or {}))
    table.insert(stack, hline(w, line))
    y = y + self.header_h + line

    local call_h = 0
    if model.call then
        local widget
        widget, call_h = self:buildCall(model.call, y)
        table.insert(stack, widget)
        y = y + call_h
    end

    local msg_h = 0
    local msg_widget
    if model.message then
        local msg_y = h - self.row_h - line - math.floor(math.min(w, h) * 0.17)
        msg_widget, msg_h = self:buildMessage(model.message, msg_y)
        msg_h = msg_h + line
    end

    local body_h = h - y - msg_h - self.row_h - line
    if model.mode == "nav" then
        table.insert(stack, self:buildNav(model, body_h, model.call ~= nil))
    else
        table.insert(stack, self:buildStatus(model, body_h, y))
    end

    if msg_widget then
        table.insert(stack, hline(w, line))
        table.insert(stack, msg_widget)
    end
    table.insert(stack, hline(w, line))
    table.insert(stack, self:buildControls(model.media))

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
    UIManager:unschedule(self.poll_task)
    if Screen:getRotationMode() ~= self.orig_rotation then Screen:setRotationMode(self.orig_rotation) end
    UIManager:allowStandby()
    PluginShare.pause_auto_suspend = self.prev_pause_auto_suspend
    if self.on_close then self.on_close() end
    UIManager:setDirty(nil, "full")
end

return RideScreen
