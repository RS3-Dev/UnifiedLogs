-- Safely read, write, and delete saved plugin data, splitting large text into small chunks
local Storage = {
    CHUNK_SIZE = 4096,
}

local PUMP_EVENT = "unifiedlogs_storage_pump"
local queue = {}
local activeJob = nil
local pumpOwnedByApp = false
local pumpSubscribed = false

local function hasMethod(name)
    local ok, fn = pcall(function() return PersistentDB ~= nil and PersistentDB[name] end)
    return ok and fn ~= nil
end

-- Read a saved table from local storage
function Storage.ReadStructured(key)
    local ok, value = pcall(function() return PersistentDB:GetStructuredData(key) end)
    return ok and value or nil
end

-- Save a table to local storage
function Storage.WriteStructured(key, value)
    local ok, result = pcall(function() return PersistentDB:SetStructuredData(key, value) end)
    return ok and result ~= false
end

-- Read a saved text string from local storage
function Storage.ReadString(key)
    if hasMethod("GetString") then
        local ok, value = pcall(function() return PersistentDB:GetString(key) end)
        return ok and type(value) == "string" and value or nil
    end
    local saved = Storage.ReadStructured(key)
    if type(saved) == "string" then return saved end
    return type(saved) == "table" and type(saved.v) == "string" and saved.v or nil
end

-- Save a text string to local storage
function Storage.WriteString(key, value)
    if type(value) ~= "string" then return false end
    if hasMethod("SetString") then
        local ok, result = pcall(function() return PersistentDB:SetString(key, value) end)
        if not ok then return false end
        if result == false and Storage.ReadString(key) ~= value then return false end
        return true
    end
    return Storage.WriteStructured(key, { v = value })
end

function Storage.CheckExists(key)
    if not hasMethod("CheckExists") then return nil end
    local ok, exists = pcall(function() return PersistentDB:CheckExists(key) end)
    return ok and exists == true or false
end

-- List all saved storage keys starting with a given prefix
function Storage.KeysWithPrefix(prefix)
    local keys = {}
    local ok = pcall(function()
        PersistentDB:IterateEntries(function(key)
            if type(key) == "string" and key:sub(1, #prefix) == prefix then
                keys[#keys + 1] = key
            end
            return false
        end)
    end)
    if not ok then return nil end
    table.sort(keys)
    return keys
end

-- Delete a saved key if it exists
function Storage.Delete(key)
    if not hasMethod("Delete") then return false end
    local exists = Storage.CheckExists(key)
    if exists == false then return true end
    local ok, result = pcall(function() return PersistentDB:Delete(key) end)
    return ok and result == true
end

local function manifestKey(baseKey) return baseKey .. ":manifest" end
local function chunkKey(baseKey, generation, index)
    return baseKey .. ":chunk:" .. generation .. ":" .. tostring(index)
end

-- Read the index that records which chunk slot (a or b) is active and how many chunks it has
local function readManifest(baseKey)
    local raw = Storage.ReadString(manifestKey(baseKey))
    if type(raw) ~= "string" then return nil, nil, nil end
    local generation, countText, bytesText = string.match(raw, "^([ab]):(%d+):(%d+)$")
    if generation == nil then
        generation, countText = string.match(raw, "^([ab]):(%d+)$")
    end
    local count = math.tointeger(tonumber(countText))
    local bytes = bytesText ~= nil and math.tointeger(tonumber(bytesText)) or nil
    if generation == nil or count == nil or count < 1 then return nil, nil, nil end
    return generation, count, bytes
end

-- Combine saved chunks back into the full text, returning nil if any piece is missing
function Storage.ReadChunked(baseKey)
    if type(baseKey) ~= "string" or baseKey == "" then return nil end
    local generation, count, expectedBytes = readManifest(baseKey)
    if generation == nil then return nil end
    local parts = {}
    for index = 1, count do
        local chunk = Storage.ReadString(chunkKey(baseKey, generation, index))
        if chunk == nil then return nil end
        parts[index] = chunk
    end
    local combined = table.concat(parts)
    if expectedBytes ~= nil and #combined ~= expectedBytes then return nil end
    return combined
end

local function stopStandalonePump()
    if not pumpOwnedByApp and pumpSubscribed and activeJob == nil and #queue == 0 then
        pumpSubscribed = false
        if Event ~= nil and Event.Logic ~= nil and Event.Logic.Unsubscribe ~= nil then
            Event.Logic.Unsubscribe(PUMP_EVENT)
        end
    end
end

-- Start the next queued save job, writing to the alternate chunk slot so old data stays intact
local function beginNextJob()
    if activeJob ~= nil or #queue == 0 then return end
    local spec = table.remove(queue, 1)
    local oldGen, oldCount = readManifest(spec.baseKey)
    local targetGen = oldGen == "a" and "b" or "a"
    local totalChunks = math.max(1, math.ceil(#spec.text / spec.chunkSize))
    activeJob = {
        baseKey = spec.baseKey,
        text = spec.text,
        chunkSize = spec.chunkSize,
        chunksPerTick = spec.chunksPerTick,
        deleteLegacy = spec.deleteLegacy,
        onComplete = spec.onComplete,
        oldGen = oldGen,
        oldCount = oldCount,
        targetGen = targetGen,
        totalChunks = totalChunks,
        stage = "chunks",
        cursor = 1,
        written = 0,
        cleanupKeys = {},
        cleanupCursor = 1,
    }
end

-- Finish the current save job and delete any partial chunks if it failed
local function finishActive(ok, reason)
    local job = activeJob
    activeJob = nil
    if job == nil then return end
    if not ok then
        for index = 1, job.written do
            Storage.Delete(chunkKey(job.baseKey, job.targetGen, index))
        end
    end
    if job.onComplete ~= nil then job.onComplete(ok, reason) end
    stopStandalonePump()
end

-- Run one small step of the active save job (write chunks, update index, or delete old chunks)
function Storage.Tick()
    if activeJob == nil then
        beginNextJob()
        if activeJob == nil then
            stopStandalonePump()
            return false
        end
    end
    local job = activeJob
    if job.stage == "chunks" then
        for _ = 1, job.chunksPerTick do
            if job.cursor > job.totalChunks then break end
            local first = (job.cursor - 1) * job.chunkSize + 1
            local chunk = string.sub(job.text, first, first + job.chunkSize - 1)
            if not Storage.WriteString(chunkKey(job.baseKey, job.targetGen, job.cursor), chunk) then
                finishActive(false, "chunk_write_failed")
                return true
            end
            job.written = job.cursor
            job.cursor = job.cursor + 1
        end
        if job.cursor > job.totalChunks then job.stage = "manifest" end
        return true
    end

    if job.stage == "manifest" then
        local marker = job.targetGen .. ":" .. tostring(job.totalChunks) .. ":" .. tostring(#job.text)
        if not Storage.WriteString(manifestKey(job.baseKey), marker) then
            finishActive(false, "manifest_write_failed")
            return true
        end
        if hasMethod("Delete") then
            if job.oldGen ~= nil and job.oldCount ~= nil then
                for index = 1, job.oldCount do
                    job.cleanupKeys[#job.cleanupKeys + 1] = chunkKey(job.baseKey, job.oldGen, index)
                end
            end
            if job.deleteLegacy then
                job.cleanupKeys[#job.cleanupKeys + 1] = job.baseKey
            end
        end
        if #job.cleanupKeys == 0 then
            finishActive(true)
        else
            job.stage = "cleanup"
        end
        return true
    end

    if job.stage == "cleanup" then
        for _ = 1, job.chunksPerTick do
            if job.cleanupCursor > #job.cleanupKeys then break end
            Storage.Delete(job.cleanupKeys[job.cleanupCursor])
            job.cleanupCursor = job.cleanupCursor + 1
        end
        if job.cleanupCursor > #job.cleanupKeys then finishActive(true) end
        return true
    end
    return false
end

-- Start the background tick loop that processes queued chunk saves on the main thread
function Storage.StartPump()
    pumpOwnedByApp = true
    if pumpSubscribed or Event == nil or Event.Logic == nil or Event.Logic.Subscribe == nil then return end
    pumpSubscribed = true
    Event.Logic.Subscribe(PUMP_EVENT, function() Storage.Tick() end)
end

function Storage.CancelChunkedWrite(baseKey)
    local cancelled = false
    for index = #queue, 1, -1 do
        if queue[index].baseKey == baseKey then
            table.remove(queue, index)
            cancelled = true
        end
    end
    if activeJob ~= nil and activeJob.baseKey == baseKey then
        activeJob = nil
        cancelled = true
    end
    stopStandalonePump()
    return cancelled
end

function Storage.Shutdown()
    queue = {}
    activeJob = nil
    pumpOwnedByApp = false
    if pumpSubscribed then
        pumpSubscribed = false
        if Event ~= nil and Event.Logic ~= nil and Event.Logic.Unsubscribe ~= nil then
            Event.Logic.Unsubscribe(PUMP_EVENT)
        end
    end
end

-- Split large text into smaller chunks and queue them to be saved over multiple game ticks
function Storage.WriteChunkedAsync(baseKey, text, options)
    options = options or {}
    if type(baseKey) ~= "string" or baseKey == "" or type(text) ~= "string" then
        if options.onComplete ~= nil then options.onComplete(false, "invalid_input") end
        return nil
    end

    -- Replace any older pending/active write for the same key.
    for index = #queue, 1, -1 do
        if queue[index].baseKey == baseKey then table.remove(queue, index) end
    end
    if activeJob ~= nil and activeJob.baseKey == baseKey then activeJob = nil end

    local spec = {
        baseKey = baseKey,
        text = text,
        chunkSize = math.max(256, math.floor(tonumber(options.chunkSize) or Storage.CHUNK_SIZE)),
        chunksPerTick = math.max(1, math.floor(tonumber(options.chunksPerTick) or 1)),
        deleteLegacy = options.deleteLegacy ~= false,
        onComplete = options.onComplete,
    }
    queue[#queue + 1] = spec

    if options.sync == true or (not pumpOwnedByApp and (Event == nil or Event.Logic == nil or Event.Logic.Subscribe == nil)) then
        while activeJob ~= nil or #queue > 0 do Storage.Tick() end
        return spec
    end

    if not pumpSubscribed and Event ~= nil and Event.Logic ~= nil and Event.Logic.Subscribe ~= nil then
        pumpSubscribed = true
        Event.Logic.Subscribe(PUMP_EVENT, function() Storage.Tick() end)
    end
    return spec
end

return Storage
