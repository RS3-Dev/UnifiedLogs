-- Render the quest page
local QuestPage = {}
QuestPage.__index = QuestPage

local QuestRequirements = require("Resources/Features/quests/quest_requirements")
local QuestDetailsPanel = require("Resources/Features/quests/quest_details_panel")
local SkillIcons = require("Resources/Shared/skills/skill_icons")
local UI = require("Resources/Shared/ui/components")
local LoadingState = require("Resources/Shared/ui/loading_state")
local FrameBudget = require("Resources/Lib/frame_budget")
local SidebarLayout = require("Resources/Shared/ui/sidebar_layout")
local SidebarList = require("Resources/Shared/ui/sidebar_list")

local MENU_EVENT = "unifiedlogs_quest_menu"
local SCAN_EVENT = "unifiedlogs_quest_status_scan"
local SCAN_BATCH = 24
local STATUS_CACHE = setmetatable({}, { __mode = "k" })

local SIDEBAR_WIDTH = 250
local WORKSPACE_X = SIDEBAR_WIDTH + 8
local LIST_TOP = 34
local FILTER_BUTTON_SIZE = 24
local FILTER_GAP = 6
local FILTER_SHEET_WIDTH = 230
local FILTER_SHEET_HEIGHT = 248

local QUEST_SORT_NAME = 1
local QUEST_SORT_STATUS = 2
local QUEST_SORT_RELEASE = 3
local QUEST_SORT_ENTRIES = {
    { label = "Name", id = QUEST_SORT_NAME },
    { label = "Status", id = QUEST_SORT_STATUS },
    { label = "Release date", id = QUEST_SORT_RELEASE },
}

local QUEST_STATUS_COLOURS = {
    complete = 0x71E69AFF,
    started = 0xF2C66DFF,
    incomplete = 0xE06A5FFF,
}

-- Read a quest sort ID
local function questSortEntryID(sortBy)
    if sortBy == "status" then return QUEST_SORT_STATUS end
    if sortBy == "release" then return QUEST_SORT_RELEASE end
    return QUEST_SORT_NAME
end

-- Create quest page text
local function text(parent, value, x, y, width, height, options)
    options = options or {}
    if options.font == nil then options.font = id.Font.MUSEO_SANS_13PT_REGULAR end
    return UI.Text(parent, value, x, y, width, height, options)
end

function QuestPage.new(parent, options)
    local self = setmetatable({}, QuestPage)
    self.options = options
    self.records = self.options.records or {}
    self.byID = {}
    -- Lowercase names once for searching and sorting
    self.searchNames = {}
    self.search = tostring(self.options.search or "")
    self.searchDirty = false
    self.selectedID = tonumber(self.options.selectedID)
    self.statusFilter = (self.options.statusFilter == "completed" or self.options.statusFilter == "incomplete")
        and self.options.statusFilter or "all"
    self.showMiniquests = self.options.showMiniquests ~= false
    self.showSeasonalQuests = self.options.showSeasonalQuests ~= false
    self.requirementsMet = self.options.requirementsMet == true
    self.sortBy = (self.options.sortBy == "status" or self.options.sortBy == "release")
            and self.options.sortBy
        or "name"
    self.useCumulativeRequirements = self.options.useCumulativeRequirements ~= false
    self.orderView = self.options.orderView == "tree" and "tree" or "linear"
    self.requirementFilter = self.options.requirementFilter == "incomplete" and "incomplete" or "all"
    self.filterOpen = false
    self.history = {}
    for _, quest in ipairs(self.records) do
        self.byID[quest.id] = quest
        self.searchNames[quest] = UI.Lower(quest.name)
    end
    if self.byID[self.selectedID] == nil and self.records[1] ~= nil then
        self.selectedID = self.records[1].id
    end

    local shell = SidebarLayout.Create(parent, {
        x = self.options.x or 0,
        y = self.options.y or 0,
        width = self.options.width,
        height = self.options.height,
        sidebarWidth = SIDEBAR_WIDTH,
        showTitle = false,
        createWorkspace = false,
    })
    self.root = shell.root

    local searchWidth = SIDEBAR_WIDTH - 20 - FILTER_BUTTON_SIZE - FILTER_GAP
    self.searchField = prettyui.TextField.new(self.root, {
        categoryID = "auto",
        x = 10,
        y = 3,
        width = searchWidth,
        height = 28,
        text = self.search,
        placeholder = "Search quests...",
        maxLength = 80,
        onChange = function(_, reason, content)
            self.search = tostring(content or "")
            self:RebuildList(false)
            local persist = reason == ui.InputFieldActionResult.SUBMIT
            self.searchDirty = not persist
            self.options.onStateChange(self.selectedID, self.search, persist)
        end,
    })
    self.filterButton = prettyui.SpriteButton.new(self.root, "FILTER", function()
        self.filterOpen = not self.filterOpen
        self.filterSheet.hidden = not self.filterOpen
        if self.filterOpen then self.filterSheet:MoveToFront() end
    end, {
        categoryID = "auto",
        x = 10 + searchWidth + FILTER_GAP,
        y = 5,
        size = FILTER_BUTTON_SIZE,
        tooltip = "Filter quests",
        hoverCursor = UI.NO_CURSOR,
    })

    self.filterSheet = UI.ContentLayer(self.root)
    self.filterSheet:SetPos(SIDEBAR_WIDTH - FILTER_SHEET_WIDTH - 10, LIST_TOP)
    self.filterSheet:SetSize(FILTER_SHEET_WIDTH, FILTER_SHEET_HEIGHT)
    self.filterSheet.clickthrough = false
    self.filterBorder = UI.Rectangle(self.filterSheet, 0, 0, FILTER_SHEET_WIDTH, FILTER_SHEET_HEIGHT, 0x8B6F42FF)
    self.filterBackground = UI.Rectangle(
        self.filterSheet,
        1,
        1,
        FILTER_SHEET_WIDTH - 2,
        FILTER_SHEET_HEIGHT - 2,
        0x211B14FF
    )
    self.filterBackground:MoveToBack()
    self.filterBorder:MoveToBack()
    local StatusCombo = prettyui.OrderedComboBox or prettyui.ComboBox
    self.statusCombo = StatusCombo.new(self.filterSheet, {
        categoryID = "auto",
        x = 8, y = 80, width = FILTER_SHEET_WIDTH - 16, height = 28,
        entries = {
            { id = 1, label = "Show all" },
            { id = 2, label = "Show completed" },
            { id = 3, label = "Show incomplete" },
        },
        selectedID = self.statusFilter == "completed" and 2 or self.statusFilter == "incomplete" and 3 or 1,
        onChange = function(_, entryID, _, eventType)
            if eventType ~= nil and ui.SelectionChangeEvent ~= nil
                and eventType ~= ui.SelectionChangeEvent.SELECTED then return end
            self.statusFilter = tonumber(entryID) == 2 and "completed"
                or tonumber(entryID) == 3 and "incomplete" or "all"
            self:RebuildList(true)
            self.options.onFilterChange(self.statusFilter, self.showMiniquests, self.showSeasonalQuests)
        end,
    })
    self:RefreshTypeChoices()
    self.requirementsChoice = prettyui.CheckboxButton.new(self.filterSheet, {
        { text = "Requirements met", value = "met",
            tooltip = "Require skill levels throughout the prerequisite chain and completion of all prerequisite quests." },
    }, {
        categoryID = "auto",
        x = 8, y = 0, width = FILTER_SHEET_WIDTH - 16,
        selectedValues = self.requirementsMet and { "met" } or {},
        selectionCursor = false,
        onChange = function(control)
            self.requirementsMet = control:IsSelected("met")
            self:RebuildList(true)
            if self.options.onRequirementsMetChange ~= nil then
                self.options.onRequirementsMetChange(self.requirementsMet)
            end
        end,
    })
    self:LayoutFilterChoices()
    text(self.filterSheet, "STATUS", 8, 60, FILTER_SHEET_WIDTH - 16, 18, {
        font = id.Font.MUSEO_SANS_11PT_REGULAR,
        colour = 0xF2C66DFF,
    })
    text(self.filterSheet, "SORT BY", 8, 6, FILTER_SHEET_WIDTH - 16, 18, {
        font = id.Font.MUSEO_SANS_11PT_REGULAR,
        colour = 0xF2C66DFF,
    })
    self.sortCombo = prettyui.ComboBox.new(self.filterSheet, {
        categoryID = "auto",
        x = 8,
        y = 26,
        width = FILTER_SHEET_WIDTH - 16,
        height = 28,
        entries = QUEST_SORT_ENTRIES,
        selectedID = questSortEntryID(self.sortBy),
        onChange = function(_, entryID)
            local selected = tonumber(entryID)
            self.sortBy = selected == QUEST_SORT_STATUS and "status"
                or selected == QUEST_SORT_RELEASE and "release"
                or "name"
            self:RebuildList(false)
            self.options.onSortChange(self.sortBy)
        end,
    })
    self.filterSheet.hidden = true

    self.workspace = UI.ContentLayer(self.root)
    self.workspace:SetPos(WORKSPACE_X, 0)
    self.workspace:SetSize(self.root.width - WORKSPACE_X, self.root.height)
    self.workspace.clickthrough = true
    self.detailView = QuestDetailsPanel.new(self.workspace, {
        x = 0,
        y = 0,
        width = self.workspace.width,
        height = self.workspace.height,
        onBack = function() self:GoBack() end,
        onSelect = function(questID) self:SelectQuest(questID, "push") end,
        onRequirementFilterChange = function(value)
            self.requirementFilter = value
            if self.options.onRequirementFilterChange ~= nil then
                self.options.onRequirementFilterChange(value)
            end
            self:RebuildDetail()
        end,
    })
    self.statusCache, self.statusCacheReady = self:AcquireStatusCache()
    if self.options.deferCollections and not self.statusCacheReady and #self.records > 0 then
        self:StartAsyncStatusScan()
    else
        self:RebuildList(false)
        self:RebuildDetail()
    end
    if Event ~= nil and Event.MiniMenuReady ~= nil then
        Event.MiniMenuReady.Subscribe(MENU_EVENT, function(event) self:AddMiniMenuEntries(event) end)
    end
    return self
end

function QuestPage:AcquireStatusCache()
    local owner = self.options.cacheOwner
    local questConfig = config and config.Quest
    if owner == nil or questConfig == nil then return nil, false end
    local byConfig = STATUS_CACHE[owner]
    if byConfig == nil then
        byConfig = setmetatable({}, { __mode = "k" })
        STATUS_CACHE[owner] = byConfig
    end
    local byPlayer = byConfig[questConfig]
    if byPlayer == nil then
        byPlayer = {}
        byConfig[questConfig] = byPlayer
    end
    local playerKey = tostring(self.options.playerID or "unknown")
    local cached = byPlayer[playerKey]
    if cached ~= nil and cached.count == #self.records then
        return cached.statuses, cached.ready == true
    end
    local entry = { statuses = {}, count = #self.records, ready = false }
    byPlayer[playerKey] = entry
    self.statusCacheEntry = entry
    return entry.statuses, false
end

function QuestPage:StopAsyncStatusScan()
    if self.scanRunning then
        self.scanRunning = false
        FrameBudget.Release(self)
        Event.Logic.Unsubscribe(SCAN_EVENT)
    end
    if self.loadingState ~= nil then
        self.loadingState:Destroy()
        self.loadingState = nil
    end
end

-- Populate quest statuses in small per-tick slices so opening Quests never freezes the game.
function QuestPage:StartAsyncStatusScan()
    self:StopAsyncStatusScan()
    local total = #self.records
    self.statusCache = self.statusCache or {}
    self.loadingState = LoadingState.new(self.workspace, {
        x = 0,
        y = 0,
        width = self.workspace.width,
        height = self.workspace.height,
        title = "Loading quests...",
        detail = "0 / " .. tostring(total),
        backdrop = true,
    })
    self.loadingState:SetProgress(0, total)
    local cursor = 1
    self.scanRunning = true
    FrameBudget.Acquire(self)
    Event.Logic.Unsubscribe(SCAN_EVENT)
    Event.Logic.Subscribe(SCAN_EVENT, function()
        if not self.scanRunning or self.root == nil then return end
        if self.options.isVisible ~= nil and not self.options.isVisible() then return end
        local budget = FrameBudget.Scale(SCAN_BATCH, 6)
        if budget == 0 then return end
        local last = math.min(total, cursor + budget - 1)
        while cursor <= last do
            local quest = self.records[cursor]
            if self.statusCache[quest.id] == nil then
                self.statusCache[quest.id] = QuestRequirements.Status(quest.id)
            end
            cursor = cursor + 1
        end
        if cursor <= total then
            if self.loadingState ~= nil then
                self.loadingState:SetProgress(cursor - 1, total)
            end
            return
        end
        self.statusCacheReady = true
        if self.statusCacheEntry ~= nil then self.statusCacheEntry.ready = true end
        self:StopAsyncStatusScan()
        self:RebuildList(false)
        self:RebuildDetail()
    end)
end

-- Create the quest-type filters once for this page.
function QuestPage:RefreshTypeChoices()
    if self.typeChoices ~= nil then return end
    local selectedTypes = {}
    if self.showMiniquests then selectedTypes[#selectedTypes + 1] = "miniquests" end
    if self.showSeasonalQuests then selectedTypes[#selectedTypes + 1] = "seasonal" end
    local choices = {
        { text = "Show mini quests", value = "miniquests" },
        { text = "Show seasonal quests", value = "seasonal" },
    }
    self.typeChoices = prettyui.CheckboxButton.new(self.filterSheet, choices, {
        categoryID = "auto",
        x = 8,
        y = 120,
        width = FILTER_SHEET_WIDTH - 16,
        selectedValues = selectedTypes,
        selectionCursor = false,
        onChange = function(control)
            self.showMiniquests = control:IsSelected("miniquests")
            self.showSeasonalQuests = control:IsSelected("seasonal")
            self:RebuildList(true)
            self.options.onFilterChange(self.statusFilter, self.showMiniquests, self.showSeasonalQuests)
        end,
    })
    self:LayoutFilterChoices()
end

-- Place Requirements met immediately after the visible quest-type choices.
function QuestPage:LayoutFilterChoices()
    if self.requirementsChoice == nil then return end
    local y = self.typeChoices.root.y + self.typeChoices.root.height
    self.requirementsChoice.root:SetPos(8, y)
    local height = y + self.requirementsChoice.root.height + 10
    self.filterSheet:SetSize(FILTER_SHEET_WIDTH, height)
    self.filterBorder:SetSize(FILTER_SHEET_WIDTH, height)
    self.filterBackground:SetSize(FILTER_SHEET_WIDTH - 2, height - 2)
end

function QuestPage:RebuildList(preserveScroll, revealSelected)
    self:RefreshTypeChoices()
    local previousY = preserveScroll
            and self.sidebarList ~= nil
            and self.sidebarList:GetScrollPosition()
        or 0
    if self.sidebarList ~= nil then self.sidebarList:Destroy() end
    self.sidebarList = nil
    if self.emptySidebarText ~= nil then self.emptySidebarText:Destroy() end
    self.emptySidebarText = nil

    local height = math.max(120, self.root.height - LIST_TOP)
    local visible, needle = {}, UI.Lower(self.search)
    -- Share live reads within this rebuild, and discard them before the next one.
    local levels, finished = {}, {}
    local statuses = (self.options.deferCollections and self.statusCache) or {}
    local function questStatus(questID)
        local status = statuses[questID]
        if status == nil then
            status = QuestRequirements.Status(questID)
            statuses[questID] = status
        end
        finished[questID] = status == "complete"
        return status
    end
    local requirementOptions = {
        playerLevel = function(skillID)
            if levels[skillID] == nil then levels[skillID] = SkillIcons.PlayerLevel(skillID) or false end
            return levels[skillID] ~= false and levels[skillID] or nil
        end,
        isFinished = function(questID)
            if finished[questID] == nil then finished[questID] = questStatus(questID) == "complete" end
            return finished[questID]
        end,
    }
    for _, quest in ipairs(self.records) do
        local searchMatches = needle == ""
            or string.find(self.searchNames[quest], needle, 1, true) ~= nil
        local typeMatches = (self.showMiniquests or not quest.isMiniquest)
            and (self.showSeasonalQuests or not quest.isSeasonalQuest)
        if searchMatches and typeMatches then
            local status = questStatus(quest.id)
            local statusMatches = self.statusFilter == "all"
                or self.statusFilter == "completed" and status == "complete"
                or self.statusFilter == "incomplete" and status ~= "complete"
            if statusMatches
                and (not self.requirementsMet
                    or QuestRequirements.RequirementsMet(quest, self.byID, requirementOptions)) then
                visible[#visible + 1] = { quest = quest, status = status }
            end
        end
    end
    table.sort(visible, function(left, right)
        if self.sortBy == "release" then
            local leftID = tonumber(left.quest.id) or math.huge
            local rightID = tonumber(right.quest.id) or math.huge
            if leftID ~= rightID then return leftID < rightID end
        elseif self.sortBy == "status" then
            local leftOrder = QuestRequirements.STATUS_ORDER[left.status] or math.huge
            local rightOrder = QuestRequirements.STATUS_ORDER[right.status] or math.huge
            if leftOrder ~= rightOrder then return leftOrder < rightOrder end
        end
        return self.searchNames[left.quest] < self.searchNames[right.quest]
    end)
    local entries = {}
    for _, entry in ipairs(visible) do
        entries[#entries + 1] = {
            id = entry.quest.id,
            label = entry.quest.name,
            complete = entry.status == "complete",
            textColour = QUEST_STATUS_COLOURS[entry.status],
        }
    end
    self.sidebarList = SidebarList.new(self.root, {
        x = 0,
        y = LIST_TOP,
        width = SIDEBAR_WIDTH,
        height = height,
        entries = entries,
        selected = self.selectedID,
        scrollY = previousY,
        onSelect = function(questID) self:SelectQuest(questID, "reset") end,
    })
    if #visible == 0 then
        self.emptySidebarText = text(
            self.root,
            "No quests match.",
            12,
            LIST_TOP + 8,
            SIDEBAR_WIDTH - 24,
            30,
            { colour = 0xC9BEA4FF }
        )
        self.emptySidebarText:MoveToFront()
    end
    if revealSelected and self.selectedID ~= nil then
        self.sidebarList:Reveal(self.selectedID, true)
    end
    if self.filterOpen then self.filterSheet:MoveToFront() end
end

-- Only offer native menu actions for a hovered row in the visible logs window.
function QuestPage:AddMiniMenuEntries(event)
    local menu = event and event.miniMenu
    if self.root == nil or self.root.hidden or self.filterOpen or self.sidebarList == nil or menu == nil
        or type(menu.Add) ~= "function" then return false end
    if self.options.isVisible ~= nil and not self.options.isVisible() then return false end
    local questID
    for _, row in ipairs(self.sidebarList.list.rows or {}) do
        local hovered = row.root.isMouseOver
        if type(hovered) == "function" then hovered = hovered(row.root) end
        if hovered == true then questID = row.entry.id; break end
    end
    if questID == nil then
        for _, entry in ipairs(self.detailView.orderEntries or {}) do
            local hovered = entry.root.isMouseOver
            if type(hovered) == "function" then hovered = hovered(entry.root) end
            if hovered == true then questID = entry.questID; break end
        end
    end
    if questID == nil then return false end
    menu:Add("View quest requirements", function()
        if self.root ~= nil then self:SelectQuest(questID, "reset") end
    end)
    -- Keep Cancel behind the quest action in native menus.
    if type(menu.Swap) == "function" then
        for index, entry in ipairs(menu.entries or {}) do
            if entry.verbText == "Cancel" then
                for current = index, 2, -1 do menu:Swap(current, current - 1) end
                break
            end
        end
    end
    return true
end

function QuestPage:SelectQuest(questID, navigation)
    local selectedID = tonumber(questID)
    if selectedID == nil or self.byID[selectedID] == nil or self.selectedID == selectedID then
        return
    end
    if navigation == "reset" then
        self.history = {}
    elseif navigation == "push" and self.selectedID ~= nil then
        self.history[#self.history + 1] = self.selectedID
        if #self.history > 10 then table.remove(self.history, 1) end
    end
    self.selectedID = selectedID
    local clearSearch = navigation == "push" or navigation == "back"
    if clearSearch and self.search ~= "" then
        self.search = ""
        self.searchField:SetText("", false)
    end
    self.searchDirty = false
    self.options.onStateChange(self.selectedID, self.search, true)
    if clearSearch then
        self:RebuildList(false, true)
    elseif self.sidebarList ~= nil then
        self.sidebarList:Select(self.selectedID)
        self.sidebarList:Reveal(self.selectedID, true)
    end
    self:RebuildDetail()
end

-- Return to the quest list
function QuestPage:GoBack()
    local previousID = table.remove(self.history)
    if previousID ~= nil then self:SelectQuest(previousID, "back") end
end

function QuestPage:SetCumulativeRequirements(enabled)
    local value = enabled ~= false
    if self.useCumulativeRequirements == value then return end
    self.useCumulativeRequirements = value
    self:RebuildDetail()
end

function QuestPage:SetOrderView(value)
    local normalized = value == "tree" and "tree" or "linear"
    if self.orderView == normalized then return end
    self.orderView = normalized
    self:RebuildDetail()
end

function QuestPage:RebuildDetail()
    local quest = self.byID[self.selectedID]
    if quest == nil then
        self.detailView:RenderEmpty("No quest data was supplied by the manifest.")
        return
    end
    local state = QuestRequirements.DetailState(quest, self.byID, {
        cumulativeRequirements = self.useCumulativeRequirements,
        orderView = self.orderView,
        playerLevel = SkillIcons.PlayerLevel,
        requirementFilter = self.requirementFilter,
    })
    self.detailView:Render(state, {
        selectedID = self.selectedID,
        previousQuest = self.byID[self.history[#self.history]],
    })
end

function QuestPage:Destroy()
    self:StopAsyncStatusScan()
    if Event ~= nil and Event.MiniMenuReady ~= nil then Event.MiniMenuReady.Unsubscribe(MENU_EVENT) end
    if self.searchDirty then
        self.searchDirty = false
        self.options.onStateChange(self.selectedID, self.search, true)
    end
    if self.sidebarList ~= nil then self.sidebarList:Destroy() end
    if self.emptySidebarText ~= nil then self.emptySidebarText:Destroy() end
    if self.statusCombo ~= nil then self.statusCombo:Destroy() end
    if self.typeChoices ~= nil then self.typeChoices:Destroy() end
    if self.requirementsChoice ~= nil then self.requirementsChoice:Destroy() end
    if self.sortCombo ~= nil then self.sortCombo:Destroy() end
    if self.filterButton ~= nil then self.filterButton:Destroy() end
    if self.detailView ~= nil then self.detailView:Destroy() end
    self.statusCombo = nil
    self.typeChoices = nil
    self.requirementsChoice = nil
    self.sortCombo = nil
    self.filterButton = nil
    self.detailView = nil
    self.filterSheet = nil
    if self.root ~= nil then self.root:Destroy() end
    self.root = nil
end

return QuestPage
