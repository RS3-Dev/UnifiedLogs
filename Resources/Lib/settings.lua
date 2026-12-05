-- Load, validate, and save user settings and per-character trophy checkboxes
local Storage = require("Resources/Lib/storage")
local Identity = require("Resources/Lib/player_identity")

-- Keybinds use PrettyUI's KeybindField format: up to two distinct GameKey values
local DEFAULT_OPEN_LOGS_HOTKEY = { GameKey.SHIFT, GameKey.F12 }

local function normalizedKeybind(value, fallback)
    if type(value) ~= "table" then return fallback end
    local count = 0
    for _ in pairs(value) do count = count + 1 end
    if count ~= #value or count > 2 or count == 2 and value[1] == value[2] then return fallback end
    local keys = {}
    for index, code in ipairs(value) do
        keys[index] = math.tointeger(code)
        if keys[index] == nil then return fallback end
    end
    return keys
end

local Settings = {
    key = "unifiedlogs:view_settings:v1",
    DEFAULT_OPEN_LOGS_HOTKEY = DEFAULT_OPEN_LOGS_HOTKEY,
    STATUS_ALL = 0, STATUS_COMPLETE = 1, STATUS_INCOMPLETE = 2,
    ALL_CATEGORIES_ID = 0,
}

-- Keep navigation in memory and compare only user-controlled preferences.
local snapshots = setmetatable({}, { __mode = "k" })
local trophySnapshots = setmetatable({}, { __mode = "k" })
local navigation = {
    activeSection = true, activeTab = true, achievementTab = true, areaTaskArea = true,
    xpMode = true, slayerMode = true, miscMode = true, achievementMode = true,
    skillingMode = true, archaeologyMode = true,
}

local DEFAULTS = {
    activeSection = "bosses", tierFilter = 0, statusFilter = 0, search = "", categorySearch = "",
    selectedCategoryID = 0, activeTab = 1, xpMode = "notice", xpSkillID = 27,
    enableXPLogs = false, dateFormat = "us", timeFormat = "12",
    selectedSlayerGroup = "Asgarnia & Misthalin", slayerSearch = "", slayerMode = "drops",
    selectedSoulGroup = "Souls", soulSearch = "", selectedTotemGroup = "All", totemSearch = "",
    selectedMenaphosGroup = "All", menaphosSearch = "", selectedAbilityGroup = "All", abilitySearch = "",
    selectedClueGroup = "General clue rewards", clueSearch = "", selectedPofGroup = "All",
    selectedPohGroup = "Trophies", selectedMinigameGroup = "Big Game Hunter", minigameSearch = "",
    selectedSkillingOutfitGroup = "All", skillingOutfitSearch = "", selectedPetGroup = "Skill Pets",
    petSearch = "", selectedEnchantmentGroup = "All", enchantmentSearch = "", miscMode = "thieving",
    selectedThievingGroup = "Asuran Arsenal", pofSearch = "", questSearch = "",
    questStatusFilter = "all", questShowMiniquests = true, questShowSeasonalQuests = true,
    questRequirementsMet = false, questSortBy = "name", questUseCumulativeRequirements = true,
    questOrderView = "linear", questRequirementFilter = "all", achievementMode = "overview",
    skillingMode = "xp", achievementOrderView = "linear", achievementRequirementFilter = "all",
    achievementRequirementSearch = "", archaeologyMode = "mysteries",
    selectedArchaeologyOtherGroup = "All", archaeologyOtherSearch = "",
    selectedMysterySite = "All dig sites", selectedRelicCategory = "All relics",
    showPersonalBests = true, enableGreenLog = false,
}

local PERSISTED_KEYS = {
    "openLogsHotkey", "collapsedTiers", "selectedQuestID", "selectedCollector", "selectedRelicLoadout",
    "achievementTab", "areaTaskArea", "areaTaskFilter", "areaTaskSearch",
    "xpStartYear", "xpStartMonth", "xpStartDay", "xpEndYear", "xpEndMonth", "xpEndDay",
    "xpCalendarYear", "xpCalendarMonth",
}
for key in pairs(DEFAULTS) do PERSISTED_KEYS[#PERSISTED_KEYS + 1] = key end

local STRING_KEYS = {
    "search", "categorySearch", "selectedSlayerGroup", "selectedSoulGroup", "soulSearch",
    "selectedTotemGroup", "totemSearch", "selectedMenaphosGroup", "menaphosSearch", "slayerSearch",
    "selectedAbilityGroup", "abilitySearch", "selectedClueGroup", "clueSearch", "selectedPofGroup",
    "selectedPohGroup", "selectedMinigameGroup", "minigameSearch", "selectedSkillingOutfitGroup",
    "skillingOutfitSearch", "selectedPetGroup", "petSearch", "selectedEnchantmentGroup",
    "enchantmentSearch", "selectedThievingGroup", "pofSearch", "questSearch",
    "achievementRequirementSearch", "selectedMysterySite", "selectedArchaeologyOtherGroup",
    "archaeologyOtherSearch", "selectedCollector", "selectedRelicCategory",
    "achievementTab", "skillingMode", "areaTaskArea", "areaTaskFilter", "areaTaskSearch",
}

local BOOLEAN_KEYS = {
    "questShowMiniquests", "questShowSeasonalQuests", "questRequirementsMet",
    "questUseCumulativeRequirements", "enableGreenLog", "showPersonalBests", "enableXPLogs",
}

local ENUMS = {
    miscMode = { thieving = true, pof = true, minigames = true, pets = true, enchantments = true, skilling_outfits = true, totems = true },
    questRequirementFilter = { all = true, incomplete = true },
    questOrderView = { linear = true, tree = true },
    achievementOrderView = { linear = true, tree = true },
    achievementRequirementFilter = { all = true, incomplete = true, unblocked = true },
    achievementMode = {
        overview = true, master_quest = true, max = true, completionist = true,
        trimmed_completionist = true, master_max = true, master_completionist = true,
        master_trimmed_completionist = true,
    },
    dateFormat = { us = true, european = true },
    timeFormat = { ["12"] = true, ["24"] = true },
    questSortBy = { name = true, status = true, release = true },
    archaeologyMode = { mysteries = true, collectors = true, relics = true, loadouts = true, other = true },
}

local BOUNDS = {
    tierFilter = { 0, 6 }, statusFilter = { 0, 2 }, selectedRelicLoadout = { 0, 3 },
    xpStartYear = { 2000, 2200 }, xpEndYear = { 2000, 2200 },
    xpStartMonth = { 1, 12 }, xpEndMonth = { 1, 12 },
    xpCalendarYear = { 2000, 2200 }, xpCalendarMonth = { 1, 12 },
    xpStartDay = { 1, 31 }, xpEndDay = { 1, 31 }, xpSkillID = { 0, 28 },
}

local VALID_TABS = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [7] = true }

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

local function equal(left, right)
    if type(left) ~= "table" or type(right) ~= "table" then return left == right end
    for key, item in pairs(left) do if not equal(item, right[key]) then return false end end
    for key in pairs(right) do if left[key] == nil then return false end end
    return true
end

local function settingsValues(state)
    local result = {}
    for _, key in ipairs(PERSISTED_KEYS) do result[key] = state[key] end
    return result
end

local function preferences(values)
    local result = {}
    for key, value in pairs(values) do
        if not navigation[key] and not key:match("^selected") then result[key] = copy(value) end
    end
    return result
end

local function remember(state, saved)
    snapshots[state] = {
        preferences = preferences(settingsValues(state)),
        legacyTrophies = type(saved) == "table" and copy(saved.trophyFound) or nil,
    }
    return state
end

local function defaults()
    local state = copy(DEFAULTS)
    state.openLogsHotkey = { table.unpack(DEFAULT_OPEN_LOGS_HOTKEY) }
    state.trophyFound = {}
    state.collapsedTiers = {}
    return state
end

local function validActiveSection(registry, value)
    if type(value) ~= "string" then return nil end
    for _, section in ipairs(registry.ordered or {}) do
        if section.id == value then return value end
    end
    return nil
end

-- Load manual progress for the current character.
function Settings.RefreshPlayer(state)
    local playerID = Identity.Current()
    if state.playerID == playerID then return false end
    state.playerID = playerID
    state.trophyFound = {}
    trophySnapshots[state] = nil
    local key = Identity.Key(playerID, "trophies:v1")
    local saved = key and Storage.ReadStructured(key)
    if type(saved) == "table" then
        for name, found in pairs(saved) do
            if type(name) == "string" and name ~= "" and found == true then
                state.trophyFound[name] = true
            end
        end
    end
    trophySnapshots[state] = copy(state.trophyFound)
    return true
end

-- Load saved settings.
function Settings.Load(registry)
    local state = defaults()
    Settings.RefreshPlayer(state)
    local saved = Storage.ReadStructured(Settings.key)
    if type(saved) ~= "table" then return remember(state) end

    for _, key in ipairs(STRING_KEYS) do
        if type(saved[key]) == "string" then state[key] = saved[key] end
    end
    for _, key in ipairs(BOOLEAN_KEYS) do
        if type(saved[key]) == "boolean" then state[key] = saved[key] end
    end
    for key, allowed in pairs(ENUMS) do
        if allowed[saved[key]] then state[key] = saved[key] end
    end
    for key, range in pairs(BOUNDS) do
        local value = tonumber(saved[key])
        if value ~= nil and value >= range[1] and value <= range[2] then state[key] = value end
    end

    state.openLogsHotkey = normalizedKeybind(saved.openLogsHotkey, state.openLogsHotkey)
    if type(saved.collapsedTiers) == "table" then state.collapsedTiers = saved.collapsedTiers end
    if tonumber(saved.selectedQuestID) ~= nil then state.selectedQuestID = tonumber(saved.selectedQuestID) end
    if tonumber(saved.selectedCategoryID) ~= nil then state.selectedCategoryID = tonumber(saved.selectedCategoryID) end

    if saved.questStatusFilter == "all" or saved.questStatusFilter == "completed"
        or saved.questStatusFilter == "incomplete" then
        state.questStatusFilter = saved.questStatusFilter
    elseif saved.questShowCompleted == true and saved.questShowIncomplete == false then
        state.questStatusFilter = "completed"
    elseif saved.questShowCompleted == false and saved.questShowIncomplete == true then
        state.questStatusFilter = "incomplete"
    end

    if saved.miscMode == "menaphos" then
        state.miscMode, state.selectedMinigameGroup = "minigames", "Menaphos"
        state.minigameSearch = type(saved.menaphosSearch) == "string" and saved.menaphosSearch or ""
    end

    local activeTab = tonumber(saved.activeTab)
    if VALID_TABS[activeTab] then state.activeTab = activeTab end
    if activeTab == 6 or activeTab == 4 and saved.slayerMode == "souls" then
        state.activeTab, state.selectedSlayerGroup = 4, "Souls"
        state.slayerSearch = type(saved.soulSearch) == "string" and saved.soulSearch or ""
    end

    if saved.xpMode == "notice" or saved.xpMode == "overall" or saved.xpMode == "skills"
        or saved.xpMode == "danger" then
        state.xpMode = saved.xpMode
    elseif type(saved.xpMode) == "string" then
        local skillID = tonumber(string.match(saved.xpMode, "^skill:(%d+)$"))
        if skillID ~= nil and skillID >= 0 and skillID <= 28 then
            state.xpMode, state.xpSkillID = saved.xpMode, skillID
        end
    end

    local activeSection = validActiveSection(registry, saved.activeSection)
    if activeSection ~= nil then state.activeSection = activeSection end
    if saved.activeSection == "quests" then
        state.activeSection, state.achievementTab = "achievements", "quests"
    elseif saved.activeSection == "misc" then
        if saved.miscMode == "minigames" or saved.miscMode == "menaphos" then
            state.activeSection = "minigames"
        elseif saved.miscMode == "thieving" then
            state.activeSection, state.skillingMode = "xp", "thieving"
        elseif saved.miscMode == "pets" then
            if saved.selectedPetGroup == "Revenant Pets" then
                state.activeSection, state.activeTab, state.selectedSlayerGroup = "bosses", 4, "Revenant Pets"
            else
                state.activeSection, state.skillingMode = "xp", "pets"
            end
        elseif saved.miscMode == "enchantments" then
            state.activeSection, state.activeTab = "bosses", 7
        end
    end
    return remember(state, saved)
end

-- Save settings only when a real preference changed, skipping tab switches
function Settings.Save(state)
    local values = settingsValues(state)
    local current = preferences(values)
    local previous = snapshots[state]
    if previous and equal(previous.preferences, current) then return true end
    values.trophyFound = previous and copy(previous.legacyTrophies) or nil
    if not Storage.WriteStructured(Settings.key, values) then return false end
    snapshots[state] = { preferences = current, legacyTrophies = values.trophyFound }
    return true
end

-- Save manually checked POH trophies separately for the active character
function Settings.SaveTrophies(state)
    local key = Identity.Key(state.playerID, "trophies:v1")
    if key == nil or state.playerID ~= Identity.Current() then return false end
    local previous = trophySnapshots[state]
    if previous == nil then previous = Storage.ReadStructured(key) or {} end
    if equal(previous, state.trophyFound) then return true end
    local values = copy(state.trophyFound)
    if not Storage.WriteStructured(key, values) then return false end
    trophySnapshots[state] = values
    return true
end

return Settings
