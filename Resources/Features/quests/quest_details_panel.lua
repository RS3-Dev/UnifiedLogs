-- Draw the selected quest's skill requirements and prerequisite quest list
local SkillIcons = require("Resources/Shared/skills/skill_icons")
local UI = require("Resources/Shared/ui/components")
local SidebarList = require("Resources/Shared/ui/sidebar_list")
local ProgressStyle = require("Resources/Shared/ui/progress_style")
local CollectionGroupPanel = require("Resources/Shared/ui/collection_group_panel")

local QuestDetailsPanel = {}
QuestDetailsPanel.__index = QuestDetailsPanel

local LIST_TOP, ROW_HEIGHT = 34, SidebarList.ROW_HEIGHT
local rectangle = UI.Rectangle

local function text(parent, value, x, y, width, height, options)
    options = options or {}
    if options.font == nil then options.font = id.Font.MUSEO_SANS_13PT_REGULAR end
    return UI.Text(parent, value, x, y, width, height, options)
end

local function remember(self, component)
    self.elements[#self.elements + 1] = component
    return component
end

local function frameColumn(parent, width, height)
    if height <= 0 then return end
    rectangle(parent, 0, 0, 1, height, ProgressStyle.GROUP_BORDER):MoveToFront()
    rectangle(parent, width - 1, 0, 1, height, ProgressStyle.GROUP_BORDER):MoveToFront()
    rectangle(parent, 0, height - 1, width, 1, ProgressStyle.GROUP_BORDER):MoveToFront()
end

function QuestDetailsPanel.new(parent, options)
    local self = setmetatable({ options = options, elements = {} }, QuestDetailsPanel)
    self.root = UI.ContentLayer(parent)
    self.root:SetPos(options.x or 0, options.y or 0)
    self.root:SetSize(options.width, options.height)
    self.root.clickthrough = true
    return self
end

function QuestDetailsPanel:Clear()
    self.orderEntries = {}
    if self.skillScroll ~= nil then self.skillScroll:Destroy(); self.skillScroll = nil end
    if self.orderScroll ~= nil then self.orderScroll:Destroy(); self.orderScroll = nil end
    for _, element in ipairs(self.elements) do element:Destroy() end
    self.elements = {}
end

function QuestDetailsPanel:RenderEmpty(message)
    self:Clear()
    if self.requirementCombo ~= nil then self.requirementCombo.root.hidden = true end
    self.elements[1] = text(self.root, message, 14, 14, self.root.width - 28, 32, { colour = 0xC9BEA4FF })
end

function QuestDetailsPanel:RenderTitle(state, options)
    remember(self, text(self.root, string.upper(state.quest.name), 12, 2, self.root.width - 184, 30, {
        font = id.Font.CINZEL_18PT_BOLD, colour = 0xF2C66DFF,
    }))
    if self.requirementCombo == nil then
        local RequirementCombo = prettyui.OrderedComboBox or prettyui.ComboBox
        self.requirementCombo = RequirementCombo.new(self.root, {
            x = self.root.width - 168, y = 2, width = 156, height = 28,
            entries = { { id = 1, label = "Show all" }, { id = 2, label = "Show incomplete" } },
            selectedID = state.requirementFilter == "incomplete" and 2 or 1,
            onChange = function(_, entryID, _, eventType)
                if eventType ~= nil and ui.SelectionChangeEvent ~= nil
                    and eventType ~= ui.SelectionChangeEvent.SELECTED then return end
                if self.options.onRequirementFilterChange ~= nil then
                    self.options.onRequirementFilterChange(tonumber(entryID) == 2 and "incomplete" or "all")
                end
            end,
        })
    end
    self.requirementCombo.root.hidden = false
    self.requirementCombo:Select(state.requirementFilter == "incomplete" and 2 or 1, false)

    if options.previousQuest ~= nil then
        remember(self, UI.ClickableText(self.root, "<lt> Back to " .. options.previousQuest.name,
            12, LIST_TOP, self.root.width - 24, 24, {
                font = id.Font.MUSEO_SANS_11PT_REGULAR, colour = 0xD6CCB5FF, action = self.options.onBack,
            }))
    end
end

function QuestDetailsPanel:RenderHeaders(state, columnTop, skillWidth, questX, questWidth)
    local function header(x, width, title, complete, total)
        for _, component in ipairs(CollectionGroupPanel.Header(self.root, {
            x = x, y = columnTop, width = width, title = title, titleWidth = width - 114,
            countLabel = tostring(complete) .. " / " .. tostring(total), countInset = 96, countWidth = 64,
            complete = total > 0 and complete == total, showWedge = false,
        })) do remember(self, component) end
    end
    header(0, skillWidth, "MINIMUM LEVELS", state.completedSkills, state.totalSkills or #state.skills)
    remember(self, rectangle(self.root, questX - 8, columnTop, 1, self.root.height - columnTop, 0x5A4934FF))
    header(questX, questWidth, state.orderView == "tree" and "QUEST TREE" or "QUEST ORDER",
        state.completedQuests, #state.chain)
end

-- Draw the skill requirements column with icons and player level comparisons
function QuestDetailsPanel:RenderSkills(state, skillWidth, scrollTop, scrollHeight)
    local skills = state.skills
    self.skillScroll = prettyui.SimpleView.new(self.root, {
        categoryID = "auto", x = 0, y = scrollTop, width = skillWidth, height = scrollHeight,
        contentHeight = math.max(scrollHeight, math.max(1, #skills) * ROW_HEIGHT), scrollStep = ROW_HEIGHT,
    })
    local content = self.skillScroll.content
    local rowWidth = math.max(120, content.width)
    if #skills == 0 then
        rectangle(content, 0, 0, rowWidth, ROW_HEIGHT, ProgressStyle.ROW_ODD)
        local emptyText = state.requirementFilter == "incomplete" and (state.totalSkills or 0) > 0
            and "All skill levels met." or "No skill levels required."
        text(content, emptyText, 12, 0, rowWidth - 24, ROW_HEIGHT, { colour = 0xB9AE98FF })
    end
    local skillY = 0
    for index, requirement in ipairs(skills) do
        rectangle(content, 0, skillY, rowWidth, ROW_HEIGHT, ProgressStyle.RowColour(index))
        local spriteID, labelX = SkillIcons.SpriteID(requirement.id), 12
        if spriteID ~= nil then
            local icon = UI.NewComponent(ui.Sprite, content)
            icon:SetPos(8, skillY + 4)
            icon:SetSize(24, 24)
            icon.spriteID, icon.clickthrough, labelX = spriteID, true, 40
        end
        local met = state.skillStates[index] == true
        local colour = met and ProgressStyle.TEXT_COMPLETE or ProgressStyle.TEXT_NORMAL
        text(content, requirement.name, labelX, skillY, rowWidth - labelX - 86, ROW_HEIGHT, {
            font = id.Font.MUSEO_SANS_13PT_BOLD, colour = colour,
        })
        text(content, tostring(requirement.level), rowWidth - 76, skillY, 40, ROW_HEIGHT, {
            font = id.Font.MUSEO_SANS_13PT_BOLD, colour = colour, alignHorizontal = ui.AlignMode.BOTTOMRIGHT,
        })
        ProgressStyle.CompletionMark(content, rowWidth - 26, skillY + math.floor((ROW_HEIGHT - 14) / 2), met)
        if met then ProgressStyle.Wedge(content, 1, skillY + 1, ROW_HEIGHT - 2):MoveToFront() end
        rectangle(content, 0, skillY + ROW_HEIGHT - 1, rowWidth, 1, ProgressStyle.ROW_DIVIDER)
        skillY = skillY + ROW_HEIGHT
    end
    frameColumn(content, rowWidth, #skills == 0 and ROW_HEIGHT or skillY)
    self.skillScroll:SetContentHeight(math.max(scrollHeight, skillY))
end

-- Draw the prerequisite quests column in linear or tree order
function QuestDetailsPanel:RenderOrder(state, options, questX, questWidth, scrollTop, scrollHeight)
    local orderRows = state.orderRows
    self.orderScroll = prettyui.SimpleView.new(self.root, {
        categoryID = "auto", x = questX, y = scrollTop, width = questWidth, height = scrollHeight,
        contentHeight = math.max(scrollHeight, #orderRows * ROW_HEIGHT), scrollStep = ROW_HEIGHT,
    })
    local content = self.orderScroll.content
    local rowWidth, y = math.max(240, content.width), 0
    if #orderRows == 0 and state.requirementFilter == "incomplete" then
        text(content, "All quests complete.", 12, 0, rowWidth - 24, ROW_HEIGHT, { colour = 0xB9AE98FF })
    end
    for index, orderRow in ipairs(orderRows) do
        local linkedQuest = orderRow.quest
        local complete = state.chainStates[linkedQuest.id] == true
        rectangle(content, 0, y, rowWidth, ROW_HEIGHT, ProgressStyle.RowColour(index))
        local labelX = 50
        if state.orderView == "tree" then
            local depth, branchGap = math.max(0, tonumber(orderRow.depth) or 0), 16
            for level = 1, depth - 1 do
                if orderRow.continuations[level] == true then
                    rectangle(content, 16 + (level - 1) * branchGap, y, 1, ROW_HEIGHT, ProgressStyle.GROUP_BORDER)
                end
            end
            if depth > 0 then
                local branchX = 16 + (depth - 1) * branchGap
                local half = math.floor(ROW_HEIGHT / 2)
                rectangle(content, branchX, y, 1, orderRow.isLast and half + 1 or ROW_HEIGHT, ProgressStyle.GROUP_BORDER)
                rectangle(content, branchX, y + half, 10, 1, ProgressStyle.GROUP_BORDER)
            end
            labelX = 12 + depth * branchGap
        else
            text(content, tostring(orderRow.index), 10, y, 34, ROW_HEIGHT, {
                font = id.Font.MUSEO_SANS_13PT_BOLD, colour = 0xF2C66DFF, alignHorizontal = ui.AlignMode.CENTRE,
            })
        end
        local label = UI.ClickableText(content, linkedQuest.name, labelX, y, rowWidth - labelX - 36, ROW_HEIGHT, {
            font = id.Font.MUSEO_SANS_13PT_BOLD,
            colour = linkedQuest.id == options.selectedID and 0xF2C66DFF
                or (complete and ProgressStyle.TEXT_COMPLETE or ProgressStyle.TEXT_NORMAL),
            onScrollWheel = self.orderScroll._onScrollWheel,
            action = function() if self.options.onSelect ~= nil then self.options.onSelect(linkedQuest.id) end end,
        })
        self.orderEntries[#self.orderEntries + 1] = { questID = linkedQuest.id, root = label }
        ProgressStyle.CompletionMark(content, rowWidth - 26, y + math.floor((ROW_HEIGHT - 14) / 2), complete)
        if complete then ProgressStyle.Wedge(content, 1, y + 1, ROW_HEIGHT - 2):MoveToFront() end
        rectangle(content, 0, y + ROW_HEIGHT - 1, rowWidth, 1, ProgressStyle.ROW_DIVIDER)
        y = y + ROW_HEIGHT
    end
    frameColumn(content, rowWidth, y)
    self.orderScroll:SetContentHeight(math.max(scrollHeight, y))
end

function QuestDetailsPanel:Render(state, options)
    self:Clear()
    options = options or {}
    self:RenderTitle(state, options)
    local columnTop = options.previousQuest ~= nil and LIST_TOP + 26 or LIST_TOP
    local scrollTop = columnTop + ProgressStyle.GROUP_HEIGHT
    local scrollHeight = math.max(90, self.root.height - scrollTop)
    local skillWidth = math.max(220, math.floor(self.root.width * 0.38))
    local questX = skillWidth + 12
    local questWidth = math.max(260, self.root.width - questX)
    self:RenderHeaders(state, columnTop, skillWidth, questX, questWidth)
    self:RenderSkills(state, skillWidth, scrollTop, scrollHeight)
    self:RenderOrder(state, options, questX, questWidth, scrollTop, scrollHeight)
end

function QuestDetailsPanel:Destroy()
    self:Clear()
    if self.requirementCombo ~= nil then self.requirementCombo:Destroy(); self.requirementCombo = nil end
    if self.root ~= nil then self.root:Destroy(); self.root = nil end
end

return QuestDetailsPanel
