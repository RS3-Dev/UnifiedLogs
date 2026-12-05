-- Load each feature's data in small steps across game ticks so the game does not freeze
local FrameBudget = require("Resources/Lib/frame_budget")

local FeatureLoader = {
    loadTask = nil,
    pending = {},
    ready = {},
    resumesPerTick = 24,
}

local function startNext()
    if FeatureLoader.loadTask ~= nil or #FeatureLoader.pending == 0 then return end
    local request = table.remove(FeatureLoader.pending, 1)
    request.coroutine = coroutine.create(function()
        local warnings = {}
        local visiting = {}
        -- Load one feature module
        local function load(id)
            local feature = request.registry.byID[id]
            if FeatureLoader.ready[feature] then return end
            assert(not visiting[id], "cyclic feature dependency: " .. id)
            visiting[id] = true
            for _, dependency in ipairs(feature.dependencies or {}) do
                load(dependency)
            end
            if feature.LoadData ~= nil then
                local warning = feature.LoadData(request.registry, coroutine.yield)
                if warning ~= nil then warnings[#warnings + 1] = warning end
            end
            visiting[id] = nil
            FeatureLoader.ready[feature] = true
        end
        load(request.sectionID)
        return { registry = request.registry, warnings = warnings }
    end)
    FeatureLoader.loadTask = request
    FrameBudget.Acquire(FeatureLoader)
end

-- Queue a section to load in the background, prioritizing clicked tabs over hover preloads
function FeatureLoader.LoadFeatureAsync(registry, sectionID, callback, options)
    options = options or {}
    if FeatureLoader.ready[registry.byID[sectionID]] then
        if callback ~= nil then callback({ registry = registry, warnings = {} }) end
        return true
    end
    local requests = {}
    if FeatureLoader.loadTask ~= nil then requests[#requests + 1] = FeatureLoader.loadTask end
    for _, request in ipairs(FeatureLoader.pending) do
        requests[#requests + 1] = request
    end
    for index, request in ipairs(requests) do
        if request.registry == registry and request.sectionID == sectionID then
            if callback ~= nil then request.callbacks[#request.callbacks + 1] = callback end
            -- Promote a pending prefetch ahead of other queued prefetches when explicitly clicked.
            if not options.prefetch then
                request.prefetch = false
                if FeatureLoader.loadTask ~= request then
                    local pendingIndex = FeatureLoader.loadTask ~= nil and index - 1 or index
                    if pendingIndex > 1 and FeatureLoader.pending[pendingIndex] == request then
                        table.remove(FeatureLoader.pending, pendingIndex)
                        table.insert(FeatureLoader.pending, 1, request)
                    end
                end
            end
            return true
        end
    end
    local entry = {
        registry = registry,
        sectionID = sectionID,
        callbacks = callback ~= nil and { callback } or {},
        prefetch = options.prefetch == true,
    }
    if options.prefetch then
        FeatureLoader.pending[#FeatureLoader.pending + 1] = entry
    else
        -- Keep explicit user-clicked loads ahead of background hover prefetches.
        local insertAt = #FeatureLoader.pending + 1
        for index, pending in ipairs(FeatureLoader.pending) do
            if pending.prefetch then insertAt = index; break end
        end
        table.insert(FeatureLoader.pending, insertAt, entry)
    end
    startNext()
    return true
end

function FeatureLoader.IsReady(registry, sectionID)
    return FeatureLoader.ready[registry.byID[sectionID]] == true
end

-- Advance feature loading
function FeatureLoader.Tick()
    if FeatureLoader.loadTask == nil then
        FrameBudget.Release(FeatureLoader)
        return
    end
    local resumes = FeatureLoader.resumesPerTick
    if resumes > 4 then
        resumes = FrameBudget.Scale(resumes, 4)
        if resumes == 0 then return end
    end
    for _ = 1, resumes do
        local task = FeatureLoader.loadTask
        if task == nil then
            FrameBudget.Release(FeatureLoader)
            return
        end
        local ok, value = coroutine.resume(task.coroutine)
        if not ok or coroutine.status(task.coroutine) == "dead" then
            FeatureLoader.loadTask = nil
            for _, callback in ipairs(task.callbacks) do
                callback(ok and value or nil, not ok and value or nil)
            end
            startNext()
            if FeatureLoader.loadTask == nil then FrameBudget.Release(FeatureLoader) end
        end
    end
end

-- Stop feature loader
function FeatureLoader.Shutdown()
    FeatureLoader.loadTask = nil
    FeatureLoader.pending = {}
    FeatureLoader.ready = {}
    FrameBudget.Release(FeatureLoader)
end

return FeatureLoader
