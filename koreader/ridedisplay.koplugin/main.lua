--[[--
Velin: shows CoMaps turn-by-turn directions from the phone
(via the Velin companion app) as a distraction-free e-ink screen.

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
local ConfirmBox = require("ui/widget/confirmbox")
local ButtonDialog = require("ui/widget/buttondialog")
local NavState = require("navstate")
local RideScreen = require("ridescreen")
local Updater = require("rideupdater")
local VERSION = require("rideversion")
local _ = require("gettext")

local DEFAULT_PORT = 8765

local RideDisplay = WidgetContainer:extend{
    name = "ridedisplay",
    is_doc_only = false,
}

function RideDisplay:init()
    -- If the last run ended in night mode without putting the screen back (a crash or a kill),
    -- put it back now, so the reader does not stay inverted.
    UIManager:scheduleIn(2, function() self:recoverNight() end)
    Dispatcher:registerAction("ridedisplay_start", {
        category = "none", event = "StartRideDisplay", title = _("Start Velin Ride"), general = true,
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

--- Every request carries the pairing code shown in Velin.
function RideDisplay:headers()
    return { ["X-RideLink-Code"] = G_reader_settings:readSetting("ridedisplay_code") or "" }
end

--- Log an operation that took long, so a freeze can be traced to what held the screen (see "polling had stopped").
function RideDisplay.slow(what, t0, limit)
    local took = socket.gettime() - t0
    if took > (limit or 1.5) then
        require("logger").warn(string.format("RideDisplay: %s took %.1f s", what, took))
    end
end

--- Command to the phone, e.g. "media/toggle", "call/answer", "message/reply".
function RideDisplay:command(path)
    local url = self:url("/" .. path)
    if not url then return false end
    local t0 = socket.gettime()
    socketutil:set_timeout(1, 1.5)
    local code = socket.skip(1, http.request{ url = url, method = "POST", headers = self:headers(), sink = ltn12.sink.null() })
    socketutil:reset_timeout()
    RideDisplay.slow("command " .. path, t0)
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
            -- Written to disk at once, so it survives the reader being killed.
            G_reader_settings:saveSetting("ridedisplay_before_night", self.before_night)
            G_reader_settings:flush()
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

--- Undo night mode left over from a run that ended without restoring the screen.
function RideDisplay:recoverNight()
    if self.screen or self.before_night then return end
    local saved = G_reader_settings:readSetting("ridedisplay_before_night")
    if not saved then return end
    logger.warn("RideDisplay: the last run ended in night mode; putting the screen back")
    self.before_night = saved
    self:restoreDay()
end

function RideDisplay:restoreDay()
    local before = self.before_night
    if not before then return end
    self.before_night = nil
    G_reader_settings:delSetting("ridedisplay_before_night")
    G_reader_settings:flush()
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
    -- With "Street map" on, the phone also sends the streets around (only to readers that ask).
    local query = {}
    if NavState.streetLevel(G_reader_settings) ~= "off" then query[#query + 1] = "map=1" end
    if self.last_seq then query[#query + 1] = string.format("since=%.0f", self.last_seq) end
    local url = self:url(#query > 0 and ("/state?" .. table.concat(query, "&")) or nil)
    if not url then return nil, _("Phone address unknown. Join the phone's hotspot or set the address.") end
    local sink = {}
    local t0 = socket.gettime()
    socketutil:set_timeout(1, 1.5)
    local code, headers, status = socket.skip(1, http.request{ url = url, headers = self:headers(), sink = ltn12.sink.table(sink) })
    socketutil:reset_timeout()
    RideDisplay.slow("state request (" .. #table.concat(sink) .. " bytes)", t0)
    if headers == nil then
        logger.dbg("RideDisplay: no response from", url, status or code)
        return nil, _("Can't reach Velin at ") .. url
    end
    if code == 401 then
        return nil, _("Enter the pairing code from Velin: menu, Velin Ride Navigation, Pairing code.")
    end
    if code ~= 200 then
        return nil, _("Velin answered ") .. tostring(code)
    end
    local ok, state = pcall(JSON.decode, table.concat(sink))
    if not ok or type(state) ~= "table" then
        return nil, _("Velin sent data this plugin can't read")
    end
    -- "Nothing new since the state we have": keep it (an old phone app never says so).
    if state.same and self.last_state and state.seq == self.last_seq then
        return self.last_state
    end
    self.last_seq, self.last_state = state.seq, state
    return state
end

--- This reader's own address on the current network (no packet is sent), or nil.
function RideDisplay:localAddress()
    local ok, ip = pcall(function()
        local s = socket.udp()
        s:setpeername("192.0.2.1", 9) -- only picks the route
        local addr = s:getsockname()
        s:close()
        return addr
    end)
    if ok and ip and ip ~= "0.0.0.0" then return ip end
    return nil
end

--- Which of these addresses accept a connection on Velin's port? Tries them all at once.
function RideDisplay:openPorts(ips, wait)
    local port = G_reader_settings:readSetting("ridedisplay_port") or DEFAULT_PORT
    local socks, byswitch = {}, {}
    for _, ip in ipairs(ips) do
        local s = socket.tcp()
        s:settimeout(0)
        s:connect(ip, port)
        socks[#socks + 1] = s
        byswitch[s] = ip
    end
    local _r, writable = socket.select(nil, socks, wait)
    local open = {}
    for _, s in ipairs(writable or {}) do
        -- A refused connection is "writable" too, but has no peer.
        if s:getpeername() then open[#open + 1] = byswitch[s] end
    end
    for _, s in ipairs(socks) do s:close() end
    return open
end

--- Is it Velin at this address? (It answers /state with data, or asks for the pairing code.)
function RideDisplay:isRideLink(ip)
    local port = G_reader_settings:readSetting("ridedisplay_port") or DEFAULT_PORT
    local sink = {}
    socketutil:set_timeout(1, 2)
    local code = socket.skip(1, http.request{ url = string.format("http://%s:%d/state", ip, port),
        headers = self:headers(), sink = ltn12.sink.table(sink) })
    socketutil:reset_timeout()
    if code == 401 then return true end
    if code ~= 200 then return false end
    local ok, state = pcall(JSON.decode, table.concat(sink))
    return ok and type(state) == "table" and state.v ~= nil
end

--- Look for Velin on the network this reader is on, and offer to use the address found.
-- Only the reader's own /24 network is asked, one port; nothing is sent to the internet.
function RideDisplay:findPhone(touchmenu_instance)
    if not NetworkMgr:isConnected() then
        UIManager:show(InfoMessage:new{ text = _("Connect the reader to Wi-Fi first."), timeout = 4 })
        return
    end
    local mine = self:localAddress()
    local batches = mine and NavState.scanBatches(mine, 32)
    if not batches then
        UIManager:show(InfoMessage:new{ text = _("Can't tell which network this is. Set the phone address by hand."), timeout = 5 })
        return
    end
    local stopped, finished = false, false
    local msg
    msg = InfoMessage:new{
        text = _("Looking for Velin…\nChecking this Wi-Fi, port 8765.\nTap to cancel."),
        dismissable = true,
        close_callback = function() if not finished then stopped = true end end,
    }
    UIManager:show(msg)
    self:closeScan()
    self.scan_ui = { widgets = { msg }, stop = function() stopped = true end }
    local open, i = {}, 0
    local step
    step = function()
        if stopped then return end
        i = i + 1
        if i <= #batches then
            for _, ip in ipairs(self:openPorts(batches[i], 0.4)) do open[#open + 1] = ip end
            UIManager:scheduleIn(0, step)
            return
        end
        finished = true
        UIManager:close(msg)
        self.scan_ui = nil
        local found = {}
        for _, ip in ipairs(open) do
            if self:isRideLink(ip) then found[#found + 1] = ip end
        end
        self:scanResult(found, touchmenu_instance)
    end
    UIManager:scheduleIn(0.3, step)
end

function RideDisplay:useHost(ip, touchmenu_instance)
    G_reader_settings:saveSetting("ridedisplay_host", ip)
    self.last_seq, self.last_state = nil, nil
    if touchmenu_instance then touchmenu_instance:updateItems() end
    UIManager:show(InfoMessage:new{ text = _("Using the phone at ") .. ip, timeout = 3 })
    if self.screen then UIManager:scheduleIn(0.5, function() if self.screen then self.screen:poll() end end) end
end

--- The phone answered while a search dialog was still up: it has no use any more, close it.
function RideDisplay:closeScan()
    local ui = self.scan_ui
    if not ui then return end
    self.scan_ui = nil
    if ui.stop then ui.stop() end
    for _, widget in ipairs(ui.widgets or {}) do UIManager:close(widget) end
end

function RideDisplay:scanResult(found, touchmenu_instance)
    if #found == 1 then
        local confirm
        confirm = ConfirmBox:new{
            text = _("Found Velin\n") .. found[1] .. _(" answers.\nUse it as the phone address?\nYour pairing code stays as it is."),
            ok_text = _("Use it"), cancel_text = _("Not now"),
            ok_callback = function() self:useHost(found[1], touchmenu_instance) end,
        }
        self.scan_ui = { widgets = { confirm } }
        UIManager:show(confirm)
        return
    end
    local dialog
    local buttons = {}
    for _, ip in ipairs(found) do
        buttons[#buttons + 1] = {{ text = ip, callback = function()
            UIManager:close(dialog)
            self:useHost(ip, touchmenu_instance)
        end }}
    end
    buttons[#buttons + 1] = {
        { text = _("Try again"), callback = function() UIManager:close(dialog); self:findPhone(touchmenu_instance) end },
        { text = _("Enter by hand"), callback = function() UIManager:close(dialog); self:editHost(touchmenu_instance) end },
    }
    buttons[#buttons + 1] = {{ text = _("Close"), callback = function() UIManager:close(dialog) end }}
    dialog = ButtonDialog:new{
        title = #found == 0 and _("No Velin found.\nIs Velin on, and is the phone on this Wi-Fi?")
            or (tostring(#found) .. _(" phones answer.\nTap the one that is yours:")),
        buttons = buttons,
    }
    self.scan_ui = { widgets = { dialog } }
    UIManager:show(dialog)
end

--- What the reader has left: { avail_mb, swap_used_pct, own_mb } from /proc, or nil (not Linux).
function RideDisplay.memory()
    local f = io.open("/proc/meminfo", "r")
    if not f then return nil end
    local m = {}
    for line in f:lines() do
        local k, v = line:match("^(%w+):%s+(%d+)")
        if k then m[k] = tonumber(v) end
    end
    f:close()
    local own
    local g = io.open("/proc/self/status", "r")
    if g then
        own = tonumber((g:read("*a") or ""):match("VmRSS:%s+(%d+)"))
        g:close()
    end
    local swap = m.SwapTotal and m.SwapTotal > 0 and math.floor((m.SwapTotal - (m.SwapFree or 0)) / m.SwapTotal * 100) or 0
    return { avail_mb = math.floor((m.MemAvailable or m.MemFree or 0) / 1024), swap_pct = swap, own_mb = own and math.floor(own / 1024) or 0 }
end

--- On a Kindle that still runs Amazon's own system next to KOReader the memory runs out and the screen freezes
-- (swap full, nothing answers). Say so once, with what to do.
function RideDisplay:warnLowMemory()
    local mem = RideDisplay.memory()
    if not mem then return end
    logger.info(string.format("RideDisplay: memory %d MB available, swap %d%% used, this reader %d MB", mem.avail_mb, mem.swap_pct, mem.own_mb))
    if self.memory_warned or not Device:isKindle() then return end
    if mem.swap_pct >= 70 or mem.avail_mb < 40 then
        self.memory_warned = true
        UIManager:show(InfoMessage:new{ timeout = 12, text = _("Memory is nearly full, the screen may freeze.\nStart KOReader from KUAL with “Start KOReader (no framework)”: it frees about 170 MB.") })
    end
end

function RideDisplay:onStartRideDisplay()
    NetworkMgr:runWhenConnected(function()
        if self.screen then return end
        self:warnLowMemory()
        self.screen = RideScreen:new{
            fetch = function() return self:fetch() end,
            command = function(name) return self:command(name) end,
            set_night = function(dark) self:setNight(dark) end,
            image_file = function(path) return self:imageFile(path) end,
            icons_dir = self.path .. "/icons",
            memory = RideDisplay.memory,
            interval = G_reader_settings:readSetting("ridedisplay_interval") or 2,
            update_version = function()
                local info = self:knownUpdate()
                return info and info.version or nil
            end,
            on_update = function() self:updateFlow() end,
            on_scan = function() self:findPhone() end,
            on_connected = function() self:closeScan() end,
            on_close = function()
                self.screen = nil
                self:restoreDay()
            end,
        }
        UIManager:show(self.screen, "full")
        -- Once a day, a few seconds after opening and only when not navigating, look for a new version.
        UIManager:scheduleIn(8, function()
            if self.screen and not self:riding() and G_reader_settings:nilOrTrue("ridedisplay_update_check") then
                pcall(self.checkUpdate, self, false)
            end
        end)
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
        description = _("The six digits shown in Velin on the phone."),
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

-- ---------------------------------------------------------------- updates from GitHub

local CERT_FILES = {
    "/etc/ssl/certs/ca-certificates.crt", "/etc/ssl/certs/ca-bundle.crt", "/etc/ssl/cert.pem",
    "/etc/pki/tls/certs/ca-bundle.crt",
}

--- The certificate bundle used to check GitHub's identity, or nil.
function RideDisplay:certFile()
    local dir = lfs.currentdir()
    local list = { dir .. "/data/ca-bundle.crt", dir .. "/ssl/certs/ca-bundle.crt", dir .. "/ca-bundle.crt" }
    for _i, path in ipairs(CERT_FILES) do list[#list + 1] = path end
    for _i, path in ipairs(list) do
        if lfs.attributes(path, "mode") == "file" then return path end
    end
end

local function githubHost(url)
    local host = url:match("^https://([^/:]+)")
    return host and (host == "github.com" or host:match("%.github%.com$") or host:match("%.githubusercontent%.com$")
        or host == "githubusercontent.com" or host == "api.github.com") and true or false
end

--- GET over HTTPS with the certificate checked, following GitHub's redirects by hand.
-- Returns the body, or nil and a short reason.
function RideDisplay:get(url, max_bytes)
    local cert = self:certFile()
    if not cert then return nil, _("no certificates to check GitHub with") end
    local https = require("ssl.https")
    for _hop = 1, 5 do
        if not githubHost(url) then return nil, _("unexpected address") end
        local sink = {}
        socketutil:set_timeout(5, 30)
        local ok, code, headers = pcall(function()
            return socket.skip(1, https.request{ url = url, sink = ltn12.sink.table(sink), redirect = false,
                headers = { ["User-Agent"] = "RideDisplay/" .. VERSION },
                verify = "peer", cafile = cert })
        end)
        socketutil:reset_timeout()
        if not ok or headers == nil then
            logger.warn("RideDisplay: update request failed", url, ok and code or headers)
            return nil, _("no connection")
        end
        if code == 301 or code == 302 or code == 303 or code == 307 or code == 308 then
            url = headers.location or ""
        elseif code == 200 then
            local body = table.concat(sink)
            if #body > max_bytes then return nil, _("file too large") end
            return body
        else
            return nil, _("GitHub answered ") .. tostring(code)
        end
    end
    return nil, _("too many redirects")
end

--- Look for a newer release, at most once a day unless `force`. Returns the update's
-- info table, nil when there is none, or nil and a reason when the look failed.
function RideDisplay:checkUpdate(force)
    local last = G_reader_settings:readSetting("ridedisplay_update_checked")
    if not force and not Updater.due(last, os.time()) then
        return G_reader_settings:readSetting("ridedisplay_update")
    end
    if not NetworkMgr:isConnected() then return nil, _("no connection") end
    local body, err = self:get(Updater.API_URL, 256 * 1024)
    if not body then
        -- Try again in an hour, not at every start (the phone's hotspot often has no internet).
        G_reader_settings:saveSetting("ridedisplay_update_checked", os.time() - Updater.CHECK_EVERY + Updater.RETRY_AFTER)
        return nil, err
    end
    local ok, release = pcall(JSON.decode, body)
    local info = ok and Updater.pick(release) or nil
    if info and not Updater.newer(info.version, VERSION) then info = nil end
    G_reader_settings:saveSetting("ridedisplay_update_checked", os.time())
    G_reader_settings:saveSetting("ridedisplay_update", info)
    return info
end

--- The newest version known to be available, without asking the internet.
function RideDisplay:knownUpdate()
    local info = G_reader_settings:readSetting("ridedisplay_update")
    if info and Updater.newer(info.version, VERSION) then return info end
end

function RideDisplay:riding()
    return self.screen and self.screen.model and self.screen.model.mode == "nav"
end

local function say(text, seconds)
    UIManager:show(InfoMessage:new{ text = text, timeout = seconds or 5 })
end

local function pluginParent(path) return (path:gsub("/[^/]+/?$", "")) end

--- Download, check and put in place. Returns true, or nil and a reason. The running version
-- is only touched at the very end, by two renames; the old one stays as ".prev" for Undo.
function RideDisplay:install(info)
    local ffiutil = require("ffi/util")
    local sha2 = require("ffi/sha2")
    -- The checksum routine must be right before anything is trusted to it.
    if sha2.sha256("abc") ~= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" then
        return nil, _("checksum routine unavailable")
    end
    local zip, err = self:get(info.zip_url, 3 * 1024 * 1024)
    if not zip then return nil, err end
    local sum_text, err2 = self:get(info.sha_url, 1024)
    if not sum_text then return nil, err2 end
    local want = Updater.checksum(sum_text)
    if not want then return nil, _("checksum file unreadable") end
    if sha2.sha256(zip) ~= want then return nil, _("the download does not match its checksum") end

    local cache = DataStorage:getDataDir() .. "/cache"
    lfs.mkdir(cache)
    local zip_file = cache .. "/ridedisplay_update.zip"
    local f = io.open(zip_file, "wb")
    if not f then return nil, _("can't write the download") end
    f:write(zip)
    f:close()

    local parent = pluginParent(self.path)
    local fresh = parent .. "/ridedisplay.koplugin.new"
    local prev = parent .. "/ridedisplay.koplugin.prev"
    if lfs.attributes(fresh, "mode") then ffiutil.purgeDir(fresh) end
    lfs.mkdir(fresh)

    local Archiver = require("ffi/archiver")
    local reader = Archiver.Reader:new()
    if not reader:open(zip_file) then return nil, _("can't open the download") end
    local count = 0
    for entry in reader:iterate() do
        local rel = Updater.safePath(entry.path)
        if rel and entry.mode == "file" then
            -- Make the folders on the way, then write the file.
            local so_far = fresh
            for part in rel:gmatch("([^/]+)/") do
                so_far = so_far .. "/" .. part
                lfs.mkdir(so_far)
            end
            if not reader:extractToPath(entry.index, fresh .. "/" .. rel) then
                reader:close()
                ffiutil.purgeDir(fresh)
                return nil, _("can't unpack the download")
            end
            count = count + 1
        end
    end
    reader:close()
    os.remove(zip_file)

    -- What came out must be a plugin of the version that was announced.
    local vf = io.open(fresh .. "/rideversion.lua", "r")
    local got = vf and vf:read("*a"):match('"(%d+%.%d+%.%d+)"')
    if vf then vf:close() end
    if count == 0 or got ~= info.version or lfs.attributes(fresh .. "/main.lua", "mode") ~= "file"
        or lfs.attributes(fresh .. "/_meta.lua", "mode") ~= "file" then
        ffiutil.purgeDir(fresh)
        return nil, _("the download is not the announced version")
    end

    if lfs.attributes(prev, "mode") then ffiutil.purgeDir(prev) end
    if not os.rename(self.path, prev) then
        ffiutil.purgeDir(fresh)
        return nil, _("can't replace the old version")
    end
    if not os.rename(fresh, self.path) then
        os.rename(prev, self.path) -- put the old one back
        return nil, _("can't put the new version in place")
    end
    G_reader_settings:saveSetting("ridedisplay_update", nil)
    return true
end

--- Asks to restart KOReader, which is what loads the new code.
function RideDisplay:askRestart(text)
    UIManager:show(ConfirmBox:new{
        text = text,
        ok_text = _("Restart now"),
        cancel_text = _("Later"),
        ok_callback = function() UIManager:restartKOReader() end,
    })
end

function RideDisplay:installUpdate(info)
    local msg = InfoMessage:new{ text = _("Updating…\nDownloading and checking the file") }
    UIManager:show(msg)
    UIManager:forceRePaint()
    UIManager:nextTick(function()
        local ok, done, err = pcall(self.install, self, info)
        UIManager:close(msg)
        if ok and done then
            self:askRestart(_("Updated to ") .. info.version .. _(".\nRestart KOReader to use it.\nIf something is wrong afterwards: Velin Ride Navigation, Undo last update."))
        else
            logger.warn("RideDisplay: update failed", ok and err or done)
            say(_("Update failed: ") .. tostring(ok and err or done) .. _("\nYour version is unchanged."), 8)
        end
    end)
end

--- The "Update" entry (menu, or the hint on the ready screen): look, ask, install.
function RideDisplay:updateFlow()
    if self:riding() then
        say(_("Not while navigating. Update when you have stopped."))
        return
    end
    NetworkMgr:runWhenConnected(function()
        local info = self:knownUpdate()
        if not info then
            local fresh, err = self:checkUpdate(true)
            if not fresh and err then say(_("Can't look for updates: ") .. err); return end
            info = fresh
        end
        if not info then
            say(_("You have the latest version: ") .. VERSION)
            return
        end
        UIManager:show(ConfirmBox:new{
            text = Updater.question(info, VERSION),
            ok_text = _("Update now"),
            cancel_text = _("Later"),
            ok_callback = function() self:installUpdate(info) end,
        })
    end)
end

--- Back to the version before the last update.
function RideDisplay:undoUpdate()
    local ffiutil = require("ffi/util")
    local parent = pluginParent(self.path)
    local prev, spare = parent .. "/ridedisplay.koplugin.prev", parent .. "/ridedisplay.koplugin.spare"
    if lfs.attributes(prev, "mode") ~= "directory" then say(_("No earlier version kept.")); return end
    if lfs.attributes(spare, "mode") then ffiutil.purgeDir(spare) end
    if os.rename(self.path, spare) and os.rename(prev, self.path) then
        os.rename(spare, prev) -- the one we left is now the "earlier" one
        self:askRestart(_("Back to the earlier version.\nRestart KOReader to use it."))
    else
        if lfs.attributes(spare, "mode") and not lfs.attributes(self.path, "mode") then os.rename(spare, self.path) end
        say(_("Undo failed. Nothing was changed."))
    end
end

function RideDisplay:hasEarlierVersion()
    return lfs.attributes(pluginParent(self.path) .. "/ridedisplay.koplugin.prev", "mode") == "directory"
end

function RideDisplay:addToMainMenu(menu_items)
    menu_items.ridedisplay = {
        text = _("Velin Ride Navigation"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("Start Velin Ride"),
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
                text = _("Keep the reader awake while riding"),
                checked_func = function() return G_reader_settings:nilOrTrue("ridedisplay_keep_awake") end,
                callback = function() G_reader_settings:flipNilOrTrue("ridedisplay_keep_awake") end,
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
            {
                text = _("Find the phone"),
                keep_menu_open = true,
                callback = function(touchmenu_instance) self:findPhone(touchmenu_instance) end,
            },
            {
                text = _("Check for updates daily"),
                checked_func = function() return G_reader_settings:nilOrTrue("ridedisplay_update_check") end,
                callback = function() G_reader_settings:flipNilOrTrue("ridedisplay_update_check") end,
            },
            {
                text_func = function()
                    local info = self:knownUpdate()
                    return _("Update: ") .. (info and (info.version .. _(" available")) or VERSION)
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    self:updateFlow()
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            },
            {
                text = _("Undo last update"),
                enabled_func = function() return self:hasEarlierVersion() end,
                keep_menu_open = true,
                callback = function() self:undoUpdate() end,
            },
        },
    }
end

return RideDisplay
