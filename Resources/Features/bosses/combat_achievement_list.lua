-- Scrollable list for combat achievements and mysteries that reuses visible rows
local UI = require("Resources/Shared/ui/components")
local ProgressStyle = require("Resources/Shared/ui/progress_style")
local VirtualPool = require("Resources/Shared/ui/virtual_pool")

local CombatAchievementList = {}
CombatAchievementList.__index = CombatAchievementList

local setVisible = VirtualPool.SetVisible
local SLOT_TEXT_KEYS = {
    "primary", "primaryContinuation", "secondary", "secondaryContinuation",
    "secondaryFinal", "progress", "marker",
}
local SLOT_RECT_KEYS = { "background", "wedge", "borderTop", "borderBottom", "borderLeft", "borderRight" }

-- Create one reusable row slot with its background, borders, text fields, and checkmark
function CombatAchievementList:_CreateSlot()
    local parent = UI.NewComponent(ui.Layer, self.scroll.content)
    parent.clickthrough = true
    local slot = {
        root = parent,
        background = UI.NewComponent(ui.Rectangle, parent),
        group = nil,
        baseColour = 0x332A1FFF,
    }
    slot.background.fill, slot.background.clickthrough = true, true
    slot.background:MoveToBack()
    for _, key in ipairs(SLOT_TEXT_KEYS) do
        slot[key] = UI.NewComponent(ui.Text, parent)
        slot[key].clickthrough = true
    end
    slot.completionMark = ProgressStyle.CompletionMark(parent, 0, 0, false)
    for _, key in ipairs(SLOT_RECT_KEYS) do
        if key ~= "background" then
            slot[key] = UI.NewComponent(ui.Rectangle, parent)
            slot[key].fill = true
            slot[key].clickthrough = true
        end
    end
    slot.hitbox = UI.NewComponent(ui.Rectangle, parent)
    slot.hitbox.fill, slot.hitbox.rgba, slot.hitbox.alpha, slot.hitbox.clickthrough = true, 0x00000000, 0, false
    slot.hitbox:Subscribe(ui.Hook.ONMOUSEOVER, function()
        if slot.group ~= nil then slot.background.rgba = 0x493B2BFF end
    end)
    slot.hitbox:Subscribe(ui.Hook.ONMOUSELEAVE, function() slot.background.rgba = slot.baseColour end)
    slot.hitbox:Subscribe(ui.Hook.ONCLICK, function()
        if slot.group ~= nil and self.onToggle ~= nil then self.onToggle(slot.group) end
        return false
    end)
    self.pool[#self.pool + 1] = slot
    return slot
end

function CombatAchievementList:_HideSlot(slot)
    slot.group, slot.boundKey, slot.root.hidden = nil, nil, true
    for _, key in ipairs(SLOT_TEXT_KEYS) do setVisible(slot[key], false) end
    for _, key in ipairs(SLOT_RECT_KEYS) do setVisible(slot[key], false) end
    setVisible(slot.completionMark, false)
    setVisible(slot.hitbox, false)
    slot.hitbox.clickthrough = true
end

-- Fill a row slot with either a tier header or an achievement entry
function CombatAchievementList:_RenderSlot(slot, row)
    slot.root:SetPos(0, row.y)
    slot.root:SetSize(self.rowWidth, row.height)
    slot.root.hidden = false
    local fonts = self.fonts
    slot.group = nil
    local greenComplete = row.kind == "header" and row.count > 0 and row.complete == row.count
        or row.kind == "achievement" and row.complete == true
    slot.baseColour = ProgressStyle.Green(greenComplete, row.colour or 0x00000000,
        row.kind == "header" and ProgressStyle.GREEN_HEADER or ProgressStyle.GREEN_BACKGROUND)
    slot.background:SetPos(0, 0)
    slot.background:SetSize(self.rowWidth, row.height)
    slot.background.rgba = slot.baseColour
    setVisible(slot.background, row.kind ~= "empty")
    for _, key in ipairs({ "progress", "primaryContinuation", "secondaryContinuation", "secondaryFinal",
        "completionMark", "wedge", "borderTop", "borderBottom", "borderLeft", "borderRight" }) do
        setVisible(slot[key], false)
    end

    if row.kind == "header" then
        UI.BindText(slot.primary, row.group, 12, 0, self.rowWidth - 178, row.height, {
            font = fonts.header, colour = ProgressStyle.Green(greenComplete, 0xF2C66DFF, 0xF2C66DFF),
            maxLines = 1, alignHorizontal = ui.AlignMode.TOPLEFT, alignVertical = ui.AlignMode.CENTRE,
        })
        local complete = row.complete == row.count and row.count > 0
        UI.BindText(slot.progress,
            row.pending and "Loading..." or tostring(row.complete or 0) .. " / " .. tostring(row.count),
            self.rowWidth - 156, 0, 96, row.height, {
                font = fonts.marker,
                colour = ProgressStyle.Green(greenComplete,
                    complete and ProgressStyle.PROGRESS_COMPLETE or ProgressStyle.PROGRESS_ACTIVE, 0xF2C66DFF),
                maxLines = 1, alignHorizontal = ui.AlignMode.BOTTOMRIGHT, alignVertical = ui.AlignMode.CENTRE,
            })
        ProgressStyle.PositionCompletionMark(slot.completionMark, self.rowWidth - 52, math.floor((row.height - 14) / 2))
        ProgressStyle.SetCompletionMark(slot.completionMark, complete)
        slot.completionMark:MoveToFront()
        UI.BindText(slot.marker, row.collapsed and "+" or "-", self.rowWidth - 30, 0, 18, row.height, {
            font = fonts.marker, colour = 0xF2C66DFF, maxLines = 1,
            alignHorizontal = ui.AlignMode.CENTRE, alignVertical = ui.AlignMode.CENTRE,
        })
        if row.hideToggle then slot.marker.hidden = true end
        setVisible(slot.secondary, false)
        UI.BindRectangle(slot.borderTop, 0, 0, self.rowWidth, 1, ProgressStyle.GROUP_BORDER)
        UI.BindRectangle(slot.borderLeft, 0, 0, 1, row.height, ProgressStyle.GROUP_BORDER)
        UI.BindRectangle(slot.borderRight, self.rowWidth - 1, 0, 1, row.height, ProgressStyle.GROUP_BORDER)
        UI.BindRectangle(slot.borderBottom, 0, row.height - 1, self.rowWidth, 1,
            row.groupEnd and ProgressStyle.GROUP_BORDER or ProgressStyle.GROUP_DIVIDER)
        slot.group = row.group
        slot.hitbox:SetPos(0, 0)
        slot.hitbox:SetSize(self.rowWidth, row.height)
        slot.hitbox.clickthrough = false
        setVisible(slot.hitbox, true)
        slot.hitbox:MoveToFront()
        return
    end

    setVisible(slot.marker, false)
    setVisible(slot.hitbox, false)
    slot.hitbox.clickthrough = true
    if row.kind == "empty" then
        UI.BindText(slot.primary, row.message, 14, 0, self.rowWidth - 28, row.height, {
            font = fonts.body, colour = 0xC9BEA4FF, maxLines = 1,
            alignHorizontal = ui.AlignMode.TOPLEFT, alignVertical = ui.AlignMode.CENTRE,
        })
        setVisible(slot.secondary, false)
        return
    end

    local function bindLines(components, lines, x, width, font, colour)
        for index, component in ipairs(components) do
            if lines[index] ~= nil then
                UI.BindText(component, lines[index], x, 4 + (index - 1) * self.lineHeight, width, self.lineHeight, {
                    font = font, colour = colour, maxLines = 1,
                    alignHorizontal = ui.AlignMode.TOPLEFT, alignVertical = ui.AlignMode.TOPLEFT,
                })
            else
                setVisible(component, false)
            end
        end
    end
    bindLines({ slot.primary, slot.primaryContinuation }, row.nameLineValues or { row.achievement.name },
        12, self.nameWidth - 20, fonts.name,
        row.complete and ProgressStyle.TEXT_COMPLETE or ProgressStyle.TEXT_NORMAL)
    bindLines({ slot.secondary, slot.secondaryContinuation, slot.secondaryFinal },
        row.descriptionLineValues or { row.achievement.description },
        self.nameWidth, self.rowWidth - self.nameWidth - 40, fonts.body, 0xC9BEA4FF)

    ProgressStyle.PositionCompletionMark(slot.completionMark, self.rowWidth - 26, math.floor((row.height - 14) / 2))
    ProgressStyle.SetCompletionMark(slot.completionMark, row.complete)
    if row.achievement.complete == nil then slot.completionMark.hidden = true end
    slot.completionMark:MoveToFront()
    if row.complete then
        UI.BindRectangle(slot.wedge, 1, 1, ProgressStyle.COMPLETE_WEDGE_WIDTH, row.height - 2,
            ProgressStyle.COMPLETE_WEDGE)
        slot.wedge:MoveToFront()
    end
    UI.BindRectangle(slot.borderLeft, 0, 0, 1, row.height, ProgressStyle.GROUP_BORDER)
    UI.BindRectangle(slot.borderRight, self.rowWidth - 1, 0, 1, row.height, ProgressStyle.GROUP_BORDER)
    UI.BindRectangle(slot.borderBottom, 0, row.height - 1, self.rowWidth, 1,
        row.groupEnd and ProgressStyle.GROUP_BORDER or ProgressStyle.ROW_DIVIDER)
end

local function slotStateKey(row, rowWidth)
    local green = ProgressStyle.greenLogEnabled and "1" or "0"
    if row.kind == "header" then
        return table.concat({
            "h", green, tostring(rowWidth), tostring(row.y), tostring(row.height),
            tostring(row.group), tostring(row.complete), tostring(row.count),
            tostring(row.pending), tostring(row.collapsed), tostring(row.groupEnd), tostring(row.hideToggle),
        }, "|")
    elseif row.kind == "empty" then
        return "e|" .. tostring(rowWidth) .. "|" .. tostring(row.y) .. "|" .. tostring(row.message)
    end
    local achievement = row.achievement
    return table.concat({
        "a", green, tostring(rowWidth), tostring(row.y), tostring(row.height),
        tostring(row.colour), tostring(row.complete), tostring(row.groupEnd),
        tostring(achievement and achievement.complete),
        tostring(achievement and achievement.name),
        tostring(achievement and achievement.description),
    }, "|")
end

-- Redraw only the rows currently visible in the scroll area
function CombatAchievementList:Refresh()
    if self.scroll == nil or self.scroll.root == nil then return end
    local overscan = self.rowHeight
    local visible = VirtualPool.VisibleRows(
        self.rows,
        math.max(0, self.scroll.scrollY - overscan),
        self.scroll.scrollY + self.scroll.height + overscan
    )
    VirtualPool.SyncRows(
        self.pool, visible,
        function() return self:_CreateSlot() end,
        function(slot, row) self:_RenderSlot(slot, row) end,
        function(slot) self:_HideSlot(slot) end,
        function(row) return slotStateKey(row, self.rowWidth) end
    )
    if self.onVisibleAchievements then
        local records = {}
        for _, row in ipairs(visible) do
            if row.achievement then records[#records + 1] = row.achievement end
        end
        self.onVisibleAchievements(records)
    end
end

function CombatAchievementList.new(parent, prettyui, options)
    local self = setmetatable({
        onToggle = options.onToggle, onVisibleAchievements = options.onVisibleAchievements,
        rowHeight = options.rowHeight, lineHeight = options.lineHeight or 17,
        nameWidth = options.nameWidth, fonts = options.fonts,
        rows = {}, pool = {}, rowWidth = 300,
    }, CombatAchievementList)
    self.scroll = prettyui.SimpleView.new(parent, {
        categoryID = "auto", x = options.x, y = options.y,
        width = options.width, height = options.height,
        contentHeight = options.height, scrollStep = options.rowHeight,
    })
    self.scroll.onLayout = function() if not self.updating then self:Refresh() end end
    return self
end

function CombatAchievementList:Update(options)
    local previousScrollY = options.preserveScroll and self.scroll.scrollY or 0
    self.rows = options.rows or {}
    self.rowWidth = options.rowWidth or self.rowWidth
    self.updating = true
    self.scroll.root:SetPos(options.x or 0, options.y or 0)
    self.scroll:SetSize(options.width, options.height)
    self.scroll:SetContentHeight(math.max(options.height, options.contentHeight or 0))
    self.scroll:SetScrollPosition(previousScrollY)
    self.updating = false
    self:Refresh()
end

function CombatAchievementList:Destroy()
    self.pool, self.rows = {}, {}
    if self.scroll ~= nil then self.scroll:Destroy(); self.scroll = nil end
end

return CombatAchievementList
