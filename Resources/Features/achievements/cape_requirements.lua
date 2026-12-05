-- Build completion cape requirements
local AchievementText = require("Resources/Shared/achievements/achievement_text")
local ClientConfig = require("Resources/Shared/client_config")
local FrameBudget = require("Resources/Lib/frame_budget")

local CapeRequirements = {}

local field = ClientConfig.Read
local SNAPSHOT_VISIBLE_BUDGET = 16
local SNAPSHOT_BACKGROUND_BUDGET = 24
local SUMMARY_BATCH_SIZE = 32
local GRAPH_BUILD_BATCH = 32
local nextBuilderID = 0

-- Create a requirement snapshot
function CapeRequirements.NewSnapshot(options)
    local snapshot = {
        summaryNodes = {},
        detailNodes = {},
        built = {},
        inFlight = {},
        deferred = options ~= nil,
        states = {}, queue = {}, cursor = 1, visible = {},
        refreshCursor = nil, refreshSeen = nil,
        isVisible = options and options.isVisible or nil,
        onChanged = options and options.onChanged or nil,
    }
    if options then
        local event = "unifiedlogs_cape_progress"
        function snapshot:SetCallbacks(isVisible, onChanged)
            self.isVisible = isVisible
            self.onChanged = onChanged
        end
        function snapshot:Stop()
            self.running = false
            self.visible = {}
            if self.inFlight ~= nil then
                local active = {}
                for _, builder in pairs(self.inFlight) do active[#active + 1] = builder end
                for _, builder in ipairs(active) do builder:Stop() end
            end
            FrameBudget.Release(self)
            Event.Logic.Unsubscribe(event)
        end
        function snapshot:Refresh()
            if #self.queue == 0 then return end
            self.refreshCursor = 1
            self.refreshSeen = {}
            self:Wake()
        end
        function snapshot:Tick()
            if self.isVisible and not self.isVisible() then return end
            local visibleBudget = FrameBudget.Scale(SNAPSHOT_VISIBLE_BUDGET, 4)
            local backgroundBudget = FrameBudget.Scale(SNAPSHOT_BACKGROUND_BUDGET, 4)
            if visibleBudget == 0 and backgroundBudget == 0 then return end
            local changed, read = false, 0
            local function update(state, force)
                if state == nil then return end
                if not force and state.loaded then return end
                if force and self.refreshSeen and self.refreshSeen[state] then return end
                if force and self.refreshSeen then self.refreshSeen[state] = true end
                local wasLoaded = state.loaded == true
                local previous = state.complete
                local complete = state.read()
                state.complete, state.loaded = complete, true
                for _, node in ipairs(state.nodes) do
                    node.complete, node.loaded = complete, true
                end
                if not wasLoaded or previous ~= complete then changed = true end
                read = read + 1
            end
            for _, node in ipairs(self.visible) do
                if read >= visibleBudget then break end
                local state = node.progressState
                if state ~= nil then
                    if not state.loaded then
                        update(state, false)
                    elseif self.refreshCursor ~= nil then
                        update(state, true)
                    end
                end
            end
            local background = 0
            while self.cursor <= #self.queue and background < backgroundBudget do
                local state = self.queue[self.cursor]
                self.cursor = self.cursor + 1
                if not state.loaded then update(state, false); background = background + 1 end
            end
            if self.cursor > #self.queue and self.refreshCursor ~= nil then
                while self.refreshCursor <= #self.queue and background < backgroundBudget do
                    local state = self.queue[self.refreshCursor]
                    self.refreshCursor = self.refreshCursor + 1
                    if not (self.refreshSeen and self.refreshSeen[state]) then
                        update(state, true)
                        background = background + 1
                    end
                end
                if self.refreshCursor > #self.queue then
                    self.refreshCursor = nil
                    self.refreshSeen = nil
                end
            end
            if self.cursor > #self.queue and self.refreshCursor == nil then self:Stop() end
            if changed and self.onChanged then self.onChanged() end
        end
        function snapshot:Wake()
            if self.running then return end
            if self.cursor > #self.queue and self.refreshCursor == nil then return end
            self.running = true
            FrameBudget.Acquire(self)
            Event.Logic.Subscribe(event, function() self:Tick() end)
        end
    end
    return snapshot
end

-- Register state without reading player values while the requirement tree is built.
local function trackNode(snapshot, node, reader)
    if snapshot == nil or not snapshot.deferred then node.complete = reader(); return end
    local state = snapshot.states[node.key]
    if state == nil then
        state = { read = reader, nodes = {} }
        snapshot.states[node.key] = state
        snapshot.queue[#snapshot.queue + 1] = state
        snapshot:Wake()
    end
    state.nodes[#state.nodes + 1] = node
    node.progressState, node.complete, node.loaded = state, state.complete, state.loaded == true
end

-- Get the requirement node cache
local function nodeCache(snapshot, details)
    if snapshot == nil then return {} end
    local key = details and "detailNodes" or "summaryNodes"
    snapshot[key] = snapshot[key] or {}
    return snapshot[key]
end

-- Read the first available field
local function firstField(source, keys)
    for _, key in ipairs(keys) do
        local value = field(source, key)
        if value ~= nil then return value end
    end
    return nil
end

-- Read a numeric field
local function numberField(source, keys) return tonumber(firstField(source, keys)) end

-- Read a text field
local function stringField(source, keys)
    local value = firstField(source, keys)
    return type(value) == "string" and value ~= "" and value or nil
end

-- Read config values
local function values(source)
    local result = {}
    if source == nil then return result end
    local ok = pcall(function()
        for _, value in ipairs(source) do
            result[#result + 1] = value
        end
    end)
    if ok and #result > 0 then return result end
    pcall(function()
        for _, value in pairs(source) do
            result[#result + 1] = value
        end
    end)
    return result
end

-- Resolve an achievement by ID
local function achievementFromID(achievementID)
    return ClientConfig.FromID(config ~= nil and config.Achievement or nil, achievementID)
end

-- Resolve the cape achievement
local function achievementFromCape(cape)
    if cape.achievement then return cape.achievement end
    if config == nil or config.Achievement == nil then return nil end
    return ClientConfig.Named(config.Achievement, cape.achievementConfig)
        or achievementFromID(tonumber(cape.achievementID))
end

-- Check achievement completion
local function achievementComplete(achievement)
    if field(achievement, "complete") == true or field(achievement, "isComplete") == true then
        return true
    end
    local progress = tonumber(field(achievement, "progress"))
    return progress == -2 or progress ~= nil and progress >= 10000
end

-- Build a stable achievement key
local function achievementKey(achievement)
    local achievementID = numberField(achievement, { "id", "achievementID", "achievementId" })
    if achievementID ~= nil then return "achievement:" .. tostring(achievementID) end
    local configName = stringField(achievement, { "configName", "name" })
    return configName ~= nil and "achievement:" .. configName or nil
end

-- Build the achievement guide
function CapeRequirements.Guide(node, options)
    if node == nil then return nil end
    local rawEntries = AchievementText.GuideEntries(node.source, options)
    local entries, skippedSummary = {}, false
    for _, entry in ipairs(rawEntries) do
        if not skippedSummary and entry.text == node.description then
            skippedSummary = true
        else
            entries[#entries + 1] = entry
        end
    end

    local total = numberField(node.source, { "totalRequirementCount" }) or #entries
    total = math.max(total, #entries)
    local complete = node.complete == true and total or 0
    if rawEntries.verifiedProgress then total = #entries end
    if node.complete ~= true then
        for _, entry in ipairs(entries) do if entry.complete == true then complete = complete + 1 end end
    end
    if node.complete == true then
        complete = total
        for _, entry in ipairs(entries) do
            entry.complete = true
            entry.loaded = true
        end
    end

    return {
        name = node.name,
        description = node.description or "",
        complete = complete,
        total = total,
        entries = entries,
        achievementComplete = node.complete == true,
        runeScore = node.runeScore or 0,
    }
end

-- Build linear requirement rows
function CapeRequirements.LinearRows(root)
    local rows, visited = {}, {}
    -- Visit requirement nodes
    local function visit(node)
        if node == nil or visited[node.key] then return end
        visited[node.key] = true
        for _, child in ipairs(node.children or {}) do
            visit(child)
        end
        rows[#rows + 1] = { node = node, depth = 0, index = #rows + 1 }
    end
    for _, child in ipairs(root ~= nil and root.children or {}) do
        visit(child)
    end
    return rows
end

-- Build tree requirement rows
function CapeRequirements.TreeRows(root)
    local rows = {}
    -- Visit requirement nodes
    local function visit(node, depth, continuations, isLast, path)
        if node == nil or path[node.key] then return end
        local rowContinuations = {}
        for level, continues in pairs(continuations or {}) do
            rowContinuations[level] = continues == true
        end
        rows[#rows + 1] = {
            node = node,
            depth = depth,
            continuations = rowContinuations,
            isLast = isLast == true,
        }
        path[node.key] = true
        for index, child in ipairs(node.children or {}) do
            local childContinuations = {}
            for level, continues in pairs(rowContinuations) do
                childContinuations[level] = continues
            end
            childContinuations[depth + 1] = index < #(node.children or {})
            visit(child, depth + 1, childContinuations, index == #(node.children or {}), path)
        end
        path[node.key] = nil
    end
    local children = root ~= nil and root.children or {}
    for index, child in ipairs(children) do
        visit(child, 0, {}, index == #children, {})
    end
    return rows
end

function CapeRequirements.IsUnblocked(node)
    if node == nil or node.complete == true then return false end
    if node.achievementOnly then return node.prereqsComplete == true end
    for _, prerequisite in ipairs(node.children or {}) do
        if prerequisite.complete ~= true then return false end
    end
    return true
end

function CapeRequirements.FilterRows(rows, mode, query)
    query = string.lower(tostring(query or ""))
    local filtered = {}
    for _, row in ipairs(rows or {}) do
        local include = mode == "incomplete" and row.node.complete ~= true
            or mode == "unblocked" and CapeRequirements.IsUnblocked(row.node)
            or mode ~= "incomplete" and mode ~= "unblocked"
        if include and query ~= "" then
            local searchable = row.node.searchText
            if searchable == nil then
                searchable = string.lower(
                    tostring(row.node.name or "") .. " " .. tostring(row.node.description or "")
                )
                row.node.searchText = searchable
            end
            include = string.find(searchable, query, 1, true) ~= nil
        end
        if include then filtered[#filtered + 1] = row end
    end
    return filtered
end

-- Calculate requirement progress
local function progress(root, orderView)
    local complete, total, pending, visited = 0, 0, 0, { [root.key] = true }
    -- Visit requirement nodes
    local function visit(node)
        if visited[node.key] then return end
        visited[node.key] = true
        total = total + 1
        if node.loaded == false then pending = pending + 1 end
        if node.complete then complete = complete + 1 end
        for _, child in ipairs(node.children) do
            visit(child)
        end
        if orderView == "tree" then visited[node.key] = nil end
    end
    for _, child in ipairs(root.children) do
        visit(child)
    end
    return complete, total, pending
end

-- Build a cape requirement snapshot
local function buildGraph(cape, snapshot, details, onNodeVisit)
    local source = achievementFromCape(cape)
    if source == nil then return nil end
    local root = { key = achievementKey(source), children = {} }
    local cache = nodeCache(snapshot, details)
    local path = { [root.key] = true }
    local function visit(reference)
        local achievement = field(reference, "achievement") or reference
        if type(achievement) == "number" then
            local key = "achievement:" .. achievement
            if path[key] then return nil end
            if cache[key] then return cache[key] end
            achievement = achievementFromID(achievement)
        end
        local key = achievementKey(achievement)
        if key == nil or path[key] then return nil end
        if cache[key] then return cache[key] end
        local node = { key = key, children = {}, achievementOnly = true }
        if details then
            node.source = achievement
            node.name = stringField(achievement, { "displayName", "title", "name" }) or key
            node.description = AchievementText.Description(achievement)
            node.runeScore = tonumber(field(achievement, "runeScore")) or 0
        end
        path[key] = true
        trackNode(snapshot, node, function()
            if details then node.prereqsComplete = field(achievement, "prereqsComplete") end
            return achievementComplete(achievement)
        end)
        if onNodeVisit then onNodeVisit()
        elseif snapshot and snapshot.onVisit then snapshot.onVisit() end
        local seen = {}
        for _, family in ipairs({ "requirements", "prereqs" }) do
            local requirements = field(achievement, family)
            for _, childReference in ipairs(values(field(requirements, "achievements"))) do
                local child = visit(childReference)
                if child and not seen[child.key] then
                    seen[child.key] = true
                    node.children[#node.children + 1] = child
                end
            end
        end
        cache[key] = node
        path[key] = nil
        return node
    end
    local references = cape.entries or values(field(field(source, "requirements"), "achievements"))
    local seen = {}
    for _, reference in ipairs(references) do
        local node = visit(reference)
        if node and not seen[node.key] then
            seen[node.key] = true
            root.children[#root.children + 1] = node
        end
    end
    if details then table.sort(root.children, function(a, b) return a.name < b.name end) end
    return root
end

-- Count recursive achievements in small batches, sharing reads across capes.
function CapeRequirements.NewSummaryLoader(capes, orderView, cached)
    local loader = { summaries = cached or {}, revision = 0 }
    local visited = 0
    local snapshot = { summaryNodes = {}, onVisit = function()
        visited = visited + 1
        if visited >= SUMMARY_BATCH_SIZE then visited = 0; coroutine.yield() end
    end }
    loader.work = coroutine.create(function()
        for _, cape in ipairs(capes) do
            local summary = CapeRequirements.Summary(cape, snapshot, orderView)
            if summary.available and summary.total > 0 then
                summary.label = string.format("%.1f%%", 100 * summary.complete / summary.total)
            end
            if summary.available or loader.summaries[cape] == nil then
                loader.summaries[cape] = summary
                loader.revision = loader.revision + 1
            end
        end
    end)
    function loader:Tick()
        if coroutine.status(self.work) == "dead" then return false end
        local revision = self.revision
        local ok, message = coroutine.resume(self.work)
        assert(ok, message)
        return coroutine.status(self.work) ~= "dead", self.revision ~= revision
    end
    return loader
end

-- Build a cape requirement snapshot
function CapeRequirements.Build(cape, snapshot)
    local source = achievementFromCape(cape)
    if source == nil then return nil end
    if snapshot ~= nil and snapshot.built ~= nil then
        local cached = snapshot.built[cape]
        if cached ~= nil and cached.source == source and cached.entries == cape.entries then
            return cached.data
        end
    end
    local root = buildGraph(cape, snapshot, true)
    if root == nil then return nil end
    local complete, total = progress(root)
    local data = { cape = cape, root = root, linearRows = CapeRequirements.LinearRows(root), complete = complete, total = total }
    if snapshot ~= nil and snapshot.built ~= nil then
        snapshot.built[cape] = { source = source, entries = cape.entries, data = data }
    end
    return data
end

-- Build a cape requirement graph incrementally across client ticks to prevent frame freezes.
-- Multiple callers (for example a hover prefetch and an explicit view mount) share one in-flight builder.
function CapeRequirements.BuildAsync(cape, snapshot, callbacks)
    callbacks = callbacks or {}
    local source = achievementFromCape(cape)
    if source == nil then
        if callbacks.onComplete then callbacks.onComplete(nil) end
        return nil
    end
    if snapshot ~= nil and snapshot.built ~= nil then
        local cached = snapshot.built[cape]
        if cached ~= nil and cached.source == source and cached.entries == cape.entries then
            if callbacks.onComplete then callbacks.onComplete(cached.data) end
            return nil
        end
    end
    local function attachListener(builder)
        local listener = { callbacks = callbacks, active = true }
        builder.listeners[#builder.listeners + 1] = listener
        if callbacks.onProgress and builder.visited > 0 then
            callbacks.onProgress(builder.visited)
        end
        return {
            Stop = function()
                builder:Detach(listener)
            end,
        }
    end
    if snapshot ~= nil then
        snapshot.inFlight = snapshot.inFlight or {}
        local existing = snapshot.inFlight[cape]
        if existing ~= nil and not existing.stopped and existing.source == source and existing.entries == cape.entries then
            return attachListener(existing)
        end
    end
    nextBuilderID = nextBuilderID + 1
    local event = "unifiedlogs_cape_graph_build_" .. tostring(nextBuilderID)
    local builder = {
        stopped = false,
        visited = 0,
        event = event,
        source = source,
        entries = cape.entries,
        listeners = {},
    }
    local batchCount = 0
    local work = coroutine.create(function()
        local root = buildGraph(cape, snapshot, true, function()
            builder.visited = builder.visited + 1
            batchCount = batchCount + 1
            local limit = FrameBudget.Scale(GRAPH_BUILD_BATCH, 8)
            if limit == 0 or batchCount >= limit then
                batchCount = 0
                coroutine.yield()
            end
        end)
        if root == nil then return nil end
        local complete, total = progress(root)
        local data = {
            cape = cape,
            root = root,
            linearRows = CapeRequirements.LinearRows(root),
            complete = complete,
            total = total,
        }
        if snapshot ~= nil and snapshot.built ~= nil then
            snapshot.built[cape] = { source = source, entries = cape.entries, data = data }
        end
        return data
    end)
    function builder:Stop()
        if self.stopped then return end
        self.stopped = true
        if snapshot ~= nil and snapshot.inFlight ~= nil and snapshot.inFlight[cape] == self then
            snapshot.inFlight[cape] = nil
        end
        FrameBudget.Release(self)
        Event.Logic.Unsubscribe(event)
    end
    function builder:Detach(target)
        if target == nil or not target.active then return end
        target.active = false
        local remaining = false
        for _, item in ipairs(self.listeners) do
            if item.active then remaining = true; break end
        end
        if not remaining then self:Stop() end
    end
    if snapshot ~= nil then snapshot.inFlight[cape] = builder end
    local handle = attachListener(builder)
    FrameBudget.Acquire(builder)
    Event.Logic.Subscribe(event, function()
        if builder.stopped then return end
        local visible = false
        for _, item in ipairs(builder.listeners) do
            if item.active and (item.callbacks.isVisible == nil or item.callbacks.isVisible()) then
                visible = true
                break
            end
        end
        if not visible then return end
        local ok, result = coroutine.resume(work)
        if not ok then
            local listeners = builder.listeners
            builder:Stop()
            for _, item in ipairs(listeners) do
                if item.active and item.callbacks.onError then item.callbacks.onError(result) end
            end
            return
        end
        if coroutine.status(work) == "dead" then
            local listeners = builder.listeners
            builder:Stop()
            for _, item in ipairs(listeners) do
                if item.active and item.callbacks.onComplete then item.callbacks.onComplete(result) end
            end
        else
            for _, item in ipairs(builder.listeners) do
                if item.active and item.callbacks.onProgress then item.callbacks.onProgress(builder.visited) end
            end
        end
    end)
    return handle
end

-- Select visible requirement rows
function CapeRequirements.Rows(data, orderView)
    if orderView ~= "tree" then return data.linearRows end
    data.treeRows = data.treeRows or CapeRequirements.TreeRows(data.root)
    return data.treeRows
end

-- Build the cape progress summary
function CapeRequirements.Summary(cape, snapshot, orderView)
    local root = buildGraph(cape, snapshot, false)
    if root == nil then return { complete = 0, total = 0, available = false } end
    local complete, total, pending = progress(root, orderView)
    return {
        complete = complete,
        total = total,
        pending = pending,
        available = true,
    }
end

return CapeRequirements
