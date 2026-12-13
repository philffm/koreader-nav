--[[--
Ride display: shows CoMaps turn-by-turn directions from the phone
(via the RideLink companion app) as a distraction-free e-ink screen.

@module koplugin.RideDisplay
--]]--

local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local JSON = require("json")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local http = require("socket.http")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")
local NavState = require("navstate")
local RideScreen = require("ridescreen")
local _ = require("gettext")

local DEFAULT_PORT = 8765

local RideDisplay = WidgetContainer:extend{
    name = "ridedisplay",
    is_doc_only = false,
}

function RideDisplay:init()
    Dispatcher:registerAction("ridedisplay_start", {
        category = "none", event = "StartRideDisplay", title = _("Start ride display"), general = true,
    })
    self.ui.menu:registerToMainMenu(self)
    self.auto_open_task = function() self:autoOpenCheck() end
end

function RideDisplay:onCloseWidget()
    UIManager:unschedule(self.auto_open_task)
end

--- The phone's address: the saved one, else the Wi-Fi default gateway
-- (on a phone hotspot, that's the phone).
function RideDisplay:host()
    local saved = G_reader_settings:readSetting("ridedisplay_host")
    if saved and saved ~= "" then return saved end
    local f = io.open("/proc/net/route")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return NavState.gatewayFromRoute(text)
end

function RideDisplay:url(path)
    local host = self:host()
    if not host then return nil end
    local port = G_reader_settings:readSetting("ridedisplay_port") or DEFAULT_PORT
    return string.format("http://%s:%d%s", host, port, path or "/state")
end

--- Every request carries the pairing code shown in RideLink.
function RideDisplay:headers()
    return { ["X-RideLink-Code"] = G_reader_settings:readSetting("ridedisplay_code") or "" }
end

--- Command to the phone, e.g. "media/toggle", "call/answer", "message/reply".
function RideDisplay:command(path)
    local url = self:url("/" .. path)
    if not url then return false end
    socketutil:set_timeout(1, 1.5)
    local code = socket.skip(1, http.request{ url = url, method = "POST", headers = self:headers(), sink = ltn12.sink.null() })
    socketutil:reset_timeout()
    logger.dbg("RideDisplay: command", path, "->", code)
    return code == 200
end

--- Night mode at sunset: inverted screen and frontlight on; back to how it was by day.
function RideDisplay:setNight(dark)
    if not G_reader_settings:nilOrTrue("ridedisplay_auto_night") then return end
    local powerd = Device:getPowerDevice()
    if dark then
        if self.before_night == nil then
            self.before_night = {
                night_mode = G_reader_settings:isTrue("night_mode"),
                light_on = Device:hasFrontlight() and powerd:isFrontlightOn(),
                intensity = Device:hasFrontlight() and powerd:frontlightIntensity() or nil,
            }
        end
        self.ui:handleEvent(Event:new("SetNightMode", true))
        if Device:hasFrontlight() then
            local level = math.max(self.before_night.intensity or 0, math.ceil(powerd.fl_max * 0.3))
            powerd:setIntensity(level)
            powerd:turnOnFrontlight()
        end
    else
        self:restoreDay()
    end
end

function RideDisplay:restoreDay()
    local before = self.before_night
    if not before then return end
    self.before_night = nil
    self.ui:handleEvent(Event:new("SetNightMode", before.night_mode))
    if Device:hasFrontlight() then
        local powerd = Device:getPowerDevice()
        if before.intensity then powerd:setIntensity(before.intensity) end
        if not before.light_on then powerd:turnOffFrontlight() end
    end
end

--- Auto open: when the reader joins Wi-Fi, look for a phone that's navigating
-- for a few minutes, and open the ride display when one is found.
function RideDisplay:onNetworkConnected()
    if not G_reader_settings:nilOrTrue("ridedisplay_auto_open") or self.screen then return end
    self.auto_open_until = os.time() + 10 * 60
    UIManager:unschedule(self.auto_open_task)
    UIManager:scheduleIn(3, self.auto_open_task)
end

function RideDisplay:onNetworkDisconnected()
    UIManager:unschedule(self.auto_open_task)
end

function RideDisplay:autoOpenCheck()
    if self.screen or os.time() > (self.auto_open_until or 0) or not NetworkMgr:isConnected() then return end
    local state = self:fetch()
    if state and state.status == "navigating" then
        logger.info("RideDisplay: phone is navigating, opening ride display")
        self:onStartRideDisplay()
        return
    end
    UIManager:scheduleIn(20, self.auto_open_task)
end

--- The phone's arrow picture as a local file; downloaded once per picture.
function RideDisplay:imageFile(path)
    local hash = path:match("h=(%w+)")
    if not hash then return nil end
    local file = DataStorage:getDataDir() .. "/cache/ridedisplay_turn_" .. hash .. ".png"
    if lfs.attributes(file, "mode") == "file" then return file end
    local url = self:url(path)
    if not url then return nil end
    lfs.mkdir(DataStorage:getDataDir() .. "/cache")
    local tmp = file .. ".part"
    local fh = io.open(tmp, "wb")
    if not fh then return nil end
    socketutil:set_timeout(1, 2)
    local code = socket.skip(1, http.request{ url = url, headers = self:headers(), sink = ltn12.sink.file(fh) })
    socketutil:reset_timeout()
    if code ~= 200 then
        os.remove(tmp)
        return nil
    end
    os.rename(tmp, file)
    -- Keep only the current picture.
    if self.last_image and self.last_image ~= file then os.remove(self.last_image) end
    self.last_image = file
    return file
end

--- One request to the phone. Returns state table, or nil and an error message.
function RideDisplay:fetch()
    local since = self.last_seq and string.format("/state?since=%.0f", self.last_seq) or nil
    local url = self:url(since)
    if not url then return nil, _("Phone address unknown. Join the phone's hotspot or set the address.") end
    local sink = {}
    socketutil:set_timeout(1, 1.5)
    local code, headers, status = socket.skip(1, http.request{ url = url, headers = self:headers(), sink = ltn12.sink.table(sink) })
    socketutil:reset_timeout()
    if headers == nil then
        logger.dbg("RideDisplay: no response from", url, status or code)
        return nil, _("Can't reach RideLink at ") .. url
    end
    if code == 401 then
        return nil, _("Enter the pairing code from RideLink: menu, Ride display, Pairing code.")
    end
    if code ~= 200 then
        return nil, _("RideLink answered ") .. tostring(code)
    end
    local ok, state = pcall(JSON.decode, table.concat(sink))
    if not ok or type(state) ~= "table" then
        return nil, _("RideLink sent data this plugin can't read")
    end
    -- "Nothing new since the state we have": keep it (an old phone app never says so).
    if state.same and self.last_state and state.seq == self.last_seq then
        return self.last_state
    end
    self.last_seq, self.last_state = state.seq, state
    return state
end

function RideDisplay:onStartRideDisplay()
    NetworkMgr:runWhenConnected(function()
        if self.screen then return end
        self.screen = RideScreen:new{
            fetch = function() return self:fetch() end,
            command = function(name) return self:command(name) end,
            set_night = function(dark) self:setNight(dark) end,
            image_file = function(path) return self:imageFile(path) end,
            icons_dir = self.path .. "/icons",
            interval = G_reader_settings:readSetting("ridedisplay_interval") or 2,
            on_close = function()
                self.screen = nil
                self:restoreDay()
            end,
        }
        UIManager:show(self.screen, "full")
    end)
    return true
end

function RideDisplay:editHost(touchmenu_instance)
    local dialog
    dialog = InputDialog:new{
        title = _("Phone address"),
        description = _("Leave empty to use the phone's hotspot automatically."),
        input = G_reader_settings:readSetting("ridedisplay_host") or "",
        input_hint = "192.168.43.1",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local value = dialog:getInputText():gsub("^%s+", ""):gsub("%s+$", "")
                G_reader_settings:saveSetting("ridedisplay_host", value ~= "" and value or nil)
                UIManager:close(dialog)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function RideDisplay:editCode(touchmenu_instance)
    local dialog
    dialog = InputDialog:new{
        title = _("Pairing code"),
        description = _("The six digits shown in RideLink on the phone."),
        input = G_reader_settings:readSetting("ridedisplay_code") or "",
        input_type = "string",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local value = dialog:getInputText():gsub("%D", "")
                G_reader_settings:saveSetting("ridedisplay_code", value ~= "" and value or nil)
                UIManager:close(dialog)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function RideDisplay:testConnection()
    NetworkMgr:runWhenConnected(function()
        local state, err = self:fetch()
        local text
        if state then
            local m = NavState.model(state)
            text = m.mode == "nav" and (_("Connected. Next: ") .. m.dist_value .. " " .. m.dist_unit)
                or (_("Connected. ") .. m.title .. ": " .. (m.detail or ""))
        else
            text = err
        end
        UIManager:show(InfoMessage:new{ text = text })
    end)
end

function RideDisplay:riderMenu()
    local items = {}
    for _i, choice in ipairs({ { "race", _("Race bike") }, { "folding", _("Folding bike") },
            { "cargo", _("Cargo bike") }, { "hand", _("Handbike") },
            { "none", _("No rider") } }) do
        table.insert(items, {
            text = choice[2],
            checked_func = function() return (G_reader_settings:readSetting("ridedisplay_rider") or "race") == choice[1] end,
            callback = function() G_reader_settings:saveSetting("ridedisplay_rider", choice[1]) end,
        })
    end
    return items
end

function RideDisplay:addToMainMenu(menu_items)
    menu_items.ridedisplay = {
        text = _("Ride display"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("Start ride display"),
                callback = function() self:onStartRideDisplay() end,
            },
            {
                text = _("Test connection"),
                keep_menu_open = true,
                callback = function() self:testConnection() end,
            },
            {
                text = _("Open automatically when the phone navigates"),
                checked_func = function() return G_reader_settings:nilOrTrue("ridedisplay_auto_open") end,
                callback = function() G_reader_settings:flipNilOrTrue("ridedisplay_auto_open") end,
            },
            {
                text = _("Night mode at sunset"),
                checked_func = function() return G_reader_settings:nilOrTrue("ridedisplay_auto_night") end,
                callback = function() G_reader_settings:flipNilOrTrue("ridedisplay_auto_night") end,
            },
            {
                text = _("Rider on the progress line"),
                sub_item_table = self:riderMenu(),
            },
            {
                text_func = function()
                    return _("Pairing code: ") .. (G_reader_settings:readSetting("ridedisplay_code") or _("not set"))
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance) self:editCode(touchmenu_instance) end,
            },
            {
                text_func = function()
                    local saved = G_reader_settings:readSetting("ridedisplay_host")
                    return _("Phone address: ") .. (saved or _("automatic"))
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance) self:editHost(touchmenu_instance) end,
            },
        },
    }
end

return RideDisplay
