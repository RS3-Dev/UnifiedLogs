-- Read, cache, and passively track variables via Event.VarTransmit
local GameData = require("Resources/Lib/game_data")
local ClientConfig = require("Resources/Shared/client_config")
local FrameBudget = require("Resources/Lib/frame_budget")

local Progress = {}
Progress.__index = Progress

local EVENT = "unifiedlogs_account_progress"
local TRANSMIT_EVENT = "unifiedlogs_account_var_transmit"
local NOTIFY_EVENT = "unifiedlogs_account_progress_notify"
local BATCH_SIZE = 32
local VIEWPORT_BATCH_SIZE = 16

function Progress.new(onComplete)
    return setmetatable({
        onComplete = onComplete,
        values = {},
        resolved = {},
        requested = {},
        queued = {},
        queue = {},
        queueIndex = 1,
        running = false,
        batchChanged = false,
        listening = false,
        notifyScheduled = false,
        varbitsByBase = {},
    }, Progress)
end

function Progress:_RecordBaseVar(reference)
    local baseID = GameData.BaseVarID(reference)
    if baseID == nil then return end
    local dependents = self.varbitsByBase[baseID]
    if dependents == nil then
        dependents = {}
        self.varbitsByBase[baseID] = dependents
    end
    dependents[reference] = true
end

function Progress:_ScheduleLiveNotify()
    if self.notifyScheduled or type(self.onComplete) ~= "function" then return end
    if Event == nil or Event.Logic == nil or Event.Logic.Subscribe == nil then return end
    self.notifyScheduled = true
    Event.Logic.Unsubscribe(NOTIFY_EVENT)
    Event.Logic.Subscribe(NOTIFY_EVENT, function()
        if self.isVisible and not self.isVisible() then return end
        Event.Logic.Unsubscribe(NOTIFY_EVENT)
        self.notifyScheduled = false
        if type(self.onComplete) == "function" then self.onComplete() end
    end)
end

-- Passively capture VarPlayer / VarBit / VarClient transmissions from the server.
function Progress:StartListening()
    if self.listening then return true end
    if Event == nil or Event.VarTransmit == nil or Event.VarTransmit.Subscribe == nil then
        return false
    end
    self.listening = true
    Event.VarTransmit.Unsubscribe(TRANSMIT_EVENT)
    Event.VarTransmit.Subscribe(TRANSMIT_EVENT, function(event)
        if event == nil or event.var == nil then return end
        local varObj = event.var
        local newValue = event.newValue
        local configName = ClientConfig.Read(varObj, "configName")
        local varID = tonumber(ClientConfig.Read(varObj, "id"))
        local notify = false
        local function apply(key)
            if key == nil or key == "" then return end
            local wasResolved = self.resolved[key] == true
            local previous = self.values[key]
            self.values[key] = newValue
            self.resolved[key] = true
            self.queued[key] = nil
            if self.requested[key] and (not wasResolved or previous ~= newValue) then
                notify = true
            end
        end
        if type(configName) == "string" and configName ~= "" then apply(configName) end
        if varID ~= nil then
            apply(varID)
            local dependents = self.varbitsByBase[varID]
            if dependents ~= nil then
                for ref in pairs(dependents) do
                    if self.requested[ref] then
                        self:_Request(ref, true)
                    else
                        self.resolved[ref] = nil
                    end
                end
            end
        end
        if notify then self:_ScheduleLiveNotify() end
    end)
    return true
end

function Progress:StopListening()
    if self.listening and Event ~= nil and Event.VarTransmit ~= nil and Event.VarTransmit.Unsubscribe ~= nil then
        Event.VarTransmit.Unsubscribe(TRANSMIT_EVENT)
    end
    self.listening = false
    if self.notifyScheduled and Event ~= nil and Event.Logic ~= nil and Event.Logic.Unsubscribe ~= nil then
        Event.Logic.Unsubscribe(NOTIFY_EVENT)
    end
    self.notifyScheduled = false
end

function Progress:ClearCache()
    self.values = {}
    self.resolved = {}
    self.varbitsByBase = {}
    if self.notifyScheduled and Event ~= nil and Event.Logic ~= nil and Event.Logic.Unsubscribe ~= nil then
        Event.Logic.Unsubscribe(NOTIFY_EVENT)
    end
    self.notifyScheduled = false
end

-- Start account progress tracking
function Progress:_Start()
    if self.running or self.queueIndex > #self.queue then return false end
    self.running = true
    FrameBudget.Acquire(self)
    Event.Logic.Unsubscribe(EVENT)
    Event.Logic.Subscribe(EVENT, function()
        if self.viewport and self.isVisible and not self.isVisible() then return end
        local baseBudget = self.viewport and VIEWPORT_BATCH_SIZE or BATCH_SIZE
        local budget = FrameBudget.Scale(baseBudget, 4)
        if budget == 0 then return end
        local last = math.min(#self.queue, self.queueIndex + budget - 1)
        while self.queueIndex <= last do
            local reference = self.queue[self.queueIndex]
            if self.queued[reference] then
                local wasResolved = self.resolved[reference] == true
                local previous = self.values[reference]
                local value = GameData.TrackingValue(reference)
                self.values[reference] = value
                self.resolved[reference] = true
                self.queued[reference] = nil
                self:_RecordBaseVar(reference)
                if not wasResolved or previous ~= value then
                    self.batchChanged = true
                end
            end
            self.queueIndex = self.queueIndex + 1
        end
        if self.queueIndex <= #self.queue then return end

        self.queue = {}
        self.queueIndex = 1
        self.running = false
        FrameBudget.Release(self)
        local changed = self.batchChanged
        self.batchChanged = false
        Event.Logic.Unsubscribe(EVENT)
        if changed and type(self.onComplete) == "function" then self.onComplete() end
    end)
    return true
end

-- Request current account progress
function Progress:_Request(reference, refresh)
    if type(reference) ~= "string" and type(reference) ~= "number" then return false end
    if reference == "" then return false end
    self.requested[reference] = true
    if self.queued[reference] or (not refresh and self.resolved[reference]) then return false end
    self.queue[#self.queue + 1] = reference
    self.queued[reference] = true
    self:_Start()
    return true
end

-- Read the current progress value
function Progress:GetValue(reference)
    self:_Request(reference, false)
    return self.values[reference]
end

-- A bounded viewport worker can resolve a value without queuing another pass.
function Progress:ReadValueNow(reference)
    if type(reference) ~= "string" and type(reference) ~= "number" then return nil end
    if reference == "" then return nil end
    self.requested[reference] = true
    if not self.resolved[reference] then
        self.values[reference] = GameData.TrackingValue(reference)
        self.resolved[reference], self.queued[reference] = true, nil
        self:_RecordBaseVar(reference)
    end
    return self.values[reference]
end

function Progress:PeekValue(reference) return self.values[reference] end

function Progress:IsCollected(entry, value)
    if value == nil then value = self:GetValue(entry.v) end
    local minimum = tonumber(entry.min) or 1
    if value == true then return minimum <= 1 end
    return type(value) == "number" and value >= minimum
end

-- Refresh variables requested by the mounted feature
function Progress:BeginScope()
    Event.Logic.Unsubscribe(EVENT)
    if self.notifyScheduled then
        Event.Logic.Unsubscribe(NOTIFY_EVENT)
        self.notifyScheduled = false
    end
    self.running = false
    FrameBudget.Release(self)
    self.batchChanged = false
    self.requested = {}
    self.queue = {}
    self.queueIndex = 1
    self.queued = {}
    self.viewport = false
end

function Progress:Refresh(force)
    local added = false
    local pollCached = force == true or not self.listening
    for reference in pairs(self.requested) do
        if self:_Request(reference, pollCached) then added = true end
    end
    return added
end

-- Stop progress
function Progress:Shutdown()
    self:StopListening()
    Event.Logic.Unsubscribe(EVENT)
    self.running = false
    FrameBudget.Release(self)
    self.batchChanged = false
    self.queue = {}
    self.queueIndex = 1
    self.queued = {}
end

return Progress
