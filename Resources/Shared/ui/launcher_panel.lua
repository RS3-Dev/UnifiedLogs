-- Render the quick-navigation ribbon panel
local UI = require("Resources/Shared/ui/components")
local SkillIcons = require("Resources/Shared/skills/skill_icons")

local LauncherPanel = {}
LauncherPanel.__index = LauncherPanel

local MAX_PANEL_WIDTH = 340
local TWO_COLUMN_MIN_WIDTH = 256
local SYMMETRIC_ONE_COL_MIN_WIDTH = 184
local PANEL_PADDING = 8
local TWO_COL_CARD_HEIGHT, TWO_COL_CARD_GAP = 56, 8
local ONE_COL_CARD_HEIGHT, ONE_COL_CARD_GAP = 36, 6
local RESIZE_EVENT = "unifiedlogs_launcher_resize"
local GOLD, DIVIDER = 0xF2C66DFF, 0x574936FF

LauncherPanel.SECTIONS = {
    { id = "bosses", label = "PVM", iconSkill = 18 },
    { id = "xp", label = "Skilling", iconSprite = "RS3_ICON_MENU_RUNEMETRICS_METRICS_0", iconSkill = 8 },
    {
        id = "achievements", label = "Achievements",
        iconSprite = "RAND_SPEEDRUN_STAR_GOLD_0", iconFallbackSprite = "RS3_ICON_WARDROBE_CAPE_24PX_2",
        preferAchievements = true,
    },
    {
        id = "quests", sectionID = "achievements", achievementTab = "quests",
        label = "Quests", iconSprite = "RS3_ICON_QUEST_LIST",
    },
    { id = "archaeology", label = "Archaeology", iconSkill = 27 },
    {
        id = "clues", label = "Clues",
        iconSprite = "RS3_ICON_WEALTH_EVALUATOR", iconFallbackSprite = "TRH_ICON_SEARCH_QUERY_0",
    },
    { id = "minigames", label = "Minigames", iconSprite = "RS3_ICON_MENU_COMMUNITY", iconSkill = 24 },
    { id = "misc", label = "Misc", iconSkill = 19 },
}

local function namedSprite(name)
    if name == nil or id == nil or id.Sprite == nil then return nil end
    local ok, value = pcall(function() return id.Sprite[name] end)
    return ok and tonumber(value) or nil
end

local function resolveSprite(spec)
    local spriteID = namedSprite(spec.iconSprite) or namedSprite(spec.iconFallbackSprite)
    if spriteID ~= nil then return spriteID end
    if spec.iconSkill ~= nil then return SkillIcons.SpriteID(spec.iconSkill) end
    return nil
end

local function readPlayerName()
    if Player == nil or Player.GetEntity == nil then return nil end
    local ok, entity = pcall(Player.GetEntity)
    if not ok or entity == nil then return nil end
    local nameOk, name = pcall(function() return entity.displayName end)
    if nameOk and type(name) == "string" and name ~= "" then return string.upper(name) end
    return nil
end

local function cardMatches(spec, sectionID, achievementTab)
    local target = spec.sectionID or spec.id
    if sectionID ~= target then return false end
    if spec.achievementTab ~= nil then return achievementTab == spec.achievementTab end
    if spec.preferAchievements then return achievementTab ~= "quests" end
    return true
end

function LauncherPanel.new(parent, options)
    local self = setmetatable({
        options = options or {},
        cards = {},
        cardsByID = {},
        columns = 2,
        logsVisible = (options and options.logsVisible) == true,
        activeSection = options and options.activeSection or nil,
        achievementTab = options and options.achievementTab or nil,
    }, LauncherPanel)
    self.host = UI.RootLayer(parent)
    local initWidth = math.max(1, tonumber(parent.width) or 280)
    local initHeight = math.max(1, tonumber(parent.height) or 420)
    self.lastHostWidth, self.lastHostHeight = initWidth, initHeight
    self.root = prettyui.SimpleView.new(self.host, {
        categoryID = "auto", width = initWidth, height = initHeight,
        contentHeight = 360, scrollable = true, scrollStep = 32,
    })
    local content = self.root.content
    local opts = self.options

    -- Player / title header and top Open/Close Logs button
    self.headerTitle = UI.Text(content, "UNIFIED LOGS", 8, 8, 120, 24, {
        font = id.Font.MUSEO_SANS_15PT_BOLD or id.Font.MUSEO_SANS_13PT_BOLD,
        colour = GOLD, alignHorizontal = ui.AlignMode.CENTRE,
    })
    self.openButton = prettyui.SimpleButton.new(content,
        self.logsVisible and "Close Logs" or "Open Logs", opts.onToggleLogs,
        { categoryID = "auto", x = 8, y = 36, width = 160, height = 32, hoverCursor = UI.NO_CURSOR })
    self.openButton:SetActive(self.logsVisible)
    UI.ForwardScrollWheel(self.openButton.root, self.root)
    self.headerDivider = UI.Rectangle(content, 8, 76, 160, 1, DIVIDER)

    -- Quick-navigation buttons
    for _, spec in ipairs(LauncherPanel.SECTIONS) do
        local action = function()
            if type(opts.onOpenSection) ~= "function" then return end
            local subOptions
            if spec.achievementTab ~= nil then
                subOptions = { achievementTab = spec.achievementTab }
            elseif spec.preferAchievements then
                subOptions = { preferAchievements = true }
            end
            opts.onOpenSection(spec.sectionID or spec.id, subOptions)
        end
        local button = prettyui.SimpleButton.new(content, "", action, {
            categoryID = "auto",
            x = 8, y = 86, width = 120, height = TWO_COL_CARD_HEIGHT,
            active = false, toggleable = false, hoverCursor = UI.NO_CURSOR,
        })
        local root = button.root
        local spriteID = resolveSprite(spec)
        local icon
        if spriteID ~= nil then
            icon = UI.NewComponent(ui.Sprite, root)
            icon:SetPos(12, 6)
            icon:SetSize(24, 24)
            icon.spriteID = spriteID
            icon.clickthrough = true
        end
        local title = UI.Text(root, spec.label, 6, 0, 108, TWO_COL_CARD_HEIGHT, {
            font = id.Font.MUSEO_SANS_13PT_BOLD, colour = GOLD,
            alignHorizontal = ui.AlignMode.CENTRE, alignVertical = ui.AlignMode.CENTRE,
        })
        UI.ForwardScrollWheel(root, self.root)

        local card = {
            id = spec.id, spec = spec, button = button, root = root,
            title = title, icon = icon, action = action,
        }
        self.cards[#self.cards + 1] = card
        self.cardsByID[spec.id] = card
    end

    if ui ~= nil and ui.Hook ~= nil and ui.Hook.ONRESIZE ~= nil and self.host.Subscribe ~= nil then
        self.host:Subscribe(ui.Hook.ONRESIZE, RESIZE_EVENT, function() self:OnResize() end)
    end

    self:Layout()
    self:RefreshStats()
    self:RefreshCards()
    return self
end

-- Reflow header, Open Logs button, and 1- or 2-column quick-nav buttons for the current width.
function LauncherPanel:Layout()
    if self.root == nil or self.root.content == nil then return end
    local contentWidth = math.max(100, tonumber(self.root.content.width) or 100)
    local availWidth = math.max(96, contentWidth - PANEL_PADDING * 2)
    local width = math.min(MAX_PANEL_WIDTH, availWidth)
    local x = math.max(PANEL_PADDING, math.floor((contentWidth - width) / 2))

    self.headerTitle:SetPos(x, 8)
    self.headerTitle:SetSize(width, 24)
    self.openButton.root:SetPos(x, 36)
    self.openButton.root:SetSize(width, 32)
    self.headerDivider:SetPos(x, 76)
    self.headerDivider:SetSize(width, 1)

    local columns = width >= TWO_COLUMN_MIN_WIDTH and 2 or 1
    self.columns = columns
    local cardGap = columns == 2 and TWO_COL_CARD_GAP or ONE_COL_CARD_GAP
    local cardHeight = columns == 2 and TWO_COL_CARD_HEIGHT or ONE_COL_CARD_HEIGHT
    local cardWidth = columns == 2 and math.floor((width - cardGap) / 2) or width
    local gridY = 86

    for index, card in ipairs(self.cards) do
        local col = (index - 1) % columns
        local row = math.floor((index - 1) / columns)
        local cardX = x + col * (cardWidth + cardGap)
        local cardY = gridY + row * (cardHeight + cardGap)
        card.root:SetPos(cardX, cardY)
        card.root:SetSize(cardWidth, cardHeight)

        if columns == 2 then
            if card.icon ~= nil then
                card.icon:SetPos(math.floor((cardWidth - 24) / 2), 7)
                card.icon:SetSize(24, 24)
                card.title:SetPos(6, 33)
                card.title:SetSize(math.max(1, cardWidth - 12), 18)
            else
                card.title:SetPos(6, 0)
                card.title:SetSize(math.max(1, cardWidth - 12), cardHeight)
            end
            card.title.alignHorizontal = ui.AlignMode.CENTRE
        else
            local textX, textW
            if card.icon ~= nil then
                card.icon:SetPos(12, math.floor((cardHeight - 24) / 2))
                card.icon:SetSize(24, 24)
                if cardWidth >= SYMMETRIC_ONE_COL_MIN_WIDTH then
                    textX, textW = 38, math.max(1, cardWidth - 76)
                else
                    textX, textW = 38, math.max(1, cardWidth - 46)
                end
            else
                textX, textW = 8, math.max(1, cardWidth - 16)
            end
            card.title:SetPos(textX, 0)
            card.title:SetSize(textW, cardHeight)
            card.title.alignHorizontal = ui.AlignMode.CENTRE
        end
    end

    local rows = math.ceil(#self.cards / columns)
    local gridBottom = gridY + rows * cardHeight + math.max(0, rows - 1) * cardGap
    self.root:SetContentHeight(gridBottom + 12)
end

function LauncherPanel:OnResize()
    if self.root == nil or self.host == nil then return end
    local width = tonumber(self.host.width)
    local height = tonumber(self.host.height)
    if width == nil or height == nil or width <= 0 or height <= 0 then return end
    if width == self.lastHostWidth and height == self.lastHostHeight then return end
    self.lastHostWidth, self.lastHostHeight = width, height
    if self.root.SetSize ~= nil then
        self.root:SetSize(width, height)
    elseif self.root.root ~= nil then
        self.root.root:SetSize(width, height)
        if self.root.Refresh ~= nil then self.root:Refresh() end
    end
    self:Layout()
end

function LauncherPanel:RefreshStats()
    if self.headerTitle == nil then return end
    self.headerTitle.content = readPlayerName() or "UNIFIED LOGS"
end

function LauncherPanel:RefreshCards()
    for _, card in ipairs(self.cards) do
        local active = self.logsVisible and cardMatches(card.spec, self.activeSection, self.achievementTab)
        card.button:SetActive(active)
    end
end

function LauncherPanel:SetActiveSection(sectionID, achievementTab)
    self.activeSection = sectionID
    self.achievementTab = achievementTab
    self:RefreshCards()
end

function LauncherPanel:SetLogsVisible(visible)
    self.logsVisible = visible == true
    if self.openButton ~= nil then
        self.openButton:SetActive(self.logsVisible)
        self.openButton.content.content = self.logsVisible and "Close Logs" or "Open Logs"
    end
    self:RefreshCards()
end

function LauncherPanel:Destroy()
    for _, card in ipairs(self.cards) do
        if card.button ~= nil then card.button:Destroy(); card.button = nil end
        card.root = nil
    end
    self.cards, self.cardsByID = {}, {}
    if self.openButton ~= nil then self.openButton:Destroy(); self.openButton = nil end
    if self.root ~= nil then self.root:Destroy(); self.root = nil end
    if self.host ~= nil then self.host:Destroy(); self.host = nil end
    self.headerTitle, self.headerDivider = nil, nil
end

return LauncherPanel
