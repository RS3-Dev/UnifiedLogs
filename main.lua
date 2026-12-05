-- Entry point: clean up any previous reload, start the plugin, and shut down cleanly on unload
local RUNTIME_KEY = "__unifiedlogs_runtime"
local previousRuntime = rawget(_G, RUNTIME_KEY)
if previousRuntime ~= nil then previousRuntime:Shutdown() end

if package ~= nil and package.loaded ~= nil then
    local clear = {}
    for moduleName in pairs(package.loaded) do
        if type(moduleName) == "string" and string.sub(moduleName, 1, 10) == "Resources/" then
            clear[#clear + 1] = moduleName
        end
    end
    for _, moduleName in ipairs(clear) do
        package.loaded[moduleName] = nil
    end
end

local registry = require("Resources/Features/feature_registry")
local App = require("Resources/Lib/app")

local app = App.new(registry)
app:Start()
_G[RUNTIME_KEY] = app

-- Stop the plugin
function PluginShutdown()
    app:Shutdown()
    if rawget(_G, RUNTIME_KEY) == app then _G[RUNTIME_KEY] = nil end
end
