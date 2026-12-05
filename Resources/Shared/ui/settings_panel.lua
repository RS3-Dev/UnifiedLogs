-- Render the plugin settings panel
local UI = require("Resources/Shared/ui/components")
local DateTimeFormat = require("Resources/Lib/date_time_format")
local Settings = require("Resources/Lib/settings")

local SettingsPanel = {}
SettingsPanel.__index = SettingsPanel

local CONTENT_PADDING, CONTENT_HEIGHT, OTA_CONTROLS_HEIGHT = 16, 540, 80
local GOLD, TEXT, MUTED = 0xF2C66DFF, 0xD7C9ADFF, 0x928776FF

local CONTROL_KEYS = {
    "openLogsHotkey", "personalBestsToggle", "questCumulativeToggle",
    "questOrderToggle", "achievementOrderToggle", "xpLogsToggle", "dateFormatToggle",
    "timeFormatToggle", "greenLogToggle", "checkUpdateButton", "showOTAValuesButton",
}

local function notify(fn, value)
    if type(fn) == "function" then fn(value) end
end

local function groupHeader(parent, x, y, width, text)
    UI.Rectangle(parent, x, y, width, 28, 0x2A231BFF):MoveToBack()
    UI.Rectangle(parent, x, y + 27, width, 1, 0x574936FF)
    UI.Text(parent, text, x + 10, y, width - 20, 28, { font = id.Font.MUSEO_SANS_13PT_BOLD, colour = GOLD })
end

local function settingFont(control)
    for _, item in ipairs(control.items or {}) do item.label.font = id.Font.MUSEO_SANS_13PT_REGULAR end
    return control
end

local function checkboxSetting(parent, spec)
    return settingFont(prettyui.CheckboxButton.new(parent, {
        { text = spec.text, value = spec.value, tooltip = spec.tooltip },
    }, {
        x = spec.x, y = spec.y, width = spec.width,
        selectedValues = spec.selected and { spec.value } or {},
        colour = TEXT, selectionCursor = false,
        onChange = function(control) notify(spec.onChange, control:IsSelected(spec.value)) end,
    }))
end

local function labeledRadio(parent, x, y, width, label, spec)
    UI.Text(parent, label, x + 10, y, 44, 22, {
        font = id.Font.MUSEO_SANS_11PT_REGULAR, colour = MUTED, alignVertical = ui.AlignMode.CENTRE,
    })
    return settingFont(prettyui.RadioButton.new(parent, spec.choices, {
        x = x + 58, y = y, width = width - 68, inline = true,
        selectedValue = spec.selectedValue, colour = TEXT, selectionCursor = false,
        onChange = function(_, value) notify(spec.onChange, spec.transform and spec.transform(value) or value) end,
    }))
end

local function normalizeOrder(value) return value == "tree" and "tree" or "linear" end

function SettingsPanel.new(parent, options)
    local self = setmetatable({ options = options or {} }, SettingsPanel)
    self.host = UI.RootLayer(parent)
    self.root = prettyui.SimpleView.new(self.host, {
        categoryID = "auto", width = parent.width, height = parent.height,
        contentHeight = CONTENT_HEIGHT + (self.options.showOTAControls == true and OTA_CONTROLS_HEIGHT or 0),
        scrollable = true, scrollStep = 32,
    })
    local content = self.root.content
    local x = CONTENT_PADDING
    local width = math.max(1, content.width - CONTENT_PADDING * 2)
    local opts = self.options

    -- General & keybind
    groupHeader(content, x, 12, width, "GENERAL")
    prettyui.Text.new(content, {
        categoryID = "auto", text = "Open keybind", x = x + 10, y = 46, width = 96, height = 30,
        font = id.Font.MUSEO_SANS_11PT_REGULAR, colour = TEXT,
    })
    self.openLogsHotkey = prettyui.KeybindField.new(content, {
        categoryID = "auto", x = x + 112, y = 46,
        width = math.min(220, math.max(80, width - 122)), height = 30,
        value = opts.openLogsHotkey or {}, defaultValue = Settings.DEFAULT_OPEN_LOGS_HOTKEY,
        onChange = function(_, value) notify(opts.onOpenLogsHotkeyChange, value) end,
    })

    -- Boss, Quest, Achievement, XP, Date/Time, Display settings
    groupHeader(content, x, 86, width, "BOSS LOGS")
    self.personalBestsToggle = checkboxSetting(content, {
        x = x + 10, y = 121, width = width - 20, text = "Show personal bests", value = "personal_bests",
        tooltip = "Show personal-best tables above boss collection logs",
        selected = opts.showPersonalBests ~= false, onChange = opts.onShowPersonalBestsChange,
    })

    groupHeader(content, x, 151, width, "QUEST LOGS")
    self.questCumulativeToggle = checkboxSetting(content, {
        x = x + 10, y = 186, width = width - 20, text = "Cumulative minimum levels", value = "minimum_requirements",
        tooltip = "Include the highest skill requirements from every prerequisite quest; when off, show only the selected quest's own requirements",
        selected = opts.questUseCumulativeRequirements ~= false,
        onChange = opts.onQuestUseCumulativeRequirementsChange,
    })
    self.questOrderToggle = labeledRadio(content, x, 214, width, "ORDER", {
        choices = {
            { text = "Linear", value = "linear", tooltip = "Deduplicate prerequisites into an order that can be completed from top to bottom" },
            { text = "Tree", value = "tree", tooltip = "Show the full prerequisite tree, including repeated quests in separate branches" },
        },
        selectedValue = normalizeOrder(opts.questOrderView),
        transform = normalizeOrder, onChange = opts.onQuestOrderViewChange,
    })

    groupHeader(content, x, 244, width, "ACHIEVEMENTS")
    self.achievementOrderToggle = labeledRadio(content, x, 279, width, "ORDER", {
        choices = {
            { text = "Linear", value = "linear", tooltip = "Deduplicate the full descendant lineage into dependency order" },
            { text = "Tree", value = "tree", tooltip = "Preserve the full descendant hierarchy, including shared requirements in each branch" },
        },
        selectedValue = normalizeOrder(opts.achievementOrderView),
        transform = normalizeOrder, onChange = opts.onAchievementOrderViewChange,
    })

    groupHeader(content, x, 309, width, "XP LOGS")
    self.xpLogsToggle = checkboxSetting(content, {
        x = x + 10, y = 344, width = width - 20, text = "Enable XP Logs", value = "xp_logs",
        tooltip = "Record XP gains and show the XP section",
        selected = opts.enableXPLogs == true, onChange = opts.onEnableXPLogsChange,
    })

    groupHeader(content, x, 374, width, "DATE & TIME")
    self.dateFormatToggle = labeledRadio(content, x, 409, width, "DATE", {
        choices = {
            { text = "US", value = DateTimeFormat.US, tooltip = "Month/day/year dates with a Sunday-first calendar" },
            { text = "EU", value = DateTimeFormat.EUROPEAN, tooltip = "Day/month/year dates with a Monday-first calendar" },
        },
        selectedValue = DateTimeFormat.NormalizeDate(opts.dateFormat),
        transform = DateTimeFormat.NormalizeDate, onChange = opts.onDateFormatChange,
    })
    self.timeFormatToggle = labeledRadio(content, x, 437, width, "CLOCK", {
        choices = {
            { text = "12-hour", value = DateTimeFormat.HOUR_12, tooltip = "Use a 12-hour clock with AM/PM" },
            { text = "24-hour", value = DateTimeFormat.HOUR_24, tooltip = "Use a 24-hour clock" },
        },
        selectedValue = DateTimeFormat.NormalizeTime(opts.timeFormat),
        transform = DateTimeFormat.NormalizeTime, onChange = opts.onTimeFormatChange,
    })

    groupHeader(content, x, 469, width, "DISPLAY")
    self.greenLogToggle = checkboxSetting(content, {
        x = x + 10, y = 504, width = width - 20, text = "Enable green log", value = "green_log",
        tooltip = "Highlight completed collection sections and sidebar entries in green",
        selected = opts.enableGreenLog == true, onChange = opts.onEnableGreenLogChange,
    })

    if opts.showOTAControls == true then
        self.checkUpdateButton = prettyui.SimpleButton.new(content, "Check for updates",
            function() notify(opts.onCheckForUpdate) end, { x = x, y = 538, width = width, height = 32 })
        self.showOTAValuesButton = prettyui.SimpleButton.new(content, "Show OTA values",
            function() notify(opts.onShowOTAValues) end, { x = x, y = 576, width = width, height = 32 })
    end
    return self
end

function SettingsPanel:Destroy()
    for _, key in ipairs(CONTROL_KEYS) do
        local control = self[key]
        if control ~= nil and control.Destroy ~= nil then control:Destroy() end
        self[key] = nil
    end
    if self.root ~= nil then self.root:Destroy(); self.root = nil end
    if self.host ~= nil then self.host:Destroy(); self.host = nil end
end

return SettingsPanel
