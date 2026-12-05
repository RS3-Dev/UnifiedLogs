-- Show a cape's requirements list with search, completion filters, and a detail guide panel
local UI = require("Resources/Shared/ui/components")
local ProgressStyle = require("Resources/Shared/ui/progress_style")
local CapeRequirements = require("Resources/Features/achievements/cape_requirements")
local AchievementGuidePanel = require("Resources/Features/achievements/achievement_guide_panel")
local LoadingState = require("Resources/Shared/ui/loading_state")
local VirtualPool = require("Resources/Shared/ui/virtual_pool")

local CapeRequirementsView = {}
CapeRequirementsView.__index = CapeRequirementsView

local ROW_HEIGHT, HEADER_HEIGHT, GROUP_HEIGHT = 42, 32, 32
local GOLD, MUTED, ROW_SELECTED = 0xF2C66DFF, 0x928776FF, 0x30281DFF
local SCROLLBAR_GUTTER = 18
local FILTER_ALL, FILTER_INCOMPLETE, FILTER_UNBLOCKED = 0, 1, 2
local FILTER_ENTRIES = {
    { label = "Show all", id = FILTER_ALL, order = FILTER_ALL },
    { label = "Show incomplete", id = FILTER_INCOMPLETE, order = FILTER_INCOMPLETE },
    { label = "Show Unblocked", id = FILTER_UNBLOCKED, order = FILTER_UNBLOCKED },
}
local setVisible = VirtualPool.SetVisible

local function filterMode(entryID)
    entryID = tonumber(entryID)
    return entryID == FILTER_INCOMPLETE and "incomplete" or entryID == FILTER_UNBLOCKED and "unblocked" or "all"
end

local function filterEntryID(mode)
    return mode == "incomplete" and FILTER_INCOMPLETE or mode == "unblocked" and FILTER_UNBLOCKED or FILTER_ALL
end

local function normalizedFilterMode(mode)
    return (mode == "incomplete" or mode == "unblocked") and mode or "all"
end

local function visibleRowWidth(scroll)
    return math.max(240, math.min(scroll.content.width, scroll.width - SCROLLBAR_GUTTER))
end

local function hideSlot(slot)
    for key, component in pairs(slot) do
        if key ~= "branches" and key ~= "row" and key ~= "drawState" then setVisible(component, false) end
    end
    for _, component in ipairs(slot.branches) do setVisible(component, false) end
    slot.row = nil
end

function CapeRequirementsView.new(parent, options)
    local self = setmetatable({ options = options, rowPool = {}, static = {} }, CapeRequirementsView)
    self.root = UI.ContentLayer(parent)
    self.root:SetPos(options.x or 0, options.y or 0)
    self.root:SetSize(options.width, options.height)
    self.root.clickthrough = true
    self:Build()
    return self
end

function CapeRequirementsView:Remember(component)
    self.static[#self.static + 1] = component
    return component
end

-- Create one reusable requirement row slot (background, tree connectors, title, checkmark)
function CapeRequirementsView:CreateRowSlot()
    local parent = UI.NewComponent(ui.Layer, self.scroll.content)
    parent.clickthrough = true
    local slot = {
        root = parent,
        background = UI.NewComponent(ui.Rectangle, parent),
        wedge = UI.NewComponent(ui.Rectangle, parent),
        number = UI.NewComponent(ui.Text, parent),
        name = UI.NewComponent(ui.Text, parent),
        description = UI.NewComponent(ui.Text, parent),
        mark = ProgressStyle.CompletionMark(parent, 0, 0, false),
        divider = UI.NewComponent(ui.Rectangle, parent),
        branches = {},
    }
    slot.background.clickthrough = false
    slot.background:Subscribe(ui.Hook.ONCLICK, function()
        if slot.row ~= nil then self:OpenGuide(slot.row.node) end
        return false
    end)
    UI.ForwardScrollWheel(slot.background, self.scroll)
    self.rowPool[#self.rowPool + 1] = slot
    return slot
end

function CapeRequirementsView:Branch(slot, index)
    while #slot.branches < index do
        slot.branches[#slot.branches + 1] = UI.NewComponent(ui.Rectangle, slot.root)
    end
    return slot.branches[index]
end

function CapeRequirementsView:RenderRow(slot, row, rowIndex)
    slot.row = row
    local node, width = row.node, self.rowWidth
    slot.root:SetPos(0, (rowIndex - 1) * ROW_HEIGHT)
    slot.root:SetSize(width, ROW_HEIGHT)
    slot.root.hidden = false
    local complete = node.complete == true
    UI.BindRectangle(slot.background, 0, 0, width, ROW_HEIGHT,
        self.selectedKey == node.key and ROW_SELECTED or ProgressStyle.RowColour(rowIndex))
    slot.background.clickthrough = false
    UI.BindRectangle(slot.divider, 0, ROW_HEIGHT - 1, width, 1, ProgressStyle.ROW_DIVIDER)
    setVisible(slot.wedge, complete)
    if complete then
        UI.BindRectangle(slot.wedge, 1, 1, ProgressStyle.COMPLETE_WEDGE_WIDTH, ROW_HEIGHT - 2,
            ProgressStyle.COMPLETE_WEDGE)
        slot.wedge:MoveToFront()
    end

    local labelX = 50
    if self.orderView == "tree" then
        local depth, branchGap, branchIndex = math.min(22, math.max(0, tonumber(row.depth) or 0)), 16, 0
        for level = 1, depth - 1 do
            if row.continuations[level] == true then
                branchIndex = branchIndex + 1
                UI.BindRectangle(self:Branch(slot, branchIndex), 16 + (level - 1) * branchGap, 0,
                    1, ROW_HEIGHT, ProgressStyle.GROUP_BORDER)
            end
        end
        if depth > 0 then
            local branchX, half = 16 + (depth - 1) * branchGap, math.floor(ROW_HEIGHT / 2)
            branchIndex = branchIndex + 1
            UI.BindRectangle(self:Branch(slot, branchIndex), branchX, 0,
                1, row.isLast and half + 1 or ROW_HEIGHT, ProgressStyle.GROUP_BORDER)
            branchIndex = branchIndex + 1
            UI.BindRectangle(self:Branch(slot, branchIndex), branchX, half, 10, 1, ProgressStyle.GROUP_BORDER)
        end
        for index = branchIndex + 1, #slot.branches do setVisible(slot.branches[index], false) end
        setVisible(slot.number, false)
        labelX = 12 + depth * branchGap
    else
        for _, branch in ipairs(slot.branches) do setVisible(branch, false) end
        UI.BindText(slot.number, tostring(rowIndex), 8, 0, 34, ROW_HEIGHT, {
            font = id.Font.MUSEO_SANS_13PT_BOLD, colour = GOLD, alignHorizontal = ui.AlignMode.CENTRE,
        })
    end

    local rightInset = 40
    local description = tostring(node.description or "")
    if (node.runeScore or 0) > 0 then description = tostring(node.runeScore) .. " RuneScore  |  " .. description end
    UI.BindText(slot.name, node.name, labelX, 0, width - labelX - rightInset, description ~= "" and 23 or ROW_HEIGHT, {
        font = id.Font.MUSEO_SANS_13PT_BOLD,
        colour = complete and ProgressStyle.TEXT_COMPLETE or ProgressStyle.TEXT_NORMAL,
        alignVertical = ui.AlignMode.CENTRE,
    })
    setVisible(slot.description, description ~= "")
    if description ~= "" then
        UI.BindText(slot.description, description, labelX, 21, width - labelX - rightInset, 18, {
            font = id.Font.MUSEO_SANS_11PT_REGULAR, colour = MUTED, alignVertical = ui.AlignMode.CENTRE,
        })
    end
    ProgressStyle.PositionCompletionMark(slot.mark, width - 26, math.floor((ROW_HEIGHT - 14) / 2))
    ProgressStyle.SetCompletionMark(slot.mark, complete)
    if row.node.loaded == false then slot.mark.hidden = true end
    slot.mark:MoveToFront()
end

function CapeRequirementsView:CloseGuide()
    if self.guidePanel ~= nil then self.guidePanel:Destroy(); self.guidePanel = nil end
    self.selectedKey = nil
    if self.scroll ~= nil then
        self.scroll:SetSize(self.root.width, self.scroll.height)
        self.rowWidth = visibleRowWidth(self.scroll)
        self:RefreshRows()
    end
end

function CapeRequirementsView:OpenGuide(node)
    local guide = CapeRequirements.Guide(node, { defer = true })
    if guide == nil then return end
    if self.guidePanel ~= nil then self.guidePanel:Destroy() end
    self.selectedKey = node.key
    local panelWidth = math.floor(self.root.width * 0.38)
    local listWidth = self.root.width - panelWidth
    self.scroll:SetSize(listWidth, self.scroll.height)
    self.rowWidth = visibleRowWidth(self.scroll)
    self.guidePanel = AchievementGuidePanel.new(self.root, guide, {
        x = listWidth, y = self.scroll.root.y, width = panelWidth, height = self.scroll.height,
        onClose = function() self:CloseGuide() end, isVisible = self.options.isVisible,
    })
    self:RefreshRows()
end

function CapeRequirementsView:ApplyFilters(preserveScroll)
    local source = CapeRequirements.Rows(self.data, self.orderView)
    self.pending = false
    for _, row in ipairs(source) do if row.node.loaded == false then self.pending = true; break end end
    self.rows = CapeRequirements.FilterRows(source, self.filterMode, self.search)
    self.filteredComplete, self.filteredTotal = 0, #self.rows
    for _, row in ipairs(self.rows) do
        if row.node.complete == true then self.filteredComplete = self.filteredComplete + 1 end
    end
    self:UpdateSummary()
    if self.scroll == nil then return end
    local previousY = preserveScroll and self.scroll.scrollY or 0
    self.updating = true
    self.scroll:SetContentHeight(math.max(self.scroll.height, #self.rows * ROW_HEIGHT))
    self.scroll:SetScrollPosition(previousY)
    self.updating = false
    self:RefreshRows()
end

function CapeRequirementsView:RefreshProgress()
    if self.data == nil then return end
    if self.filterMode ~= "all" or self.search ~= "" or self.rows == nil then
        self:ApplyFilters(true)
        return
    end
    local pending, complete = false, 0
    for _, row in ipairs(self.rows) do
        if row.node.loaded == false then pending = true end
        if row.node.complete == true then complete = complete + 1 end
    end
    self.pending, self.filteredComplete, self.filteredTotal = pending, complete, #self.rows
    self:UpdateSummary()
    self:RefreshRows()
end

function CapeRequirementsView:UpdateSummary()
    if self.summaryText == nil then return end
    self.summaryText.content = self.pending and "Loading..."
        or (tostring(self.filteredComplete or 0) .. " / " .. tostring(self.filteredTotal or 0))
    self.summaryText.rgba = self.filteredTotal > 0 and self.filteredComplete >= self.filteredTotal
        and ProgressStyle.PROGRESS_COMPLETE or ProgressStyle.PROGRESS_ACTIVE
end

function CapeRequirementsView:SetFilterMode(mode, preserveScroll)
    self.filterMode = normalizedFilterMode(mode)
    self:ApplyFilters(preserveScroll)
end

function CapeRequirementsView:SetSearch(value, preserveScroll)
    self.search = tostring(value or "")
    self:ApplyFilters(preserveScroll)
end

function CapeRequirementsView:RefreshRows()
    if self.scroll == nil then return end
    local first = math.max(1, math.floor(self.scroll.scrollY / ROW_HEIGHT) + 1)
    local last = math.min(#self.rows, math.ceil((self.scroll.scrollY + self.scroll.height) / ROW_HEIGHT) + 1)
    local needed = math.max(0, last - first + 1)
    VirtualPool.Ensure(self.rowPool, needed, function() return self:CreateRowSlot() end)
    for index = needed + 1, #self.rowPool do hideSlot(self.rowPool[index]) end
    for poolIndex = 1, needed do
        local rowIndex = first + poolIndex - 1
        local slot, row = self.rowPool[poolIndex], self.rows[rowIndex]
        local prev = slot.drawState or {}
        if slot.row ~= row or prev.complete ~= row.node.complete or prev.loaded ~= row.node.loaded
            or prev.width ~= self.rowWidth or prev.selected ~= self.selectedKey or prev.index ~= rowIndex then
            hideSlot(slot)
            self:RenderRow(slot, row, rowIndex)
            slot.drawState = {
                complete = row.node.complete, loaded = row.node.loaded,
                width = self.rowWidth, selected = self.selectedKey, index = rowIndex,
            }
        end
    end
    if self.options.snapshot and self.options.snapshot.deferred then
        local visible = {}
        for rowIndex = first, last do visible[#visible + 1] = self.rows[rowIndex].node end
        self.options.snapshot.visible = visible
        if self.options.snapshot.Wake then self.options.snapshot:Wake() end
    end
end

function CapeRequirementsView:BuildUnavailable()
    self:Remember(UI.Text(self.root, string.upper(self.options.cape.name), 12, 0, self.root.width - 24, 30, {
        font = id.Font.CINZEL_18PT_BOLD, colour = GOLD,
    }))
    self:Remember(UI.Text(self.root, "Achievement data is unavailable in the current client.",
        14, 46, self.root.width - 28, 26, { colour = MUTED }))
end

function CapeRequirementsView:Build()
    if self.options.asyncBuild then
        self.loadingState = LoadingState.new(self.root, {
            x = 0, y = 0, width = self.root.width, height = self.root.height,
            title = "Loading " .. tostring(self.options.cape and self.options.cape.name or "requirements") .. "...",
            detail = "Scanning achievements", backdrop = false,
        })
        self.graphBuilder = CapeRequirements.BuildAsync(self.options.cape, self.options.snapshot, {
            isVisible = self.options.isVisible,
            onProgress = function(visited)
                if self.loadingState ~= nil then
                    self.loadingState:SetMessage(nil, "Scanned " .. tostring(visited) .. " achievements...")
                end
            end,
            onComplete = function(data)
                self.graphBuilder = nil
                if self.loadingState ~= nil then self.loadingState:Destroy(); self.loadingState = nil end
                if self.root ~= nil then self:FinishBuild(data) end
            end,
            onError = function()
                self.graphBuilder = nil
                if self.loadingState ~= nil then
                    self.loadingState:SetError("Unable to load achievement requirements.")
                end
            end,
        })
        return
    end
    self:FinishBuild(CapeRequirements.Build(self.options.cape, self.options.snapshot))
end

function CapeRequirementsView:FinishBuild(data)
    self.data = data
    if self.data == nil then self:BuildUnavailable(); return end

    self.orderView = self.options.orderView == "tree" and "tree" or "linear"
    self.filterMode = normalizedFilterMode(self.options.filterMode)
    self.search = tostring(self.options.search or "")
    self:ApplyFilters(false)
    local width, height = self.root.width, self.root.height
    self:Remember(UI.Text(self.root, string.upper(self.options.cape.name), 12, 0, width - 210, 30, {
        font = id.Font.CINZEL_18PT_BOLD, colour = GOLD,
    }))
    self.summaryText = self:Remember(UI.Text(self.root, "", width - 196, 0, 184, 30, {
        font = id.Font.MUSEO_SANS_13PT_BOLD, colour = ProgressStyle.PROGRESS_ACTIVE,
        alignHorizontal = ui.AlignMode.BOTTOMRIGHT,
    }))
    self:UpdateSummary()
    local groupY = HEADER_HEIGHT
    self:Remember(UI.Rectangle(self.root, 0, groupY, width, GROUP_HEIGHT, ProgressStyle.GROUP_BACKGROUND)):MoveToBack()
    self:Remember(UI.Rectangle(self.root, 0, groupY + GROUP_HEIGHT - 1, width, 1, ProgressStyle.GROUP_DIVIDER))
    self.searchField = self:Remember(prettyui.TextField.new(self.root, {
        categoryID = "auto", x = 8, y = groupY + 2, width = width - 206, height = GROUP_HEIGHT - 4,
        text = self.search, placeholder = "Search requirements...", maxLength = 80,
        onChange = function(_, reason, content)
            local value, persist = tostring(content or ""), reason == ui.InputFieldActionResult.SUBMIT
            if value == self.search then
                if persist then self.options.onSearchChange(value, true) end
                return
            end
            self:SetSearch(value, false)
            self.options.onSearchChange(value, persist)
        end,
    }))
    local ComboBox = prettyui.OrderedComboBox or prettyui.ComboBox
    self.filterCombo = self:Remember(ComboBox.new(self.root, {
        categoryID = "auto", x = width - 190, y = groupY + 2, width = 178, height = GROUP_HEIGHT - 4,
        entries = FILTER_ENTRIES, selectedID = filterEntryID(self.filterMode),
        onChange = function(_, entryID)
            local selectedMode = filterMode(entryID)
            if selectedMode == self.filterMode then return end
            self:SetFilterMode(selectedMode, false)
            self.options.onFilterChange(selectedMode)
        end,
    }))

    local scrollY = groupY + GROUP_HEIGHT
    local scrollHeight = math.max(80, height - scrollY)
    self.scroll = prettyui.SimpleView.new(self.root, {
        categoryID = "auto", x = 0, y = scrollY, width = width, height = scrollHeight,
        contentHeight = math.max(scrollHeight, #self.rows * ROW_HEIGHT), scrollable = true, scrollStep = ROW_HEIGHT,
    })
    self.rowWidth = visibleRowWidth(self.scroll)
    self.layoutHandler = function() if not self.updating then self:RefreshRows() end end
    self.scroll.onLayout = self.layoutHandler
    self:RefreshRows()
end

function CapeRequirementsView:Destroy()
    if self.graphBuilder ~= nil then self.graphBuilder:Stop(); self.graphBuilder = nil end
    if self.loadingState ~= nil then self.loadingState:Destroy(); self.loadingState = nil end
    if self.guidePanel ~= nil then self.guidePanel:Destroy(); self.guidePanel = nil end
    if self.scroll ~= nil then
        if self.scroll.onLayout == self.layoutHandler then self.scroll.onLayout = nil end
        self.scroll:Destroy()
        self.scroll = nil
    end
    for _, component in ipairs(self.static) do component:Destroy() end
    self.static, self.rowPool, self.filterCombo, self.searchField = {}, {}, nil, nil
    if self.root ~= nil then self.root:Destroy(); self.root = nil end
end

return CapeRequirementsView
