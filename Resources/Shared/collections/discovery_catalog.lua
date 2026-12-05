-- Build Menaphos, Anachronia Totem, and Slayer Codex logs directly from live game data
local ClientConfig = require("Resources/Shared/client_config")
local read, named, param = ClientConfig.Read, ClientConfig.Named, ClientConfig.Param
local Catalog = {}

local function identifier(value)
    return tonumber(value) or tonumber(read(value, "id"))
end

local function namespace(name) return read(config, name) end
local function parameter(object, name) return param(object, named(namespace("Param"), name)) end
local function enum(name) return read(named(namespace("Enum"), name), "values") or {} end

-- Check whether a single bit flag is set in a packed progress integer
function Catalog.BitCollected(entry, value)
    local integer = math.tointeger(tonumber(value) or 0)
    return integer ~= nil and (integer >> entry.bit) & 1 == 1
end

-- Read Menaphos journal collectibles (insects, jewels, and cats) from game configs
function Catalog.Menaphos(yieldWork)
    local result = { groups = {}, logs = {} }
    local params = namespace("Param")
    local titleParam = named(params, "ELRC_OBJECTIVE_TITLE")
    local unlockParam = named(params, "COLLECTION_UNLOCK_OBJ")
    local graphicParam = named(params, "ELRC_OBJECTIVE_GRAPHIC_UNLOCKED")
    local hintParam = named(params, "ELRC_OBJECTIVE_HINT")
    for _, category in ipairs({ { "Insects", "INSECT" }, { "Jewels", "GEM" }, { "Cats", "CAT" } }) do
        local entries = {}
        for _, pair in ipairs(enum("MENAPHOS_COLLECTIONS_" .. category[2])) do
            local source = pair[2]
            local variable = read(source, "configName")
            local label = param(source, titleParam)
            if type(variable) == "string" and type(label) == "string" then
                local objectID = identifier(param(source, unlockParam))
                if objectID ~= nil and objectID < 0 then objectID = nil end
                entries[#entries + 1] = {
                    v = variable, label = label,
                    objectID = objectID,
                    spriteID = identifier(param(source, graphicParam)),
                    hint = param(source, hintParam),
                }
            end
            if yieldWork then yieldWork() end
        end
        result.groups[#result.groups + 1] = { name = category[1] }
        result.logs[category[1]] = entries
    end
    return result
end

-- Read Anachronia totem pieces and their owned/stored tracking variables
function Catalog.Totems(yieldWork)
    local result = { groups = {}, logs = {} }
    local params = namespace("Param")
    local ingredientParams = {
        named(params, "RECIPE_INGREDIENT_TYPE_1"),
        named(params, "RECIPE_INGREDIENT_TYPE_2"),
        named(params, "RECIPE_INGREDIENT_TYPE_3"),
    }
    for _, pair in ipairs(enum("DINO_TOTEM_LIST")) do
        local source = pair[2]
        local configName, label = read(source, "configName"), read(source, "name")
        local token = type(configName) == "string" and string.match(configName, "^DINO_TOTEM_(.+)$")
        if token ~= nil and type(label) == "string" then
            local entries = {}
            for index = 1, 3 do
                local objectID = identifier(param(source, ingredientParams[index]))
                if objectID ~= nil and objectID >= 0 then
                    local prefix = "DINO_TOTEM_" .. token .. "_PIECE_" .. index
                    entries[#entries + 1] = {
                        objectID = objectID, v = prefix .. "_OWNED", storedVariable = prefix .. "_STORED",
                        label = label .. " piece " .. tostring(index),
                    }
                end
            end
            result.groups[#result.groups + 1] = { name = label }
            result.logs[label] = entries
        end
        if yieldWork then yieldWork() end
    end
    return result
end

-- Treat a totem piece as collected if it is either owned or stored on the totem
function Catalog.TotemCollected(entry, value, progress)
    local stored = progress:GetValue(entry.storedVariable)
    return value == true or type(value) == "number" and value >= 1
        or stored == true or type(stored) == "number" and stored >= 1
end

-- Read Slayer Codex monster souls and their bit positions from game configs
function Catalog.Souls(yieldWork)
    local byNPC, entries = {}, {}
    local params = namespace("Param")
    local nameParam = named(params, "SLAYER_POD_NAME")
    local objParam = named(params, "SLAYER_POD_OBJ")
    for _, pair in ipairs(enum("SLAYER_POD_MONSTER_STRUCT")) do
        local npcID = identifier(pair[1])
        if npcID ~= nil then byNPC[npcID] = pair[2] end
    end
    local seen = {}
    for _, pair in ipairs(enum("SLAYER_POD_NPC_LIST")) do
        local slot, npcID = identifier(pair[1]), identifier(pair[2])
        local source = npcID ~= nil and byNPC[npcID] or nil
        if slot ~= nil and slot >= 1 and slot % 1 == 0 and source ~= nil and not seen[slot] then
            local label = param(source, nameParam)
            local objectID = identifier(param(source, objParam))
            if type(label) == "string" and objectID ~= nil and objectID >= 0 then
                local index = slot - 1
                entries[#entries + 1] = {
                    label = label, objectID = objectID, bit = index % 32, slot = slot,
                    v = "SLAYER_CODEX_" .. tostring(math.floor(index / 32) + 1),
                }
                seen[slot] = true
            end
        end
        if yieldWork then yieldWork() end
    end
    table.sort(entries, function(a, b) return a.slot < b.slot end)
    return { groups = { { name = "Souls" } }, logs = { Souls = entries } }
end

return Catalog
