-- Build shared raw UI components
local UI = {}

-- Preserve PrettyUI cursor defaults with one sentinel
UI.NO_CURSOR = {}

local IDS_PER_CATEGORY = 235
local LAST_CATEGORY = 234
local LEAF_START_CATEGORY = 128
local LEAF_CAPACITY = LAST_CATEGORY * IDS_PER_CATEGORY
local fastHosts = {}
local cat0Cursors = {}

-- Different Lua userdata handles can refer to the same native component in RS3.
local function sameComponent(first, second)
    if first == second then return true end
    return first ~= nil and second ~= nil
        and type(first.interfaceID) == "number" and type(first.staticID) == "number"
        and first.interfaceID == second.interfaceID and first.staticID == second.staticID
        and first.categoryID == second.categoryID and first.dynamicID == second.dynamicID
end

local function hostKey(collection)
    local interfaceID, staticID = collection.interfaceID, collection.staticID
    if type(interfaceID) ~= "number" or type(staticID) ~= "number" then return nil end
    return tostring(interfaceID) .. ":" .. tostring(staticID)
end

-- Check once per (interfaceID, staticID) whether direct 4-arg GetComponent resolves dynamic children.
local function verifiedDirectHost(collection, parent)
    local interfaces = ui ~= nil and ui.Interfaces or nil
    if interfaces == nil or interfaces.GetComponent == nil or interfaces.GetInterface == nil then
        return nil
    end
    local key = hostKey(collection)
    if key == nil then return nil end
    local interfaceID, staticID = collection.interfaceID, collection.staticID
    if interfaces:GetInterface(interfaceID) == nil then return nil end
    local state = fastHosts[key]
    if state ~= nil and state.interfaces == interfaces then
        if state.verified == true then return state end
        if state.verified == false then return nil end
    end
    -- Verify with a known dynamic component so nil candidates can never hide nested controls.
    if parent == collection or type(parent.categoryID) ~= "number" or parent.categoryID < 0
        or type(parent.dynamicID) ~= "number" or parent.dynamicID < 0 then
        return nil
    end
    local resolved = interfaces:GetComponent(interfaceID, staticID, parent.categoryID, parent.dynamicID)
    local ok = sameComponent(resolved, parent)
    state = {
        interfaces = interfaces,
        interfaceID = interfaceID,
        staticID = staticID,
        verified = ok,
        cursor = 0,
    }
    fastHosts[key] = state
    return ok and state or nil
end

-- Keep structural hosts in category zero so they can contain PrettyUI views,
-- windows, tabs and tooltips. Their managed descendants use automatic allocation.
-- Check the shared static namespace before calling the native constructor.
function UI.ContentLayer(parent)
    -- A static client layer may have a static ancestor of its own.
    local collection = parent.categoryID == -1 and parent or (parent.parentStatic or parent)
    assert(parent == collection or parent.categoryID == 0,
        "Unified Logs content layers require a static or category-zero parent")
    -- Resolve IDs directly instead of walking the entire UI for every pooled row.
    local interfaces = ui ~= nil and ui.Interfaces or nil
    if interfaces and interfaces.GetComponent and interfaces.GetInterface
        and type(collection.interfaceID) == "number" and type(collection.staticID) == "number"
        and interfaces:GetInterface(collection.interfaceID) ~= nil
        and (parent == collection or sameComponent(
            interfaces:GetComponent(collection.interfaceID, collection.staticID,
                parent.categoryID, parent.dynamicID),
            parent
        )) then
        if parent == collection then
            local nextID = 0
            while nextID < 4096 and interfaces:GetComponent(collection.interfaceID,
                collection.staticID, 0, nextID) ~= nil do nextID = nextID + 1 end
            assert(nextID < 4096, "Unified Logs could not find a free category-zero UI ID")
            return ui.Layer.new(parent)
        end
        local key = hostKey(collection)
        local minID = parent.dynamicID + 1
        local cursor = key and cat0Cursors[key] or minID
        if cursor < minID or cursor >= 4096 then cursor = minID end
        local nextID = cursor
        while nextID < 4096 and interfaces:GetComponent(collection.interfaceID,
            collection.staticID, 0, nextID) ~= nil do nextID = nextID + 1 end
        if nextID >= 4096 and cursor > minID then
            nextID = minID
            while nextID < cursor and interfaces:GetComponent(collection.interfaceID,
                collection.staticID, 0, nextID) ~= nil do nextID = nextID + 1 end
            if nextID >= cursor then nextID = 4096 end
        end
        assert(nextID < 4096, "Unified Logs could not find a free category-zero UI ID")
        if key ~= nil then cat0Cursors[key] = nextID + 1 end
        return ui.Layer.new(parent, 0, nextID)
    end
    assert(type(collection.IterateDynamicComponents) == "function",
        "Unified Logs could not inspect the UI allocation namespace")
    local used, visited, pending = {}, {}, { collection }
    while #pending > 0 do
        local current = table.remove(pending)
        current:IterateDynamicComponents(function(component)
            if component.categoryID == 0 then used[component.dynamicID] = true end
            -- Native text and sprite leaves occupy IDs without exposing children.
            local key = type(component.categoryID) == "number" and type(component.dynamicID) == "number"
                and (component.categoryID * 4096 + component.dynamicID) or component
            if not visited[key] and type(component.IterateDynamicComponents) == "function" then
                visited[key] = true
                pending[#pending + 1] = component
            end
            return false
        end)
    end
    local nextID = parent == collection and 0 or parent.dynamicID + 1
    while used[nextID] do nextID = nextID + 1 end
    assert(nextID < 4096, "Unified Logs could not find a free category-zero UI ID")
    if parent == collection then return ui.Layer.new(parent) end
    return ui.Layer.new(parent, 0, nextID)
end

-- Drop stale PrettyUI occupancy snapshots before rebuilding pooled controls.
function UI.RefreshComponentIDs(parent)
    if prettyui.RefreshComponentIDs ~= nil then prettyui.RefreshComponentIDs(parent) end
end

-- Preserve the full-size, clickthrough ownership root used by pages and windows.
function UI.RootLayer(parent)
    local root = UI.ContentLayer(parent)
    root:SetSize(0, 0, 1, 1)
    root.clickthrough = true
    return root
end

-- Fast O(1) collision-safe allocation for raw leaf primitives ascending from
-- category 128 through 234 (wrapping to 1..127 only past 25,145 leaves) so
-- Unified Logs avoids PrettyUI's per-component tree walks, preserves creation
-- z-order across category boundaries, and stays isolated from PrettyUI widgets.
function UI.NewComponent(nativeType, parent)
    assert(prettyui ~= nil and type(prettyui.NewComponent) == "function",
        "Unified Logs requires PrettyUI 1.3.0 or newer. Update PrettyUI and reload the plugin.")
    local collection = parent.categoryID == -1 and parent or (parent.parentStatic or parent)
    if parent ~= collection then
        local state = verifiedDirectHost(collection, parent)
        if state ~= nil then
            local interfaces = state.interfaces
            local interfaceID, staticID = state.interfaceID, state.staticID
            local cursor = state.cursor
            for offset = 0, LEAF_CAPACITY - 1 do
                local slot = (cursor + offset) % LEAF_CAPACITY
                local categoryOffset = math.floor(slot / IDS_PER_CATEGORY)
                local categoryID = ((LEAF_START_CATEGORY - 1 + categoryOffset) % LAST_CATEGORY) + 1
                local dynamicID = slot % IDS_PER_CATEGORY
                if interfaces:GetComponent(interfaceID, staticID, categoryID, dynamicID) == nil then
                    state.cursor = (slot + 1) % LEAF_CAPACITY
                    return nativeType.new(parent, categoryID, dynamicID)
                end
            end
            error("Unified Logs could not find a free automatic UI ID", 2)
        end
    end
    return prettyui.NewComponent(nativeType, parent, { categoryID = "auto" })
end

-- Remove a component cursor
function UI.RemoveCursor(component)
    if component == nil then return end
    if component.opConfig ~= nil and component.opConfig.ClearOpCursors ~= nil then
        component.opConfig:ClearOpCursors()
    end
    if component.cursorConfig ~= nil then component.cursorConfig.mouseOverCursor = -1 end
end

-- Bind a rectangle to a component
function UI.BindRectangle(result, x, y, width, height, colour)
    result:SetPos(x, y)
    result:SetSize(width, height)
    result.fill = true
    result.rgba = colour
    result.clickthrough = true
    result.hidden = false
    return result
end

-- Create a rectangle
function UI.Rectangle(parent, x, y, width, height, colour)
    return UI.BindRectangle(UI.NewComponent(ui.Rectangle, parent), x, y, width, height, colour)
end

-- Bind text to a component
function UI.BindText(result, value, x, y, width, height, options)
    options = options or {}
    result:SetPos(x, y)
    result:SetSize(width, height)
    result.content = tostring(value or "")
    result.font = options.font or id.Font.MUSEO_SANS_15PT_REGULAR
    result.rgba = options.colour or 0xE7D7B0FF
    result.isShadowed = options.shadowed ~= false
    result.maxLines = options.maxLines or 1
    result.alignVertical = options.alignVertical or ui.AlignMode.CENTRE
    if options.alignHorizontal ~= nil then result.alignHorizontal = options.alignHorizontal end
    result.clickthrough = true
    result.hidden = false
    return result
end

-- Create text
function UI.Text(parent, value, x, y, width, height, options)
    return UI.BindText(UI.NewComponent(ui.Text, parent), value, x, y, width, height, options)
end

-- Create a frame
function UI.Frame(parent, x, y, width, height, options)
    options = type(options) == "table" and options or { colour = options }
    local thickness = math.max(1, math.floor(tonumber(options.thickness) or 1))
    local colour = options.colour or 0x5A4934FF
    local bottomColour = options.bottomColour or colour
    local edges = {
        UI.Rectangle(parent, x, y, width, thickness, colour),
        UI.Rectangle(parent, x, y + height - thickness, width, thickness, bottomColour),
        UI.Rectangle(parent, x, y, thickness, height, colour),
        UI.Rectangle(parent, x + width - thickness, y, thickness, height, colour),
    }
    if options.moveToFront ~= false then
        for _, edge in ipairs(edges) do
            edge:MoveToFront()
        end
    end
    return edges
end

-- Create clickable text
function UI.ClickableText(parent, value, x, y, width, height, options)
    options = options or {}
    local normal = options.colour or 0xD6CCB5FF
    local result = UI.Text(parent, value, x, y, width, height, options)
    result.font = options.font or id.Font.MUSEO_SANS_13PT_REGULAR
    result.rgba = normal
    result.alignHorizontal = options.alignHorizontal or ui.AlignMode.TOPLEFT
    result.clickthrough = false
    result:Subscribe(ui.Hook.ONMOUSEOVER, function()
        result.rgba = options.hoverColour or 0xFFFFFFFF
        return true
    end)
    result:Subscribe(ui.Hook.ONMOUSELEAVE, function()
        result.rgba = normal
        return true
    end)
    result:Subscribe(ui.Hook.ONCLICK, function()
        if type(options.action) == "function" then options.action() end
        return false
    end)
    if type(options.onScrollWheel) == "function" then
        result:Subscribe(
            ui.Hook.ONSCROLLWHEEL,
            function(component, delta) return options.onScrollWheel(component, delta) end
        )
    end
    return result
end

-- Forward child wheel events to their scrollable view
function UI.ForwardScrollWheel(component, view)
    if
        component == nil
        or view == nil
        or type(view._onScrollWheel) ~= "function"
        or ui.Hook.ONSCROLLWHEEL == nil
    then
        return false
    end
    component:Subscribe(ui.Hook.ONSCROLLWHEEL, function(source, delta)
        return view._onScrollWheel(source, delta)
    end)
    return true
end

-- Build full-size feature tabs
function UI.Tabs(parent, modes, activeMode, onChange)
    local entries, indexByID = {}, {}
    for index, mode in ipairs(modes) do
        entries[index] = {
            kind = "text",
            text = mode.label,
            value = mode.id,
            hoverCursor = UI.NO_CURSOR,
        }
        indexByID[mode.id] = index
    end
    return prettyui.Tabs.new(parent, entries, {
        categoryID = "auto",
        x = 0,
        y = 0,
        width = parent.width,
        height = parent.height,
        activeIndex = indexByID[activeMode] or 1,
        scrollable = false,
        tabInset = 8,
        onChange = onChange,
    }),
        indexByID
end

function UI.Lower(value) return string.lower(tostring(value or "")) end

return UI
