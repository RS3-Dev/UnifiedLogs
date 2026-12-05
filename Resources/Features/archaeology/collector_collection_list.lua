-- Scrollable list of Archaeology collector logs that only draws rows visible on screen
local UI = require("Resources/Shared/ui/components")
local GameData = require("Resources/Lib/game_data")
local ItemGrid = require("Resources/Shared/ui/item_grid")
local ProgressStyle = require("Resources/Shared/ui/progress_style")
local CollectionGroupPanel = require("Resources/Shared/ui/collection_group_panel")

local CollectorCollectionList = {}
CollectorCollectionList.__index = CollectorCollectionList

local ROW_HEIGHT, SLOT_SIZE, SLOT_GAP = ProgressStyle.GROUP_HEIGHT, 40, 4
local QUANTITY_MODE = ui.ObjectQuantityDisplayMode.ALWAYS or 2
local VIRTUAL_EVENT = "unifiedlogs_collectors_virtual_rows"

local function objectFromItem(item, cache)
    if config == nil or config.Obj == nil or type(item) ~= "table" then return nil end
    if cache[item] ~= nil then return cache[item] end
    local object = type(item.configName) == "string" and item.configName ~= ""
        and GameData.ConfigEntry(config.Obj, item.configName) or nil
    if object == nil and item.id ~= nil then object = GameData.ObjectFromID(item.id) end
    if object ~= nil then cache[item] = object end
    return object
end

local function recordLayout(record, width)
    local itemCount = type(record.items) == "table" and #record.items or 0
    if itemCount == 0 then return 0, ROW_HEIGHT end
    local columns = math.max(1, math.floor((math.max(SLOT_SIZE, width - 24) + SLOT_GAP) / (SLOT_SIZE + SLOT_GAP)))
    return columns, ROW_HEIGHT + math.ceil(itemCount / columns) * (SLOT_SIZE + SLOT_GAP) + 8
end

-- Calculate the vertical position and height of every collector header and artefact grid
local function buildLayouts(groups, showGroupHeaders, rowWidth)
    local layouts, contentHeight = {}, 0
    for groupIndex, group in ipairs(groups) do
        if groupIndex > 1 then contentHeight = contentHeight + ProgressStyle.GROUP_GAP end
        if showGroupHeaders then
            layouts[#layouts + 1] = {
                kind = "header", group = group, y = contentHeight, height = ROW_HEIGHT,
                groupStart = true, groupEnd = #group.entries == 0,
            }
            contentHeight = contentHeight + ROW_HEIGHT
        end
        for rowIndex, entry in ipairs(group.entries) do
            local columns, height = recordLayout(entry.record, rowWidth)
            layouts[#layouts + 1] = {
                kind = "record", group = group, entry = entry, index = rowIndex,
                y = contentHeight, height = height, columns = columns,
                groupStart = not showGroupHeaders and rowIndex == 1,
                groupEnd = rowIndex == #group.entries,
            }
            contentHeight = contentHeight + height
        end
    end
    return layouts, contentHeight
end

function CollectorCollectionList.new(parent, options)
    local self = setmetatable({
        parent = parent, options = options or {}, grids = {},
        objectCache = (options or {}).objectCache or {}, virtualRenderPending = false,
    }, CollectorCollectionList)
    Event.Logic.Unsubscribe(VIRTUAL_EVENT)
    Event.Logic.Subscribe(VIRTUAL_EVENT, function()
        if not self.virtualRenderPending or self.rowScroll == nil then return end
        self.virtualRenderPending = false
        self:Refresh()
    end)
    return self
end

function CollectorCollectionList:Clear()
    if self.rowScroll ~= nil then self.rowScroll.onLayout = nil end
    for _, grid in ipairs(self.grids) do grid:Destroy() end
    self.grids = {}
    if self.virtualLayer ~= nil then self.virtualLayer:Destroy(); self.virtualLayer = nil end
    self.renderedRangeKey, self.virtualRenderPending, self.layouts = nil, false, nil
    if self.rowScroll ~= nil then self.rowScroll:Destroy(); self.rowScroll = nil end
end

function CollectorCollectionList:SetData(data, preserveScroll)
    local previousY = preserveScroll and self.rowScroll ~= nil and self.rowScroll.scrollY or 0
    self:Clear()
    local groups, showHeaders = data.groups or {}, data.showGroupHeaders == true
    local scrollY = self.options.y or 46
    local scrollHeight = math.max(120, self.parent.height - scrollY)
    local _, requestedHeight = buildLayouts(groups, showHeaders, math.max(300, self.parent.width - 18))

    self.rowScroll = prettyui.SimpleView.new(self.parent, {
        categoryID = "auto", x = 0, y = scrollY, width = self.parent.width,
        height = scrollHeight, contentHeight = math.max(scrollHeight, requestedHeight), scrollStep = ROW_HEIGHT,
    })
    local rowWidth = math.max(300, self.rowScroll.content.width)
    local layouts, contentHeight = buildLayouts(groups, showHeaders, rowWidth)
    self.rowScroll:SetContentHeight(math.max(scrollHeight, contentHeight))
    self.rowWidth, self.layouts, self.scrollHeight, self.contentHeight = rowWidth, layouts, scrollHeight, contentHeight
    self.rowScroll.onLayout = function() self.virtualRenderPending = true end
    self.rowScroll:SetScrollPosition(preserveScroll and previousY or 0)
    self.virtualRenderPending = false
    self:Refresh()
end

function CollectorCollectionList:DrawHeader(layout)
    local group = layout.group
    CollectionGroupPanel.Header(self.virtualLayer, {
        y = layout.y, width = self.rowWidth, height = layout.height, title = group.name,
        titleWidth = self.rowWidth - 154, countInset = 132, countWidth = 96,
        countLabel = tostring(group.complete) .. " / " .. tostring(#group.entries),
        complete = #group.entries > 0 and group.complete == #group.entries, groupEnd = layout.groupEnd,
    })
end

function CollectorCollectionList:DrawRecord(layout)
    local rowWidth, record, complete, y = self.rowWidth, layout.entry.record, layout.entry.complete, layout.y
    UI.Rectangle(self.virtualLayer, 0, y, rowWidth, layout.height,
        ProgressStyle.Green(complete, ProgressStyle.RowColour(layout.index), ProgressStyle.GREEN_BACKGROUND))
    if complete then ProgressStyle.Wedge(self.virtualLayer, 1, y + 1, layout.height - 2):MoveToFront() end
    UI.Text(self.virtualLayer, record.collectionName, 12, y, rowWidth - 56, 26, {
        font = id.Font.MUSEO_SANS_13PT_BOLD,
        colour = ProgressStyle.Green(complete, complete and ProgressStyle.TEXT_COMPLETE or ProgressStyle.TEXT_NORMAL),
    })
    ProgressStyle.CompletionMark(self.virtualLayer, rowWidth - 26, y + math.floor((ROW_HEIGHT - 14) / 2), complete)
    y = y + ROW_HEIGHT

    local items = type(record.items) == "table" and record.items or nil
    if items ~= nil and #items > 0 then
        for first = 1, #items, layout.columns do
            local last = math.min(first + layout.columns - 1, #items)
            local objects, states = {}, {}
            for index = first, last do
                local item = items[index]
                objects[#objects + 1] = { object = objectFromItem(item, self.objectCache), tooltip = item.name }
                states[#states + 1] = complete
            end
            self.activeGridCount = self.activeGridCount + 1
            local grid = self.grids[self.activeGridCount]
            if grid == nil then
                grid = ItemGrid.new(self.rowScroll.content, {}, {
                    x = 12, y = y, columns = layout.columns, slotGap = SLOT_GAP, quantityMode = QUANTITY_MODE,
                    _allocationFresh = true, _onScrollWheel = self.rowScroll._onScrollWheel,
                })
                self.grids[self.activeGridCount] = grid
            end
            grid:SetPos(12, y)
            grid:SetEntries(objects, states)
            grid:SetHidden(false)
            grid.root:MoveToFront()
            y = y + SLOT_SIZE + SLOT_GAP
        end
    end

    CollectionGroupPanel.Frame(self.virtualLayer, {
        y = layout.y, width = rowWidth, height = layout.height,
        groupStart = layout.groupStart, groupEnd = layout.groupEnd, complete = complete,
    })
end

function CollectorCollectionList:RenderRange(first, last)
    local rowWidth, layouts = self.rowWidth, self.layouts
    local key = tostring(first) .. ":" .. tostring(last)
    if self.renderedRangeKey == key then return end
    self.activeGridCount = 0
    for _, grid in ipairs(self.grids) do grid:SetHidden(true) end
    if self.virtualLayer ~= nil then self.virtualLayer:Destroy() end
    self.virtualLayer = UI.ContentLayer(self.rowScroll.content)
    self.virtualLayer:SetPos(0, 0)
    self.virtualLayer:SetSize(rowWidth, math.max(self.scrollHeight, self.contentHeight))
    self.virtualLayer.clickthrough = true

    if #layouts == 0 then
        UI.Text(self.virtualLayer, self.options.emptyMessage or "No collector data is available.",
            14, 12, rowWidth - 28, 32, { colour = 0xC9BEA4FF })
        self.renderedRangeKey = key
        return
    end
    for index = first, last do
        local layout = layouts[index]
        if layout ~= nil then
            if layout.kind == "header" then self:DrawHeader(layout) else self:DrawRecord(layout) end
        end
    end
    self.renderedRangeKey = key
end

-- Draw only the collector entries currently visible in the scroll area
function CollectorCollectionList:Refresh()
    local layouts = self.layouts
    if self.rowScroll == nil or self.rowScroll.root == nil then return end
    local overscan = SLOT_SIZE + SLOT_GAP
    local visibleTop = math.max(0, self.rowScroll.scrollY - overscan)
    local visibleBottom = self.rowScroll.scrollY + self.rowScroll.height + overscan
    local first, last = nil, nil
    for index, layout in ipairs(layouts) do
        if layout.y < visibleBottom and layout.y + layout.height > visibleTop then
            first, last = first or index, index
        elseif first ~= nil and layout.y >= visibleBottom then
            break
        end
    end
    self:RenderRange(first or 1, last or 0)
    if self.options.onVisibleRecords then
        local records = {}
        for index = first or 1, last or 0 do
            local layout = layouts[index]
            if layout.entry then records[#records + 1] = layout.entry.record end
        end
        self.options.onVisibleRecords(records)
    end
end

function CollectorCollectionList:Destroy()
    Event.Logic.Unsubscribe(VIRTUAL_EVENT)
    self:Clear()
    self.parent = nil
end

return CollectorCollectionList
