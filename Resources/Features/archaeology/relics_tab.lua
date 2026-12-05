-- Display unlocked Archaeology relics grouped by category
local GameData = require("Resources/Lib/game_data")
local SidebarList = require("Resources/Shared/ui/sidebar_list")
local ScrollableItemList = require("Resources/Shared/ui/scrollable_item_list")
local SidebarLayout = require("Resources/Shared/ui/sidebar_layout")
local ProgressStyle = require("Resources/Shared/ui/progress_style")
local Preparer = require("Resources/Shared/collections/collection_preparer")
local LoadingState = require("Resources/Shared/ui/loading_state")

local RelicsTab = {}
RelicsTab.__index = RelicsTab

local SIDEBAR_WIDTH = SidebarLayout.SIDEBAR_WIDTH
local ALL_RELICS = "All relics"
local CATEGORY_ORDER = { ALL_RELICS, "Combat", "Gathering", "Production", "Luck & utility" }
local QUANTITY_MODE = ui.ObjectQuantityDisplayMode.ALWAYS or 2

local function isUnlocked(value) return value == true or type(value) == "number" and value >= 1 end
local function tooltip(record) return tostring(record.name or "Unknown relic") end

function RelicsTab.new(parent, options)
    local self = setmetatable({}, RelicsTab)
    self.options = options
    self.records = self.options.records or {}
    self.selected = self.options.selected or ALL_RELICS

    local shell = SidebarLayout.CreateHeaded(parent, self.options, "RELIC POWERS", "0/0")
    self.root, self.workspace = shell.root, shell.workspace
    self.heading, self.summary = shell.heading, shell.summary
    self:BuildSidebar()
    self:Rebuild(false)
    return self
end

function RelicsTab:BuildSidebar()
    local scrollY = self.sidebarList and self.sidebarList:GetScrollPosition() or 0
    if self.sidebarList then self.sidebarList:Destroy() end
    local available = { [ALL_RELICS] = true }
    for _, record in ipairs(self.records) do
        if type(record.category) == "string" then available[record.category] = true end
    end
    if not available[self.selected] then self.selected = ALL_RELICS end

    local entries = {}
    for _, category in ipairs(CATEGORY_ORDER) do
        if available[category] then entries[#entries + 1] = category end
    end
    if ProgressStyle.greenLogEnabled then
        for index, category in ipairs(entries) do
            local total, complete = 0, true
            for _, record in ipairs(self.records) do
                if category == ALL_RELICS or record.category == category then
                    total = total + 1
                    if self.options.deferCollections and self.selected == ALL_RELICS then
                        if self.preparer == nil or self.preparer.complete[record] ~= true then complete = false end
                    else
                        local value = GameData.VariableValueByID(record.unlockVarBitId)
                        if value == nil then value = GameData.TrackingValue(record.unlockVariable) end
                        if not isUnlocked(value) then complete = false end
                    end
                end
            end
            entries[index] = { id = category, label = category, complete = total > 0 and complete }
        end
    end
    self.sidebarList = SidebarList.new(self.root, {
        x = 0, y = 38, width = SIDEBAR_WIDTH, height = math.max(40, self.root.height - 46),
        entries = entries, selected = self.selected, scrollY = scrollY,
        onSelect = function(name)
            if self.selected == name then return end
            self.selected = name
            self.options.onStateChange(name)
            self:Rebuild(false)
        end,
    })
end

function RelicsTab:GroupedRecords()
    if self.selected ~= ALL_RELICS then
        local records = {}
        for _, record in ipairs(self.records) do
            if record.category == self.selected then records[#records + 1] = record end
        end
        return { { name = self.selected, records = records } }, #records
    end
    local byCategory, names, rank = {}, {}, {}
    for index, name in ipairs(CATEGORY_ORDER) do rank[name] = index end
    for _, record in ipairs(self.records) do
        local category = type(record.category) == "string" and record.category or "Other"
        if byCategory[category] == nil then byCategory[category] = {}; names[#names + 1] = category end
        byCategory[category][#byCategory[category] + 1] = record
    end
    table.sort(names, function(left, right)
        local l, r = rank[left] or 100, rank[right] or 100
        if l ~= r then return l < r end
        return left < right
    end)
    local groups = {}
    for _, name in ipairs(names) do groups[#groups + 1] = { name = name, records = byCategory[name] } end
    return groups, #self.records
end

function RelicsTab:EnsureLedger()
    if self.itemLedger ~= nil then return end
    local height = math.max(120, self.workspace.height - 46)
    self.scroll = prettyui.SimpleView.new(self.workspace, {
        categoryID = "auto", x = 0, y = 46,
        width = self.workspace.width, height = height, contentHeight = height, scrollStep = 44,
    })
    self.itemLedger = ScrollableItemList.new(self.scroll, {
        rowWidth = math.max(300, self.workspace.width - 18), quantityMode = QUANTITY_MODE,
        emptyText = "No relic data was supplied by the current manifest.",
    })
end

function RelicsTab:ResolveRelic(record, reader)
    local value = reader(record.unlockVarBitId)
    if value == nil and record.unlockVariable ~= nil then value = reader(record.unlockVariable) end
    local object = self.objectCache[record]
    if object == nil then
        object = GameData.ObjectFromID(record.objectId)
        self.objectCache[record] = object
    end
    return { object = object, tooltip = tooltip(record) }, isUnlocked(value)
end

function RelicsTab:DestroyContent()
    if self.preparer then self.preparer:Stop(); self.preparer = nil end
    if self.loadingState ~= nil then self.loadingState:Destroy(); self.loadingState = nil end
    if self.itemLedger ~= nil then self.itemLedger:Destroy(); self.itemLedger = nil end
    if self.scroll ~= nil then self.scroll:Destroy(); self.scroll = nil end
end

function RelicsTab:UpdateLoadingOverlay()
    local show = self.preparer ~= nil and not self.preparer:HasVisiblePrepared()
    self.loadingState = LoadingState.Sync(self.loadingState, show, self.workspace, {
        x = 0, y = 46, width = self.workspace.width, height = math.max(120, self.workspace.height - 46),
        title = "Loading relics...", detail = "Reading relic unlocks",
    })
end

-- Rebuild the visible relic grid, loading items in small batches when viewing All relics
function RelicsTab:Rebuild(preserveScroll)
    local deferred = self.options.deferCollections and self.selected == ALL_RELICS
    if self.options.progress then self.options.progress.viewport = deferred end
    if self.preparer then self.preparer:Stop(); self.preparer = nil end
    if not deferred and ProgressStyle.greenLogEnabled then self:BuildSidebar() end

    self.objectCache = self.options.objectCache or self.objectCache or {}
    self.heading.content = self.selected == ALL_RELICS and "MONOLITH RELICS"
        or string.upper(self.selected) .. " RELICS"
    self:EnsureLedger()
    local recordGroups, totalCount = self:GroupedRecords()

    if deferred then
        self.preparer = Preparer.new({
            isVisible = self.options.isVisible,
            prepareEntry = function(record) return self:ResolveRelic(record, self.options.readValue) end,
            onChanged = function() self:RefreshDeferredProgress() end,
        })
        local groups = {}
        for _, group in ipairs(recordGroups) do
            groups[#groups + 1] = self.preparer:AddGroup(group.name, group.records)
        end
        self.itemLedger:Update(groups, { preserveScroll = preserveScroll })
        self:RefreshDeferredProgress()
        self:UpdateLoadingOverlay()
        self.preparer:Start()
        return
    end

    local reader = self.options.progress ~= nil
        and function(ref) return self.options.progress:GetValue(ref) end
        or function(ref)
            return type(ref) == "number" and GameData.VariableValueByID(ref) or GameData.TrackingValue(ref)
        end
    local unlocked = 0
    for _, group in ipairs(recordGroups) do
        group.objects, group.states, group.collected = {}, {}, 0
        group.total, group.showProgress = #group.records, true
        group.showHeader = self.selected == ALL_RELICS
        group.emptyText = "No relics are mapped for this category."
        for index, record in ipairs(group.records) do
            local entry, done = self:ResolveRelic(record, reader)
            group.objects[index], group.states[index] = entry, done
            if done then group.collected, unlocked = group.collected + 1, unlocked + 1 end
        end
    end
    self.summary.content = tostring(unlocked) .. "/" .. tostring(totalCount)
    self.itemLedger:Update(recordGroups, { preserveScroll = preserveScroll })
    self:UpdateLoadingOverlay()
end

function RelicsTab:RefreshDeferredProgress()
    local complete, total = 0, 0
    for _, group in ipairs(self.preparer.groups) do complete, total = complete + group.collected, total + group.total end
    self.summary.content = self.preparer.pending > 0 and "Loading..." or tostring(complete) .. "/" .. tostring(total)
    self.itemLedger:Refresh()
    self:UpdateLoadingOverlay()
    if self.preparer.pending == 0 and ProgressStyle.greenLogEnabled then self:BuildSidebar() end
end

function RelicsTab:Destroy()
    self:DestroyContent()
    if self.sidebarList ~= nil then self.sidebarList:Destroy(); self.sidebarList = nil end
    if self.root ~= nil then self.root:Destroy(); self.root = nil end
end

return RelicsTab
