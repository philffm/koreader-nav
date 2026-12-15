-- Screenshot helper for the README: opens the ride display, waits until it shows phone data
-- and nothing covers it (KOReader's own messages are closed), then saves a screenshot and quits.
-- Only active when RD_SHOT is set; tools/screenshots/make.sh installs and removes it.
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local Screen = require("device").screen
local logger = require("logger")

local Shots = WidgetContainer:extend{ name = "rdshots" }

local TIMEOUT = 40 -- seconds

-- The ride display: the window with the plugin's tap regions and a model from the phone.
local function rideIndex()
    for i, w in ipairs(UIManager._window_stack) do
        if w.widget.regions and w.widget.model and w.widget.poll_task then return i, w.widget end
    end
end

function Shots:init()
    local out = os.getenv("RD_SHOT")
    if not out or Shots.started then return end
    Shots.started = true
    self.out = out
    self.waited = 0
    self.steady = 0
    UIManager:scheduleIn(1, function() self.ui:handleEvent(Event:new("StartRideDisplay")) end)
    UIManager:scheduleIn(2, function() self:check() end)
end

function Shots:check()
    self.waited = self.waited + 0.5
    local index, ride = rideIndex()
    if index then
        -- Close everything on top of it: info messages, notifications, dialogs.
        local stack = UIManager._window_stack
        local closed = false
        for i = #stack, index + 1, -1 do
            logger.info("rdshots: closing", stack[i].widget.name or tostring(stack[i].widget))
            UIManager:close(stack[i].widget)
            closed = true
        end
        local loaded = ride.model and ride.model.title ~= "Connecting…" and not ride.model.error
        if closed or not loaded then
            self.steady = 0
        else
            self.steady = self.steady + 1
        end
        -- Two quiet checks in a row (1 s) after a poll: take a fully refreshed picture.
        -- A screen behind taps: RD_TAP lists the start of the tap regions to press, comma-separated, in order.
        local taps = {}
        for t in (os.getenv("RD_TAP") or ""):gmatch("[^,]+") do taps[#taps + 1] = t end
        self.tapped = self.tapped or 0
        if self.steady >= 2 and self.tapped < #taps then
            local tap = taps[self.tapped + 1]
            for _, r in ipairs(ride.regions) do
                if tostring(r.action):sub(1, #tap) == tap then
                    self.tapped, self.steady = self.tapped + 1, 0
                    ride:onTapControl(nil, { pos = { x = r.x + math.floor(r.w / 2), y = r.y + math.floor(r.h / 2) } })
                    break
                end
            end
        end
        if self.steady >= 2 and self.waited >= (tonumber(os.getenv("RD_WAIT")) or 0) then
            UIManager:setDirty(ride, "full")
            UIManager:scheduleIn(1.5, function()
                Screen:shot(self.out)
                UIManager:quit()
            end)
            return
        end
    end
    if self.waited >= TIMEOUT then
        logger.warn("rdshots: ride display not ready, giving up")
        UIManager:quit()
        return
    end
    UIManager:scheduleIn(0.5, function() self:check() end)
end

return Shots
