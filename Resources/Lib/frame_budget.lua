-- Slow down background work when game frames take longer than normal
local FrameBudget = {}

local EVENT_ID = "unifiedlogs_frame_budget"
local owners = {}
local ownerCount = 0
local lastFrameSecs = 0
local skipped = 0

local function onDraw(event)
    if event == nil then return end
    local dt = tonumber(event.timeDeltaSecs)
    if dt ~= nil and dt >= 0 then
        -- Smooth spikes slightly so a single slow frame still triggers backoff.
        lastFrameSecs = dt > lastFrameSecs and dt or (lastFrameSecs * 0.5 + dt * 0.5)
    end
end

-- Start watching frame times while a background task is active
function FrameBudget.Acquire(owner)
    if owner == nil or owners[owner] then return end
    owners[owner] = true
    ownerCount = ownerCount + 1
    if ownerCount == 1 and Event ~= nil and Event.Draw ~= nil and Event.Draw.Subscribe ~= nil then
        lastFrameSecs = 0
        skipped = 0
        Event.Draw.Subscribe(EVENT_ID, onDraw)
    end
end

-- Stop watching frame times once no background tasks remain
function FrameBudget.Release(owner)
    if owner == nil or not owners[owner] then return end
    owners[owner] = nil
    ownerCount = math.max(0, ownerCount - 1)
    if ownerCount == 0 then
        lastFrameSecs = 0
        skipped = 0
        if Event ~= nil and Event.Draw ~= nil and Event.Draw.Unsubscribe ~= nil then
            Event.Draw.Unsubscribe(EVENT_ID)
        end
    end
end

-- Scale a per-tick batch size down when recent frames ran long.
function FrameBudget.Scale(baseCount, minimum)
    baseCount = math.max(1, math.floor(tonumber(baseCount) or 1))
    minimum = math.max(1, math.min(baseCount, math.floor(tonumber(minimum) or 1)))
    if lastFrameSecs <= 0.022 then
        skipped = 0
        return baseCount
    end
    if lastFrameSecs > 0.055 and skipped < 1 then
        skipped = skipped + 1
        return 0
    end
    skipped = 0
    if lastFrameSecs > 0.035 then
        return minimum
    end
    return math.max(minimum, math.floor(baseCount * 0.5))
end

function FrameBudget.Reset()
    owners = {}
    ownerCount = 0
    lastFrameSecs = 0
    skipped = 0
    if Event ~= nil and Event.Draw ~= nil and Event.Draw.Unsubscribe ~= nil then
        Event.Draw.Unsubscribe(EVENT_ID)
    end
end

return FrameBudget
