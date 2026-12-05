-- Show boss drop logs, kill counts, and personal-best record tables
local CollectionEntries = require("Resources/Shared/collections/collection_entries")
local UI = require("Resources/Shared/ui/components")
local GameData = require("Resources/Lib/game_data")
local NumberFormat = require("Resources/Lib/number_format")
local ItemGrid = require("Resources/Shared/ui/item_grid")
local CollectionGroupPanel = require("Resources/Shared/ui/collection_group_panel")
local ProgressStyle = require("Resources/Shared/ui/progress_style")
local ScrollableItemList = require("Resources/Shared/ui/scrollable_item_list")
local Preparer = require("Resources/Shared/collections/collection_preparer")
local LoadingState = require("Resources/Shared/ui/loading_state")

local BossDropsTab = {}
BossDropsTab.__index = BossDropsTab

local HEADER_HEIGHT, GROUP_HEIGHT = 38, ProgressStyle.GROUP_HEIGHT
local SLOT_SIZE, SLOT_GAP = 40, 4
local QUANTITY_MODE = ui.ObjectQuantityDisplayMode.ALWAYS or 2
local KILL_COUNT_ICON_SIZE, KILL_COUNT_ICON_GAP, KILL_COUNT_SEPARATOR_GAP = 20, 4, 10
local KILL_COUNT_ICON_SPRITES = {
    KC = "AIF_BOSS_SLAYER_ICONS_0",
    NM = "AIF_BOSS_SLAYER_ICONS_0",
    HM = "AIF_BOSS_SLAYER_ICONS_1",
}

local function measureBoldWidth(text)
    local font = config ~= nil and config.Font ~= nil and config.Font.MUSEO_SANS_13PT_BOLD or nil
    if font ~= nil and font.GetStringWidth ~= nil then
        local ok, width = pcall(font.GetStringWidth, font, text, false)
        if ok and type(width) == "number" then return math.ceil(width) end
    end
    return #text * 8
end

local function killCountSpriteID(label)
    local spriteName = KILL_COUNT_ICON_SPRITES[label]
    return spriteName ~= nil and GameData.SpriteID(nil, spriteName) or nil
end

local function formatTime(value, tickSeconds)
    local ticks = tonumber(value)
    if ticks == nil or ticks <= 0 then return "--" end
    local seconds = ticks * tickSeconds
    local minutes = math.floor(seconds / 60)
    return string.format("%d:%04.1f", minutes, seconds - minutes * 60)
end

-- Format a boss kill time or metric value for display
local function formatMetric(progress, metric, tickSeconds)
    local kind = metric.kind
    if kind == "minutes_seconds" then
        local minutes = tonumber(progress:GetValue(metric.variable))
        local seconds = tonumber(progress:GetValue(metric.secondaryVariable))
        if minutes == nil and seconds == nil then return "--" end
        minutes = math.max(0, math.floor(minutes or 0))
        seconds = math.max(0, math.floor(seconds or 0))
        if minutes == 0 and seconds == 0 then return "--" end
        return string.format("%d:%02d", minutes + math.floor(seconds / 60), seconds % 60)
    end
    local value = progress:GetValue(metric.variable)
    if kind == "percent" then
        local numeric = tonumber(value)
        return numeric ~= nil and numeric >= 0 and tostring(math.floor(numeric)) .. "%" or "--"
    end
    return formatTime(value, tickSeconds)
end

local function formatCount(value)
    local numeric = tonumber(value)
    return numeric ~= nil and numeric >= 0 and NumberFormat.Integer(numeric) or "--"
end

local function metricColumns(records)
    local columns, seen = {}, {}
    for _, record in ipairs(records) do
        for _, metric in ipairs(type(record.metrics) == "table" and record.metrics or {}) do
            local label = tostring(metric.label or "Record")
            if not seen[label] then seen[label] = true; columns[#columns + 1] = label end
        end
    end
    return columns
end

local function findMetric(record, label)
    for _, metric in ipairs(type(record.metrics) == "table" and record.metrics or {}) do
        if tostring(metric.label or "Record") == label then return metric end
    end
    return nil
end

function BossDropsTab.new(parent, options)
    local self = setmetatable({}, BossDropsTab)
    self.options = options
    self.progress = self.options.progress
    self.tickSeconds = tonumber(self.options.tickSeconds) or 0.6
    self.grids = {}
    self.root = UI.ContentLayer(parent)
    self.root:SetPos(self.options.x or 0, self.options.y or 0)
    self.root:SetSize(self.options.width, self.options.height)
    self.root.clickthrough = true
    self.heading = UI.Text(self.root, "", 12, 2, math.max(180, self.root.width - 390), 28, {
        font = id.Font.CINZEL_18PT_BOLD, colour = 0xF2C66DFF,
    })
    self.killCountText = UI.Text(self.root, "", self.root.width - 264, 2, 246, 28, {
        font = id.Font.MUSEO_SANS_13PT_BOLD, colour = 0xF2C66DFF, alignHorizontal = ui.AlignMode.BOTTOMRIGHT,
    })
    self.summary = UI.Text(self.root, "0 / 0", self.root.width - 118, 2, 100, 28, {
        font = id.Font.MUSEO_SANS_13PT_BOLD, colour = 0xF2C66DFF, alignHorizontal = ui.AlignMode.BOTTOMRIGHT,
    })
    return self
end

function BossDropsTab:DestroyContent()
    if self.preparer then self.preparer:Stop(); self.preparer = nil end
    if self.loadingState ~= nil then self.loadingState:Destroy(); self.loadingState = nil end
    if self.itemLedger ~= nil then self.itemLedger:Destroy(); self.itemLedger = nil end
    for _, grid in ipairs(self.grids) do grid:Destroy() end
    self.grids = {}
    if self.scroll ~= nil then self.scroll:Destroy(); self.scroll = nil end
end

function BossDropsTab:UpdateLoadingOverlay()
    local show = self.preparer ~= nil and not self.preparer:HasVisiblePrepared()
    self.loadingState = LoadingState.Sync(self.loadingState, show, self.root, {
        x = 0, y = HEADER_HEIGHT, width = self.root.width,
        height = math.max(120, self.root.height - HEADER_HEIGHT),
        title = "Loading drops...", detail = "Reading collection progress",
    })
end

function BossDropsTab:PrepareGroup(group, showHeader)
    local cache = self.options.objectCache or self.objectCache or {}
    self.objectCache = cache
    return CollectionEntries.PrepareGroup(group.name, group.items, {
        getValue = function(name) return self.progress:GetValue(name) end,
        isCollected = function(entry, value) return self.progress:IsCollected(entry, value) end,
        resolveObject = function(name, entry, index)
            local object = cache[entry]
            if object == nil then object = GameData.CollectionObject(name, entry, index); cache[entry] = object end
            return object
        end,
        tooltip = GameData.CollectionTooltip,
        showHeader = showHeader,
        emptyText = self.options.emptyItemsText or "No collection-log items are mapped for this boss.",
    })
end

function BossDropsTab:RenderVirtualGroups(preparedGroups, rowWidth, previousY, preserveScroll)
    self.itemLedger = ScrollableItemList.new(self.scroll, {
        rowWidth = rowWidth, quantityMode = QUANTITY_MODE,
        emptyText = "No collection-log data matched this category.",
    })
    self.itemLedger:Update(preparedGroups, { preserveScroll = false })
    self.scroll:SetScrollPosition(preserveScroll and previousY or 0)
    self.itemLedger:Refresh()
end

-- Draw the personal-best record table above a boss's drop log
function BossDropsTab:RenderRecordMatrix(records, rowWidth, y)
    local columns = metricColumns(records)
    if #records == 0 or #columns == 0 then return y end
    local content, matrixTop = self.scroll.content, y
    local bossWidth = math.floor(rowWidth * (#columns >= 3 and 0.34 or 0.4))
    local metricWidth = math.floor((rowWidth - bossWidth) / #columns)

    UI.Rectangle(content, 0, y, rowWidth, GROUP_HEIGHT, ProgressStyle.GROUP_BACKGROUND)
    UI.Text(content, self.options.recordHeading or "BOSS", 12, y, bossWidth - 20, GROUP_HEIGHT, {
        font = id.Font.MUSEO_SANS_13PT_BOLD, colour = 0xF2C66DFF,
    })
    for columnIndex, label in ipairs(columns) do
        local x = bossWidth + (columnIndex - 1) * metricWidth
        local width = columnIndex == #columns and rowWidth - x or metricWidth
        UI.Text(content, string.upper(label), x + 10, y, width - 20, GROUP_HEIGHT, {
            font = id.Font.MUSEO_SANS_13PT_BOLD, colour = 0xF2C66DFF,
        })
    end
    UI.Rectangle(content, 0, y + GROUP_HEIGHT - 1, rowWidth, 1, ProgressStyle.GROUP_DIVIDER)
    y = y + GROUP_HEIGHT

    for index, record in ipairs(records) do
        UI.Rectangle(content, 0, y, rowWidth, GROUP_HEIGHT, ProgressStyle.RowColour(index))
        UI.Text(content, record.name, 10, y, bossWidth - 20, GROUP_HEIGHT, {
            font = id.Font.MUSEO_SANS_13PT_BOLD, colour = 0xC9BEA4FF,
        })
        for columnIndex, label in ipairs(columns) do
            local x = bossWidth + (columnIndex - 1) * metricWidth
            local width = columnIndex == #columns and rowWidth - x or metricWidth
            UI.Rectangle(content, x, y, 1, GROUP_HEIGHT, ProgressStyle.GROUP_DIVIDER)
            local metric = findMetric(record, label)
            local display = metric ~= nil and formatMetric(self.progress, metric, self.tickSeconds) or "--"
            UI.Text(content, display, x + 10, y, width - 20, GROUP_HEIGHT, {
                font = id.Font.MUSEO_SANS_13PT_BOLD, colour = metric ~= nil and 0xF2C66DFF or 0x756B5DFF,
            })
        end
        UI.Rectangle(content, 0, y + GROUP_HEIGHT - 1, rowWidth, 1, ProgressStyle.ROW_DIVIDER)
        y = y + GROUP_HEIGHT
    end
    ProgressStyle.Frame(content, 0, matrixTop, rowWidth, y - matrixTop)
    return y
end

function BossDropsTab:DestroyKillCountDisplay()
    if self.killCountLayer ~= nil then self.killCountLayer:Destroy() end
    self.killCountLayer, self.killCountItems = nil, nil
end

-- Display normal/hard mode kill counts next to the boss heading
function BossDropsTab:RenderKillCounts(metrics)
    self:DestroyKillCountDisplay()
    local items, summaries, hasIcon = {}, {}, false
    for _, metric in ipairs(metrics) do
        local label = tostring(metric.label or "KC")
        local countText = formatCount(self.progress:GetValue(metric.variable))
        local spriteID = killCountSpriteID(label)
        if spriteID ~= nil then hasIcon = true end
        items[#items + 1] = { label = label, countText = countText, spriteID = spriteID }
        summaries[#summaries + 1] = label .. " " .. countText
    end
    if #items == 0 or not hasIcon then
        self.killCountText.content = table.concat(summaries, "  |  ")
        self.killCountText.hidden = false
        return
    end

    self.killCountText.content, self.killCountText.hidden = "", true
    local layer = UI.NewComponent(ui.Layer, self.root)
    layer:SetPos(0, 2)
    layer:SetSize(self.root.width, 28)
    layer.clickthrough = true
    self.killCountLayer, self.killCountItems = layer, {}

    local segments, totalWidth, sepWidth = {}, 0, measureBoldWidth("|")
    for index, item in ipairs(items) do
        if index > 1 then
            totalWidth = totalWidth + KILL_COUNT_SEPARATOR_GAP * 2 + sepWidth
            segments[#segments + 1] = { kind = "separator", width = sepWidth }
        end
        if item.spriteID ~= nil then
            local textWidth = measureBoldWidth(item.countText) + 2
            local width = KILL_COUNT_ICON_SIZE + KILL_COUNT_ICON_GAP + textWidth
            segments[#segments + 1] = {
                kind = "icon_metric", spriteID = item.spriteID, text = item.countText,
                textWidth = textWidth, width = width,
            }
            totalWidth = totalWidth + width
        else
            local text = item.label .. " " .. item.countText
            local textWidth = measureBoldWidth(text) + 2
            segments[#segments + 1] = { kind = "text_metric", text = text, width = textWidth }
            totalWidth = totalWidth + textWidth
        end
    end

    local x = self.root.width - 18 - totalWidth
    local iconY = math.floor((28 - KILL_COUNT_ICON_SIZE) / 2)
    for _, segment in ipairs(segments) do
        if segment.kind == "separator" then
            x = x + KILL_COUNT_SEPARATOR_GAP
            self.killCountItems[#self.killCountItems + 1] = UI.Text(layer, "|", x, 0, segment.width, 28, {
                font = id.Font.MUSEO_SANS_13PT_BOLD, colour = 0xF2C66DFF, alignHorizontal = ui.AlignMode.CENTRE,
            })
            x = x + segment.width + KILL_COUNT_SEPARATOR_GAP
        elseif segment.kind == "icon_metric" then
            local icon = UI.NewComponent(ui.Sprite, layer)
            icon:SetPos(x, iconY)
            icon:SetSize(KILL_COUNT_ICON_SIZE, KILL_COUNT_ICON_SIZE)
            icon.spriteID, icon.clickthrough = segment.spriteID, true
            local labelText = UI.Text(layer, segment.text, x + KILL_COUNT_ICON_SIZE + KILL_COUNT_ICON_GAP,
                0, segment.textWidth, 28, {
                    font = id.Font.MUSEO_SANS_13PT_BOLD, colour = 0xF2C66DFF, alignHorizontal = ui.AlignMode.TOPLEFT,
                })
            self.killCountItems[#self.killCountItems + 1] = icon
            self.killCountItems[#self.killCountItems + 1] = labelText
            x = x + segment.width
        else
            self.killCountItems[#self.killCountItems + 1] = UI.Text(layer, segment.text, x, 0, segment.width, 28, {
                font = id.Font.MUSEO_SANS_13PT_BOLD, colour = 0xF2C66DFF, alignHorizontal = ui.AlignMode.TOPLEFT,
            })
            x = x + segment.width
        end
    end
end

-- Rebuild the drop grid, kill counts, and personal bests for the selected boss
function BossDropsTab:Rebuild(categoryName, groups, preserveScroll)
    local aggregate = categoryName == (self.options.aggregateLabel or "All bosses")
    if self.options.deferCollections then self.progress.viewport = aggregate end
    local previousY = preserveScroll and self.scroll ~= nil and self.scroll.scrollY or 0
    self.heading.content = aggregate and (self.options.aggregateHeading or "All boss drops")
        or categoryName .. " " .. (self.options.itemLabel or "drops")
    local metrics = {}
    for _, group in ipairs(#groups == 1 and groups or {}) do
        for _, metric in ipairs(type(group.killCounts) == "table" and group.killCounts or {}) do
            metrics[#metrics + 1] = metric
        end
    end
    self:RenderKillCounts(metrics)
    if aggregate and self.options.deferCollections then
        self:RebuildDeferred(groups, preserveScroll)
        return
    end
    local preparedGroups, collectedTotal, itemTotal = {}, 0, 0
    for _, group in ipairs(groups) do
        local prepared = self:PrepareGroup(group, aggregate)
        preparedGroups[#preparedGroups + 1] = prepared
        collectedTotal, itemTotal = collectedTotal + prepared.collected, itemTotal + prepared.total
    end
    self.summary.content = tostring(collectedTotal) .. " / " .. tostring(itemTotal)
    self.summary.hidden = not aggregate

    if aggregate and self.itemLedger ~= nil then
        self.itemLedger:Update(preparedGroups, { preserveScroll = preserveScroll })
        return
    end
    self:DestroyContent()
    local scrollHeight = math.max(120, self.root.height - HEADER_HEIGHT)
    self.scroll = prettyui.SimpleView.new(self.root, {
        categoryID = "auto", x = 0, y = HEADER_HEIGHT, width = self.root.width,
        height = scrollHeight, contentHeight = scrollHeight, scrollStep = SLOT_SIZE + SLOT_GAP,
    })
    local rowWidth = math.max(300, self.root.width - 18)
    if aggregate then
        self:RenderVirtualGroups(preparedGroups, rowWidth, previousY, preserveScroll)
        return
    end
    local y, pageRecords = 0, {}
    if #groups > 1 then
        for _, group in ipairs(groups) do
            for _, record in ipairs(type(group.records) == "table" and group.records or {}) do
                pageRecords[#pageRecords + 1] = record
            end
        end
    end
    local hasPageMatrix = #pageRecords > 1
    if hasPageMatrix and self.options.showPersonalBests ~= false then
        y = self:RenderRecordMatrix(pageRecords, rowWidth, y) + 8
    end
    for groupIndex, group in ipairs(groups) do
        local prepared = preparedGroups[groupIndex]
        local collected, objects, states = prepared.collected, prepared.objects, prepared.states
        local records = hasPageMatrix and {} or (type(group.records) == "table" and group.records or {})
        if self.options.showPersonalBests ~= false then y = self:RenderRecordMatrix(records, rowWidth, y) end

        local groupComplete = #group.items > 0 and collected >= #group.items
        CollectionGroupPanel.Header(self.scroll.content, {
            x = 0, y = y, width = rowWidth,
            title = #records > 0 and (group.name .. " " .. (self.options.itemLabel or "drops")) or group.name,
            collected = collected, total = #group.items, complete = groupComplete, showProgress = true,
        })
        y = y + GROUP_HEIGHT

        local columns = math.max(1, math.floor((math.max(SLOT_SIZE, rowWidth - 24) + SLOT_GAP) / (SLOT_SIZE + SLOT_GAP)))
        local rows = math.ceil(#group.items / columns)
        local bodyHeight = rows > 0 and (8 + rows * SLOT_SIZE + math.max(0, rows - 1) * SLOT_GAP) or 40
        CollectionGroupPanel.Body(self.scroll.content, {
            x = 0, y = y, width = rowWidth, height = bodyHeight, complete = groupComplete, groupEnd = true,
        })
        if rows > 0 then
            for row = 1, rows do
                local first, last = (row - 1) * columns + 1, math.min(row * columns, #group.items)
                local rowObjects = {}
                for index = first, last do rowObjects[#rowObjects + 1] = objects[index] end
                local grid = ItemGrid.new(self.scroll.content, rowObjects, {
                    x = 12, y = y + 4 + (row - 1) * (SLOT_SIZE + SLOT_GAP),
                    columns = #rowObjects, slotGap = SLOT_GAP, quantityMode = QUANTITY_MODE,
                    _allocationFresh = true, _onScrollWheel = self.scroll._onScrollWheel,
                })
                for index = first, last do
                    local slot = grid:GetSlot(index - first + 1)
                    if slot ~= nil then slot:SetDisabled(not states[index]) end
                end
                self.grids[#self.grids + 1] = grid
            end
        else
            UI.Text(self.scroll.content,
                self.options.emptyItemsText or "No collection-log items are mapped for this boss.",
                14, y, rowWidth - 28, bodyHeight, { colour = 0xC9BEA4FF })
        end
        y = y + bodyHeight + ProgressStyle.GROUP_GAP
    end
    if #groups == 0 then
        UI.Text(self.scroll.content, "No collection-log data matched this category.",
            14, 12, rowWidth - 28, 32, { colour = 0xC9BEA4FF })
        y = 56
    end
    self.scroll:SetContentHeight(math.max(scrollHeight, y))
    if preserveScroll then self.scroll:SetScrollPosition(previousY) end
end

-- Build the "All bosses" list right away and load item icons in small batches as you scroll
function BossDropsTab:RebuildDeferred(groups, preserveScroll)
    if self.preparer then self.preparer:Stop(); self.preparer = nil end
    if self.itemLedger == nil then
        self:DestroyContent()
        local height = math.max(120, self.root.height - HEADER_HEIGHT)
        self.scroll = prettyui.SimpleView.new(self.root, {
            categoryID = "auto", x = 0, y = HEADER_HEIGHT,
            width = self.root.width, height = height, contentHeight = height, scrollStep = SLOT_SIZE + SLOT_GAP,
        })
        self.itemLedger = ScrollableItemList.new(self.scroll, {
            rowWidth = math.max(300, self.root.width - 18), quantityMode = QUANTITY_MODE,
            emptyText = "No collection-log data matched this category.",
        })
    end
    self.objectCache = self.options.objectCache or self.objectCache or {}
    self.preparer = Preparer.Collection({
        progress = self.progress, objectCache = self.objectCache, isVisible = self.options.isVisible,
    }, function(preparer)
        self:RefreshDeferredTotals()
        self.itemLedger:Refresh()
        self:UpdateLoadingOverlay()
        if preparer.pending == 0 and not preparer.notifiedComplete and self.options.onPrepared then
            preparer.notifiedComplete = true
            self.options.onPrepared(preparer)
        end
    end)
    local prepared = {}
    for _, group in ipairs(groups) do prepared[#prepared + 1] = self.preparer:AddGroup(group.name, group.items) end
    self.summary.hidden = false
    self.itemLedger:Update(prepared, { preserveScroll = preserveScroll })
    self:RefreshDeferredTotals()
    self:UpdateLoadingOverlay()
    self.preparer:Start()
end

function BossDropsTab:RefreshDeferredTotals()
    local complete, total = 0, 0
    for _, group in ipairs(self.preparer.groups) do complete, total = complete + group.collected, total + group.total end
    self.summary.content = self.preparer.pending > 0 and "Loading..." or tostring(complete) .. " / " .. tostring(total)
end

function BossDropsTab:Destroy()
    self:DestroyKillCountDisplay()
    self:DestroyContent()
    if self.root ~= nil then self.root:Destroy(); self.root = nil end
    self.killCountText, self.summary = nil, nil
end

return BossDropsTab
