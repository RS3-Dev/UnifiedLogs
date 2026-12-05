-- Preload hovered tabs or sidebar entries after a short delay, cancelling if the mouse leaves
local FrameBudget = require("Resources/Lib/frame_budget")

local HoverPrefetch = {}
HoverPrefetch.__index = HoverPrefetch

local nextID = 0
local DEFAULT_DELAY_TICKS = 6
local DEFAULT_WARM_BATCH = 12

function HoverPrefetch.new(options)
    options = options or {}
    nextID = nextID + 1
    return setmetatable({
        delayTicks = math.max(1, math.floor(tonumber(options.delayTicks) or DEFAULT_DELAY_TICKS)),
        cancelOnLeave = options.cancelOnLeave ~= false,
        isAllowed = options.isAllowed,
        start = options.start,
        event = "unifiedlogs_hover_prefetch_" .. tostring(nextID),
        pendingKey = nil,
        pendingPayload = nil,
        activeKey = nil,
        activeJob = nil,
        ticks = 0,
        waiting = false,
    }, HoverPrefetch)
end

function HoverPrefetch:_StopTimer()
    if self.waiting then
        self.waiting = false
        Event.Logic.Unsubscribe(self.event)
    end
    self.pendingKey = nil
    self.pendingPayload = nil
    self.ticks = 0
end

function HoverPrefetch:_StopJob()
    if self.activeJob ~= nil and self.activeJob.Stop ~= nil then
        self.activeJob:Stop()
    end
    self.activeJob = nil
    self.activeKey = nil
end

-- Start a short countdown when the mouse hovers an item before preloading it
function HoverPrefetch:Hover(key, payload)
    if key == nil then
        self:Leave()
        return
    end
    if key == self.pendingKey or key == self.activeKey then return end
    self:_StopTimer()
    self:_StopJob()
    if type(self.start) ~= "function" then return end
    if Event == nil or Event.Logic == nil or Event.Logic.Subscribe == nil then return end
    self.pendingKey = key
    self.pendingPayload = payload
    self.ticks = 0
    self.waiting = true
    Event.Logic.Unsubscribe(self.event)
    Event.Logic.Subscribe(self.event, function()
        if not self.waiting then return end
        if self.isAllowed ~= nil and not self.isAllowed(self.pendingKey, self.pendingPayload) then
            return
        end
        self.ticks = self.ticks + 1
        if self.ticks < self.delayTicks then return end
        local targetKey, targetPayload = self.pendingKey, self.pendingPayload
        self:_StopTimer()
        local job = self.start(targetKey, targetPayload)
        if job ~= nil then
            self.activeKey = targetKey
            self.activeJob = job
        end
    end)
end

function HoverPrefetch:Leave(key)
    if key == nil or key == self.pendingKey then
        self:_StopTimer()
    end
    if self.cancelOnLeave and (key == nil or key == self.activeKey) then
        self:_StopJob()
    end
end

function HoverPrefetch:Cancel()
    self:_StopTimer()
    self:_StopJob()
end

function HoverPrefetch:Destroy()
    self:Cancel()
end

-- Process a list of preload items in small batches across game ticks
function HoverPrefetch.WarmList(items, stepFn, options)
    options = options or {}
    if type(items) ~= "table" or #items == 0 or type(stepFn) ~= "function" then return nil end
    if Event == nil or Event.Logic == nil or Event.Logic.Subscribe == nil then return nil end
    nextID = nextID + 1
    local event = "unifiedlogs_prefetch_warm_" .. tostring(nextID)
    local batchSize = math.max(1, math.floor(tonumber(options.batchSize) or DEFAULT_WARM_BATCH))
    local cursor = 1
    local total = #items
    local job = { running = true, event = event }
    function job:Stop()
        if not self.running then return end
        self.running = false
        FrameBudget.Release(self)
        Event.Logic.Unsubscribe(event)
    end
    FrameBudget.Acquire(job)
    Event.Logic.Subscribe(event, function()
        if not job.running then return end
        if options.isAllowed ~= nil and not options.isAllowed() then return end
        local budget = FrameBudget.Scale(batchSize, 4)
        if budget == 0 then return end
        local last = math.min(total, cursor + budget - 1)
        while cursor <= last do
            stepFn(items[cursor], cursor)
            cursor = cursor + 1
        end
        if cursor > total then
            job:Stop()
            if options.onComplete ~= nil then options.onComplete() end
        end
    end)
    return job
end

-- Preload collection progress and item icons for a hovered group
function HoverPrefetch.WarmEntries(groups, options)
    options = options or {}
    local progress, cache = options.progress, options.objectCache or {}
    local resolved = progress ~= nil and progress.resolved or nil
    local readValue = options.readValue or (progress and function(ref) return progress:ReadValueNow(ref) end)
    local resolveObject = options.resolveObject
    local work, seenVars = {}, {}
    for _, ref in ipairs(options.extraVars or {}) do
        if (type(ref) == "string" and ref ~= "" or type(ref) == "number")
            and (resolved == nil or not resolved[ref]) and not seenVars[ref] then
            seenVars[ref] = true
            work[#work + 1] = { ref = ref }
        end
    end
    for _, group in ipairs(groups or {}) do
        for index, entry in ipairs(type(group.entries) == "table" and group.entries or {}) do
            local needsVar = readValue ~= nil and entry.v ~= nil and (resolved == nil or not resolved[entry.v])
            local needsStored = readValue ~= nil and entry.storedVariable ~= nil
                and (resolved == nil or not resolved[entry.storedVariable])
            local needsObj = resolveObject ~= nil and cache[entry] == nil
            if needsVar or needsStored or needsObj then
                work[#work + 1] = { groupName = group.name, entry = entry, index = index }
            end
        end
    end
    if #work == 0 then return nil end
    return HoverPrefetch.WarmList(work, function(item)
        if item.ref ~= nil then
            if readValue ~= nil and (resolved == nil or not resolved[item.ref]) then readValue(item.ref) end
            return
        end
        local entry = item.entry
        if readValue ~= nil then
            if entry.v ~= nil and (resolved == nil or not resolved[entry.v]) then readValue(entry.v) end
            if entry.storedVariable ~= nil and (resolved == nil or not resolved[entry.storedVariable]) then
                readValue(entry.storedVariable)
            end
        end
        if resolveObject ~= nil and cache[entry] == nil then
            cache[entry] = resolveObject(item.groupName, entry, item.index)
        end
    end, { batchSize = options.batchSize or DEFAULT_WARM_BATCH, isAllowed = options.isAllowed })
end

return HoverPrefetch
