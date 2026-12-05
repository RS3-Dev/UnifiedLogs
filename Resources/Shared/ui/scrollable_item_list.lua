-- Draw scrollable collection grids by reusing a small pool of visible rows
local UI = require("Resources/Shared/ui/components")
local ProgressStyle = require("Resources/Shared/ui/progress_style")
local ItemGrid = require("Resources/Shared/ui/item_grid")
local VirtualPool = require("Resources/Shared/ui/virtual_pool")

local ScrollableItemList = {}
ScrollableItemList.__index = ScrollableItemList

local SLOT_SIZE, SLOT_GAP, BODY_TOP_PADDING, BODY_BOTTOM_PADDING = 40, 4, 4, 4
local setVisible = VirtualPool.SetVisible
local RECT_KEYS = { "background", "wedge", "borderTop", "borderBottom", "borderLeft", "borderRight" }

-- Create one reusable row container with background, text, borders, and checkmark
function ScrollableItemList:_CreateRowSlot()
    local parent = UI.NewComponent(ui.Layer, self.scroll.content)
    parent.clickthrough = true
    local slot = {
        root = parent,
        background = UI.NewComponent(ui.Rectangle, parent),
        title = UI.NewComponent(ui.Text, parent),
        count = UI.NewComponent(ui.Text, parent),
        completionMark = ProgressStyle.CompletionMark(parent, 0, 0, false),
    }
    slot.background.fill, slot.background.clickthrough = true, true
    slot.background:MoveToBack()
    slot.title.clickthrough, slot.count.clickthrough = true, true
    for _, key in ipairs(RECT_KEYS) do
        if key ~= "background" then
            slot[key] = UI.NewComponent(ui.Rectangle, parent)
            slot[key].fill, slot[key].clickthrough = true, true
        end
    end
    self.rowPool[#self.rowPool + 1] = slot
    return slot
end

function ScrollableItemList:_HideRowSlot(slot)
    slot.root.hidden, slot.boundRow = true, nil
    if slot.grid ~= nil then slot.grid:SetHidden(true) end
end

-- Create one shared tooltip reused by every item icon in this list
function ScrollableItemList:_EnsureSharedTooltip()
    if self.sharedTooltip ~= nil then return self.sharedTooltip, self.tooltipTarget end
    local target = UI.ContentLayer(self.scroll.content)
    target:SetPos(-100000, -100000)
    target:SetSize(SLOT_SIZE, SLOT_SIZE)
    target.clickthrough = true
    local tooltip = prettyui.Tooltip.attach(target, self.scroll.content, "", {
        onMouseOver = function() end,
        onMouseLeave = function() end,
    })
    target.clickthrough = true
    self.tooltipTarget, self.sharedTooltip = target, tooltip
    return tooltip, target
end

function ScrollableItemList:_CreateGrid(slot)
    local sharedTooltip, tooltipTarget = self:_EnsureSharedTooltip()
    slot.grid = ItemGrid.new(slot.root, {}, {
        x = self.itemInset, y = 0, columns = self.columns, slotGap = self.slotGap,
        quantityMode = self.quantityMode, _allocationFresh = true,
        _onScrollWheel = self.scroll._onScrollWheel,
        _tooltipParent = self.scroll.content, _sharedTooltip = sharedTooltip,
        _sharedTooltipTarget = tooltipTarget,
        _tooltipOffset = function() return slot.root.x or 0, slot.root.y or 0 end,
    })
    return slot.grid
end

function ScrollableItemList:_RenderRow(slot, row)
    slot.root:SetPos(0, row.y)
    slot.root:SetSize(self.rowWidth, row.height)
    slot.root.hidden = false
    local width, complete = self.rowWidth, row.complete == true
    UI.BindRectangle(slot.background, 0, 0, width, row.height, ProgressStyle.Green(complete,
        row.kind == "header" and ProgressStyle.GROUP_BACKGROUND or ProgressStyle.ROW_ODD,
        row.kind == "header" and ProgressStyle.GREEN_HEADER or ProgressStyle.GREEN_BACKGROUND))
    for _, key in ipairs({ "title", "count", "completionMark", "wedge", "borderTop" }) do
        setVisible(slot[key], false)
    end

    if complete and row.showProgress ~= false then
        local inset = row.kind == "header" and 1 or 0
        UI.BindRectangle(slot.wedge, 1, inset, ProgressStyle.COMPLETE_WEDGE_WIDTH,
            row.height - inset * 2, ProgressStyle.COMPLETE_WEDGE)
        slot.wedge:MoveToFront()
    end

    if row.kind == "header" then
        UI.BindText(slot.title, row.group.name, 12, 0, math.max(40, width - 182), row.height, {
            colour = ProgressStyle.Green(complete, 0xF2C66DFF, 0xF2C66DFF),
            font = id.Font.MUSEO_SANS_13PT_BOLD, alignHorizontal = ui.AlignMode.TOPLEFT,
        })
        local label = row.showProgress ~= false
            and (tostring(row.group.collected or 0) .. "/" .. tostring(row.group.total or 0))
            or (tostring(row.group.total or 0) .. " items")
        if row.group.preparer and row.group.loadedCount < row.group.total then label = "Loading..." end
        local countRight = row.showProgress ~= false and 42 or 12
        UI.BindText(slot.count, label, width - 154, 0, 142 - countRight + 12, row.height, {
            colour = ProgressStyle.Green(complete,
                complete and ProgressStyle.PROGRESS_COMPLETE or ProgressStyle.PROGRESS_ACTIVE, 0xF2C66DFF),
            alignHorizontal = ui.AlignMode.BOTTOMRIGHT, font = id.Font.MUSEO_SANS_13PT_BOLD,
        })
        if row.showProgress ~= false then
            ProgressStyle.PositionCompletionMark(slot.completionMark, width - 26, math.floor((row.height - 14) / 2))
            ProgressStyle.SetCompletionMark(slot.completionMark, complete)
            slot.completionMark:MoveToFront()
        end
    elseif row.kind == "empty" then
        UI.BindText(slot.title, row.message, 14, 0, width - 28, row.height, {
            colour = 0xC9BEA4FF, font = id.Font.MUSEO_SANS_13PT_BOLD, alignHorizontal = ui.AlignMode.TOPLEFT,
        })
    end

    if row.groupStart then
        UI.BindRectangle(slot.borderTop, 0, 0, width, 1, ProgressStyle.GROUP_BORDER)
        slot.borderTop:MoveToFront()
    end
    UI.BindRectangle(slot.borderLeft, 0, 0, 1, row.height, ProgressStyle.GROUP_BORDER)
    UI.BindRectangle(slot.borderRight, width - 1, 0, 1, row.height, ProgressStyle.GROUP_BORDER)
    UI.BindRectangle(slot.borderBottom, 0, row.height - 1, width, 1,
        row.groupEnd and ProgressStyle.GROUP_BORDER
            or (row.kind == "header" and ProgressStyle.GROUP_DIVIDER or ProgressStyle.ROW_DIVIDER))
    slot.borderLeft:MoveToFront()
    slot.borderRight:MoveToFront()
    slot.borderBottom:MoveToFront()
    if ProgressStyle.greenLogEnabled and complete then
        slot.wedge.rgba = slot.background.rgba
        for _, border in ipairs({ slot.borderTop, slot.borderBottom, slot.borderLeft, slot.borderRight }) do
            border.rgba = slot.background.rgba
        end
    end
end

-- Turn collection groups into a flat list of header and item rows with their scroll positions
function ScrollableItemList:_BuildRows(groups)
    local rows, y = {}, self.startY
    for groupIndex, group in ipairs(groups or {}) do
        if groupIndex > 1 then y = y + self.groupGap end
        local total = tonumber(group.total) or #(group.objects or {})
        local collected = tonumber(group.collected) or 0
        local showProgress = group.showProgress ~= false
        local complete = showProgress and total > 0 and collected >= total
        local groupStartIndex = #rows + 1

        if group.showHeader ~= false then
            rows[#rows + 1] = {
                kind = "header", group = group, y = y, height = ProgressStyle.GROUP_HEIGHT,
                complete = complete, showProgress = showProgress,
            }
            y = y + ProgressStyle.GROUP_HEIGHT
        end

        local objects = group.objects or {}
        local objectCount = group.preparer and #group.entries or #objects
        if objectCount == 0 then
            rows[#rows + 1] = {
                kind = "empty", group = group, y = y, height = 40,
                complete = complete, showProgress = showProgress,
                message = group.emptyText or self.emptyText,
            }
            y = y + 40
        else
            for first = 1, objectCount, self.columns do
                local last = math.min(first + self.columns - 1, objectCount)
                local rowObjects, rowStates = {}, {}
                if not group.preparer then
                    for index = first, last do
                        rowObjects[#rowObjects + 1] = objects[index]
                        rowStates[#rowStates + 1] = not (group.states ~= nil and group.states[index] == false)
                    end
                end
                local height = SLOT_SIZE + BODY_TOP_PADDING + (last == objectCount and BODY_BOTTOM_PADDING or 0)
                local row = {
                    kind = "items", group = group, objects = rowObjects, states = rowStates,
                    first = first, last = last, y = y, gridY = y + BODY_TOP_PADDING, height = height,
                    complete = complete, showProgress = showProgress,
                }
                rows[#rows + 1] = row
                if group.preparer then
                    row.revision = 0
                    for index = first, last do group.jobs[index].row = row end
                end
                y = y + height
            end
        end
        rows[groupStartIndex].groupStart = true
        rows[#rows].groupEnd = true
    end

    if #rows == 0 then
        rows[1] = {
            kind = "empty", group = { name = "" }, y = y, height = 40,
            groupStart = true, groupEnd = true, showProgress = false, message = self.emptyText,
        }
        y = y + 40
    end
    self.rows, self.contentHeight = rows, y + self.bottomPadding
end

-- Update only the rows currently visible in the scroll area and hide unused row slots
function ScrollableItemList:Refresh()
    if self.scroll == nil or self.scroll.root == nil then return end
    local overscan = SLOT_SIZE + self.slotGap
    local visible = VirtualPool.VisibleRows(
        self.rows,
        math.max(0, self.scroll.scrollY - overscan),
        self.scroll.scrollY + self.scroll.height + overscan
    )
    if self.preparer then self.preparer:SetVisibleRows(visible) end
    VirtualPool.Ensure(self.rowPool, #visible, function() return self:_CreateRowSlot() end)

    local wanted, assigned, spare, ordered = {}, {}, {}, {}
    for _, row in ipairs(visible) do wanted[row] = true end
    for _, slot in ipairs(self.rowPool) do
        if slot.boundRow ~= nil and wanted[slot.boundRow] then assigned[slot.boundRow] = slot
        else spare[#spare + 1] = slot end
    end

    for index, row in ipairs(visible) do
        local slot = assigned[row] or table.remove(spare)
        ordered[index] = slot
        local revision = row.kind == "items" and row.group.preparer and row.revision or row.group.revision
        local complete = row.group.preparer and row.group.total > 0 and row.group.loadedCount == row.group.total
            and row.group.collected == row.group.total
        local itemsChanged = slot.boundRow ~= row or slot.boundRevision ~= revision
        if itemsChanged or row.group.preparer and slot.boundComplete ~= complete then
            if row.group.preparer then
                row.complete = complete
                if itemsChanged and row.kind == "items" then
                    row.objects, row.states, row.hasPrepared = {}, {}, false
                    for item = row.first, row.last do
                        if row.group.objects[item] ~= nil then row.hasPrepared = true end
                        row.objects[#row.objects + 1] = row.group.objects[item] or { placeholder = true }
                        row.states[#row.states + 1] = row.group.states[item] ~= false
                    end
                end
            end
            self:_RenderRow(slot, row)
            if row.kind == "items" and (not row.group.preparer or row.hasPrepared) then
                local grid = slot.grid or self:_CreateGrid(slot)
                if itemsChanged or grid.root.hidden then
                    grid:SetPos(self.itemInset, row.gridY - row.y)
                    grid:SetEntries(row.objects, row.states)
                    grid:SetHidden(false)
                end
                grid.root:MoveToFront()
            elseif slot.grid ~= nil then
                slot.grid:SetHidden(true)
            end
            slot.boundRow, slot.boundRevision, slot.boundComplete = row, revision, complete
        end
    end
    for _, slot in ipairs(spare) do
        self:_HideRowSlot(slot)
        ordered[#ordered + 1] = slot
    end
    self.rowPool = ordered
end

function ScrollableItemList.new(scroll, options)
    options = options or {}
    local rowWidth = options.rowWidth or math.max(300, scroll.content.width)
    local itemInset = options.itemInset or 12
    local slotGap = options.slotGap or SLOT_GAP
    local gridWidth = math.max(SLOT_SIZE, rowWidth - itemInset * 2)
    local self = setmetatable({
        scroll = scroll, rowWidth = rowWidth, itemInset = itemInset, slotGap = slotGap,
        columns = math.max(1, math.floor((gridWidth + slotGap) / (SLOT_SIZE + slotGap))),
        startY = options.startY or 0, groupGap = options.groupGap or ProgressStyle.GROUP_GAP,
        bottomPadding = options.bottomPadding or 10,
        quantityMode = options.quantityMode or ui.ObjectQuantityDisplayMode.ALWAYS or 2,
        emptyText = options.emptyText or "No items are mapped for this collection.",
        rows = {}, rowPool = {}, contentHeight = 0,
    }, ScrollableItemList)
    self.layoutHandler = function() if not self.updating then self:Refresh() end end
    self.scroll.onLayout = self.layoutHandler
    return self
end

function ScrollableItemList:Update(groups, options)
    options = options or {}
    local previousY = options.preserveScroll and self.scroll.scrollY or 0
    self.preparer = groups and groups[1] and groups[1].preparer or nil
    self:_BuildRows(groups)
    for _, slot in ipairs(self.rowPool) do self:_HideRowSlot(slot) end
    self.updating = true
    self.scroll:SetContentHeight(math.max(self.scroll.height, self.contentHeight))
    self.scroll:SetScrollPosition(previousY)
    self.updating = false
    self:Refresh()
end

function ScrollableItemList:Destroy()
    if self.scroll ~= nil and self.scroll.onLayout == self.layoutHandler then self.scroll.onLayout = nil end
    for _, slot in ipairs(self.rowPool) do
        if slot.grid ~= nil then slot.grid:Destroy(); slot.grid = nil end
        if slot.root ~= nil then slot.root:Destroy(); slot.root = nil end
    end
    if self.sharedTooltip ~= nil and self.sharedTooltip.Destroy ~= nil then self.sharedTooltip:Destroy() end
    if self.tooltipTarget ~= nil then self.tooltipTarget:Destroy() end
    self.sharedTooltip, self.tooltipTarget, self.rowPool, self.rows, self.scroll = nil, nil, {}, {}, nil
end

return ScrollableItemList
