-- Define feature pages and loading dependencies
local CollectionFeature = require("Resources/Shared/collections/collection_feature")

local function discoveryFeature(id, label, loader, collection)
    local feature = { id = id, label = label, groups = {}, logs = {}, collection = collection }
    function feature.LoadData(_, yieldWork)
        local catalog = require("Resources/Shared/collections/discovery_catalog")[loader](yieldWork)
        feature.groups, feature.logs = catalog.groups, catalog.logs
    end
    return CollectionFeature.Define(feature)
end

local cluesFeature = CollectionFeature.Define({
    id = "clues", label = "Clues",
    catalog = function() return require("Resources/Features/clues/data/clue_catalog") end,
    collection = {
        selectedKey = "selectedClueGroup", searchKey = "clueSearch", sidebarTitle = "CLUE TIERS",
        searchPlaceholder = "Search tiers...", emptySearchText = "No clue tiers match.",
        emptyItemsText = "No rewards are mapped for this clue tier.", fallbackHeading = "CLUES",
        allLabel = "All tiers",
    },
})

local miscFeature = {
    id = "misc", label = "Misc", dependencies = { "pof", "totems" },
    modes = { { id = "pof", label = "POF" }, { id = "totems", label = "Totems" } },
}
function miscFeature.CreatePage(parent, context)
    return require("Resources/Features/misc/misc_page").new(parent, context, miscFeature)
end

local farmFeature = {
    id = "pof", label = "PoF", logs = {},
    collection = {
        selectedKey = "selectedPofGroup", searchKey = "pofSearch", sidebarTitle = "ANIMAL TYPES",
        searchPlaceholder = "Search animals...", emptySearchText = "No animal types match.",
        emptyItemsText = "No breeds are mapped for this animal.", fallbackHeading = "PLAYER-OWNED FARMS",
        showQuantities = false,
    },
}
function farmFeature.LoadData(_, yieldWork)
    local catalog = require("Resources/Features/misc/player_owned_farms/data/farm_catalog")
    local data = catalog.Build({ yieldWork = yieldWork })
    farmFeature.collection.resolveObject = catalog.ResolveObject
    farmFeature.groups, farmFeature.logs = data.groups, data.logs
end
CollectionFeature.Define(farmFeature)

local ordered = {
    (require("Resources/Features/bosses/boss_feature")),
    (require("Resources/Features/experience/experience_feature")),
    (require("Resources/Features/misc/minigames/minigames_feature")),
    (require("Resources/Features/achievements/achievements_feature")),
    (require("Resources/Features/archaeology/archaeology_feature")),
    cluesFeature,
    miscFeature,
}
local hidden = {
    (require("Resources/Features/quests/quest_feature")),
    (require("Resources/Features/bosses/abilities/abilities_feature")),
    (require("Resources/Features/misc/thieving/thieving_feature")),
    (require("Resources/Features/slayer/slayer_feature")),
    discoveryFeature("slayer_souls", "Slayer Codex", "Souls", {
        selectedKey = "selectedSoulGroup", searchKey = "soulSearch", groupAll = false,
        sidebarTitle = "SLAYER CODEX", fallbackHeading = "SOULS", showQuantities = false,
        searchPlaceholder = "Search souls...", searchItems = true,
        isCollected = function(entry, value)
            return require("Resources/Shared/collections/discovery_catalog").BitCollected(entry, value)
        end,
    }),
    discoveryFeature("totems", "Totems", "Totems", {
        selectedKey = "selectedTotemGroup", searchKey = "totemSearch", allLabel = "All",
        sidebarTitle = "ANACHRONIA TOTEMS", fallbackHeading = "TOTEMS", showQuantities = false,
        searchPlaceholder = "Search totems...", searchItems = true,
        isCollected = function(entry, value, progress)
            return require("Resources/Shared/collections/discovery_catalog").TotemCollected(entry, value, progress)
        end,
    }),
    discoveryFeature("menaphos", "Menaphos", "Menaphos", {
        selectedKey = "selectedMenaphosGroup", searchKey = "menaphosSearch", allLabel = "All",
        sidebarTitle = "MENAPHOS JOURNAL", fallbackHeading = "MENAPHOS", showQuantities = false,
        searchPlaceholder = "Search journal entries...", searchItems = true,
        tooltip = function(_, entry)
            return entry.label .. (type(entry.hint) == "string" and "<br>" .. entry.hint or "")
        end,
    }),
    farmFeature,
    (require("Resources/Features/misc/skilling_outfits/skilling_outfits_feature")),
    (require("Resources/Features/misc/pets/pets_feature")),
    (require("Resources/Features/misc/enchantments/enchantments_feature")),
}

local byID = {}
local function register(feature)
    byID[feature.id] = feature
    for _, provider in ipairs(feature.providers or {}) do byID[provider.id] = provider end
end
for _, feature in ipairs(ordered) do register(feature) end
for _, feature in ipairs(hidden) do register(feature) end
return { ordered = ordered, byID = byID }
