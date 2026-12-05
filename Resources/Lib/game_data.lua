-- Read account state and resolve known client configs
local GameData = {}
local ClientConfig = require("Resources/Shared/client_config")

GameData.ConfigEntry = ClientConfig.Named

local TRACKING_NAMESPACES = {
    "VarPlayer",
    "VarBit",
    "Varbit",
    "VarGlobal",
    "VarClient",
}
-- Cache each variable's namespace and VarBit baseVar ID per live `var` root.
local variableNamespaceCache = setmetatable({}, { __mode = "k" })
local baseVarIDCache = setmetatable({}, { __mode = "k" })

local function readValue(variable) return variable.value end
local function readID(object) return object.id end
local function readName(object) return object.name end
local function readVarPlayerByID(variableID)
    return var.VarPlayer.FromID(variableID)
end

local function recordBaseVar(root, key, variable)
    if root == nil or variable == nil then return end
    local byRef = baseVarIDCache[root]
    if byRef ~= nil and byRef[key] ~= nil then return end
    local baseID = false
    if ClientConfig.Read(variable, "isVarBit") == true then
        local baseVar = ClientConfig.Read(variable, "baseVar")
        local numeric = tonumber(ClientConfig.Read(baseVar, "id"))
        if numeric ~= nil then baseID = numeric end
    end
    if byRef == nil then
        byRef = {}
        baseVarIDCache[root] = byRef
    end
    byRef[key] = baseID
end

-- Return the backing VarPlayer ID when a tracked reference is a VarBit.
function GameData.BaseVarID(reference)
    local root = var
    if root == nil or reference == nil then return nil end
    local byRef = baseVarIDCache[root]
    local cached = byRef ~= nil and byRef[reference] or nil
    return type(cached) == "number" and cached or nil
end

-- Read a tracked client value
function GameData.TrackingValue(variableName)
    if type(variableName) == "number" then return GameData.VariableValueByID(variableName) end
    local root = var
    if root == nil or type(variableName) ~= "string" then return nil end
    local namespaces = variableNamespaceCache[root]
    local cachedName = namespaces ~= nil and namespaces[variableName] or nil
    if cachedName ~= nil then
        local namespace = GameData.ConfigEntry(root, cachedName)
        local variable = GameData.ConfigEntry(namespace, variableName)
        if variable ~= nil then
            local ok, value = pcall(readValue, variable)
            if ok and value ~= nil then
                recordBaseVar(root, variableName, variable)
                return value
            end
        end
        namespaces[variableName] = nil
    end
    for index = 1, #TRACKING_NAMESPACES do
        local namespaceName = TRACKING_NAMESPACES[index]
        if namespaceName ~= cachedName then
            local namespace = GameData.ConfigEntry(root, namespaceName)
            local variable = GameData.ConfigEntry(namespace, variableName)
            if variable ~= nil then
                local ok, value = pcall(readValue, variable)
                if ok and value ~= nil then
                    if namespaces == nil then
                        namespaces = {}
                        variableNamespaceCache[root] = namespaces
                    end
                    namespaces[variableName] = namespaceName
                    recordBaseVar(root, variableName, variable)
                    return value
                end
            end
        end
    end
    return nil
end

-- Read verified VarBits from the VarPlayer namespace
function GameData.VariableValueByID(variableID)
    local numeric = tonumber(variableID)
    local root = var
    if numeric == nil or root == nil then return nil end
    local ok, variable = pcall(readVarPlayerByID, numeric)
    if not ok or variable == nil then return nil end
    recordBaseVar(root, variableID, variable)
    local valueOK, value = pcall(readValue, variable)
    return valueOK and value or nil
end

-- Resolve an object by ID
function GameData.ObjectFromID(objectID)
    return ClientConfig.FromID(config ~= nil and config.Obj or nil, objectID)
end

-- Resolve the skill sprite ID
function GameData.SpriteID(spriteID, spriteName)
    local numeric = tonumber(spriteID)
    if numeric ~= nil and numeric >= 0 then return numeric end
    -- Resolve numeric and config-backed sprite entries
    local roots = {}
    if config ~= nil then roots[#roots + 1] = config end
    if id ~= nil then roots[#roots + 1] = id end
    for _, root in ipairs(roots) do
        local sprites = root ~= nil and GameData.ConfigEntry(root, "Sprite") or nil
        local value = GameData.ConfigEntry(sprites, spriteName)
        numeric = tonumber(value)
        if numeric == nil and value ~= nil then
            local ok, objectID = pcall(readID, value)
            if ok then numeric = tonumber(objectID) end
        end
        if numeric ~= nil and numeric >= 0 then return numeric end
    end
    return nil
end

-- Resolve an item using its collection descriptor
function GameData.CollectionObject(_, entry)
    if type(entry.objectConfig) == "string" and entry.objectConfig ~= "" then
        local object = GameData.ConfigEntry(config ~= nil and config.Obj or nil, entry.objectConfig)
        if object ~= nil then return object end
    end
    -- Use numeric object IDs when no config name resolves
    return GameData.ObjectFromID(entry.objectID)
end

-- Prefer the descriptor label, then the client object name
function GameData.CollectionTooltip(object, entry)
    if type(entry.label) == "string" and entry.label ~= "" then return entry.label end
    if object ~= nil then
        local ok, name = pcall(readName, object)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    return "Collection item"
end

function GameData.MysteryBitIsSet(value, bitIndex)
    value = tonumber(value)
    bitIndex = tonumber(bitIndex)
    if value == nil or bitIndex == nil then return false end
    if value < 0 then value = value + 4294967296 end
    return math.floor(value / (2 ^ bitIndex)) % 2 == 1
end

return GameData
