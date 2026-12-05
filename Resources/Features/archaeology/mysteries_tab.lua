-- Render the mysteries tab
local GameData = require("Resources/Lib/game_data")
local SidebarList = require("Resources/Shared/ui/sidebar_list")
local ProgressStyle = require("Resources/Shared/ui/progress_style")
local SidebarLayout = require("Resources/Shared/ui/sidebar_layout")
local Preparer = require("Resources/Shared/collections/collection_preparer")
local VirtualList = require("Resources/Features/bosses/combat_achievement_list")
local LoadingState = require("Resources/Shared/ui/loading_state")

local MysteriesTab = {}
MysteriesTab.__index = MysteriesTab

local SIDEBAR_WIDTH = SidebarLayout.SIDEBAR_WIDTH
local ROW_HEIGHT = 40
local GROUP_HEIGHT = ProgressStyle.GROUP_HEIGHT
local GROUP_GAP = ProgressStyle.GROUP_GAP
local ALL_SITES = "All dig sites"

function MysteriesTab.new(parent, options)
    local self = setmetatable({}, MysteriesTab)
    self.options = options
    self.data = self.options.data or { variables = {}, groups = {} }
    self.selected = self.options.selected or ALL_SITES

    local valid = self.selected == ALL_SITES
    for _, group in ipairs(self.data.groups or {}) do
        if group.name == self.selected then valid = true end
    end
    if not valid then self.selected = ALL_SITES end

    local shell = SidebarLayout.CreateHeaded(parent, self.options, "DIG SITES", "")
    self.root, self.workspace = shell.root, shell.workspace
    self.heading, self.summary = shell.heading, shell.summary
    self:BuildSidebar()
    self:Rebuild(false)
    return self
end

function MysteriesTab:SelectedGroups()
    if self.selected == ALL_SITES then return self.data.groups or {} end
    for _, group in ipairs(self.data.groups or {}) do
        if group.name == self.selected then return { group } end
    end
    self.selected = ALL_SITES
    return self.data.groups or {}
end

function MysteriesTab:BuildSidebar()
    local scrollY = self.sidebarList and self.sidebarList:GetScrollPosition() or 0
    if self.sidebarList ~= nil then self.sidebarList:Destroy() end
    self.sidebarList = nil

    local entries = { ALL_SITES }
    for _, group in ipairs(self.data.groups or {}) do entries[#entries + 1] = group.name end
    if ProgressStyle.greenLogEnabled then
        for index, name in ipairs(entries) do
            local total, complete = 0, true
            for _, group in ipairs(self.data.groups or {}) do
                if name == ALL_SITES or name == group.name then
                    for _, mystery in ipairs(group.mysteries or {}) do
                        total = total + 1
                        local collected
                        if self.options.deferCollections and self.selected == ALL_SITES then
                            collected = self.preparer and self.preparer.complete[mystery] == true
                        else
                            collected = GameData.MysteryBitIsSet(self.options.getValue(mystery.variable), mystery.bit)
                        end
                        if not collected then complete = false end
                    end
                end
            end
            entries[index] = { id = name, label = name, complete = total > 0 and complete }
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

function MysteriesTab:EnsureVirtualList()
    local height = math.max(120, self.root.height - 46)
    local width = self.workspace.width
    if self.virtualList == nil then
        self.virtualList = VirtualList.new(self.workspace, prettyui, {
            x = 0, y = 46, width = width, height = height, rowHeight = ROW_HEIGHT,
            nameWidth = math.max(100, width - 48),
            fonts = {
                header = id.Font.CINZEL_18PT_BOLD, marker = id.Font.MUSEO_SANS_13PT_BOLD,
                name = id.Font.MUSEO_SANS_13PT_BOLD, body = id.Font.MUSEO_SANS_13PT_REGULAR,
            },
            onVisibleAchievements = function(records)
                if self.preparer == nil then return end
                self.preparer.visible = {}
                for _, record in ipairs(records) do
                    if record.job then self.preparer.visible[#self.preparer.visible + 1] = record.job end
                end
            end,
        })
        self.scroll = self.virtualList.scroll
    end
    return width, height
end

function MysteriesTab:UpdateLoadingOverlay()
    local show = self.preparer ~= nil and not self.preparer:HasVisiblePrepared()
    self.loadingState = LoadingState.Sync(self.loadingState, show, self.workspace, {
        x = 0, y = 46, width = self.workspace.width, height = math.max(120, self.root.height - 46),
        title = "Loading mysteries...", detail = "Reading dig site progress",
    })
end

-- Virtualize mystery rows for both single dig sites and the deferred aggregate view.
function MysteriesTab:Rebuild(preserveScroll)
    local deferred = self.options.deferCollections and self.selected == ALL_SITES
    if self.options.deferCollections and self.options.progress then
        self.options.progress.viewport = deferred
    end
    if self.preparer then self.preparer:Stop(); self.preparer = nil end
    if not deferred and ProgressStyle.greenLogEnabled then self:BuildSidebar() end

    self.heading.content = self.selected == ALL_SITES and "ALL MYSTERIES"
        or string.upper(self.selected) .. " MYSTERIES"
    local width, height = self:EnsureVirtualList()
    local showHeaders = self.selected == ALL_SITES
    local rows, y = {}, 0

    if deferred then
        self.preparer = Preparer.new({
            isVisible = self.options.isVisible,
            prepareEntry = function(mystery)
                local value = (self.options.readValue or self.options.getValue)(mystery.variable)
                return {}, GameData.MysteryBitIsSet(value, mystery.bit)
            end,
            onChanged = function() self:RefreshDeferredRows() end,
        })
        for index, source in ipairs(self:SelectedGroups()) do
            if index > 1 then y = y + GROUP_GAP end
            local group = self.preparer:AddGroup(source.name, source.mysteries or {})
            rows[#rows + 1] = {
                kind = "header", group = group.name, preparedGroup = group, y = y, height = GROUP_HEIGHT,
                count = group.total, complete = 0, pending = group.total > 0, groupStart = true, hideToggle = true,
            }
            y = y + GROUP_HEIGHT
            for entryIndex, mystery in ipairs(group.entries) do
                rows[#rows + 1] = {
                    kind = "achievement", y = y, height = ROW_HEIGHT, preparedGroup = group,
                    achievement = { name = mystery.name, description = "", job = group.jobs[entryIndex] },
                    nameLineValues = { mystery.name }, descriptionLineValues = {},
                    groupEnd = entryIndex == group.total,
                }
                y = y + ROW_HEIGHT
            end
        end
        self.deferredRows = rows
        self.virtualList:Update({
            rows = rows, width = width, height = height, x = 0, y = 46,
            rowWidth = math.max(300, self.scroll.content.width), contentHeight = y, preserveScroll = preserveScroll,
        })
        self:RefreshDeferredRows()
        self:UpdateLoadingOverlay()
        self.preparer:Start()
        return
    end

    local values = {}
    for _, variableName in ipairs(self.data.variables or {}) do
        values[variableName] = self.options.getValue(variableName)
    end
    local completeTotal, countTotal = 0, 0
    for index, source in ipairs(self:SelectedGroups()) do
        if showHeaders and index > 1 then y = y + GROUP_GAP end
        local mysteries = source.mysteries or {}
        local groupComplete = 0
        for _, mystery in ipairs(mysteries) do
            if GameData.MysteryBitIsSet(values[mystery.variable], mystery.bit) then groupComplete = groupComplete + 1 end
        end
        completeTotal, countTotal = completeTotal + groupComplete, countTotal + #mysteries
        if showHeaders then
            rows[#rows + 1] = {
                kind = "header", group = source.name, y = y, height = GROUP_HEIGHT,
                count = #mysteries, complete = groupComplete, pending = false, groupStart = true, hideToggle = true,
            }
            y = y + GROUP_HEIGHT
        end
        for entryIndex, mystery in ipairs(mysteries) do
            local done = GameData.MysteryBitIsSet(values[mystery.variable], mystery.bit)
            rows[#rows + 1] = {
                kind = "achievement", y = y, height = ROW_HEIGHT, complete = done,
                achievement = { name = mystery.name, description = "", complete = done },
                nameLineValues = { mystery.name }, descriptionLineValues = {},
                groupStart = not showHeaders and entryIndex == 1, groupEnd = entryIndex == #mysteries,
            }
            y = y + ROW_HEIGHT
        end
    end
    self.summary.content = tostring(completeTotal) .. "/" .. tostring(countTotal)
    self.virtualList:Update({
        rows = rows, width = width, height = height, x = 0, y = 46,
        rowWidth = math.max(300, self.scroll.content.width), contentHeight = y, preserveScroll = preserveScroll,
    })
    self:UpdateLoadingOverlay()
end

function MysteriesTab:RefreshDeferredRows()
    local complete, total = 0, 0
    for _, group in ipairs(self.preparer.groups) do complete, total = complete + group.collected, total + group.total end
    self.summary.content = self.preparer.pending > 0 and "Loading..." or tostring(complete) .. "/" .. tostring(total)
    for _, row in ipairs(self.deferredRows) do
        if row.kind == "header" then
            row.complete = row.preparedGroup.collected
            row.pending = row.preparedGroup.loadedCount < row.preparedGroup.total
        else
            local job = row.achievement.job
            row.achievement.complete = job.loaded and job.group.states[job.index] or nil
            row.complete = row.achievement.complete == true
        end
    end
    self.virtualList:Refresh()
    self:UpdateLoadingOverlay()
    if self.preparer.pending == 0 and ProgressStyle.greenLogEnabled then self:BuildSidebar() end
end

function MysteriesTab:Destroy()
    if self.preparer then self.preparer:Stop(); self.preparer = nil end
    if self.loadingState ~= nil then self.loadingState:Destroy(); self.loadingState = nil end
    if self.virtualList then self.virtualList:Destroy(); self.virtualList, self.scroll = nil, nil end
    if self.sidebarList ~= nil then self.sidebarList:Destroy(); self.sidebarList = nil end
    if self.root ~= nil then self.root:Destroy(); self.root = nil end
end

return MysteriesTab
