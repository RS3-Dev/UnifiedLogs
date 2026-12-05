-- Render the achievements page
local UI = require("Resources/Shared/ui/components")
local LazyTabs = require("Resources/Shared/ui/sidebar_pages")
local HoverPrefetch = require("Resources/Lib/hover_prefetch")
local CapeRequirements = require("Resources/Features/achievements/cape_requirements")
local CapeRequirementsView = require("Resources/Features/achievements/cape_requirements_view")

local AchievementsPage = {}
AchievementsPage.__index = AchievementsPage
local SNAPSHOT_CACHE = setmetatable({}, { __mode = "k" })

function AchievementsPage.new(parent, options)
    local self = setmetatable({}, AchievementsPage)
    self.options = options
    self.section = options.section
    self.state = options.state
    self.keys = options.stateKeys or { mode = "achievementMode", search = "achievementRequirementSearch",
        filter = "achievementRequirementFilter" }
    self.activeView = nil
    self.snapshot, self.snapshotReused = self:AcquireSnapshot()
    self.searchDirty = false
    self.root = UI.ContentLayer(parent)
    self.root:SetPos(options.x or 0, options.y or 0)
    self.root:SetSize(options.width, options.height)
    self.root.clickthrough = true

    if self.options.asyncBuild then
        self.prefetch = HoverPrefetch.new({
            delayTicks = 6,
            cancelOnLeave = true,
            isAllowed = function()
                if self.options.isVisible ~= nil and not self.options.isVisible() then return false end
                if self.activeView ~= nil and self.activeView.graphBuilder ~= nil then return false end
                return true
            end,
            start = function(modeID)
                if modeID == self.state[self.keys.mode] then return nil end
                local mode = self.tabHost ~= nil and self.tabHost:Mode(modeID) or nil
                if mode == nil or mode.cape == nil then return nil end
                if self.snapshot ~= nil and self.snapshot.built ~= nil and self.snapshot.built[mode.cape] ~= nil then
                    return nil
                end
                return CapeRequirements.BuildAsync(mode.cape, self.snapshot, {
                    isVisible = self.options.isVisible,
                })
            end,
        })
    end

    self.isBuilding = true
    self.tabHost = LazyTabs.new(
        self.root,
        (self.section.capeModes or self.section.modes),
        self.state[self.keys.mode],
        function(_, _, modeID)
            if self.isBuilding then return end
            self:SetMode(modeID, false)
        end,
        self.prefetch ~= nil and {
            onHover = function(modeID) self.prefetch:Hover(modeID) end,
            onHoverLeave = function(modeID) self.prefetch:Leave(modeID) end,
        } or nil
    )
    self.tabHost.shell.sidebarTitle.content = options.sidebarTitle or "CAPES"
    self.tabs = self.tabHost.tabs
    self.isBuilding = false
    self:SetMode(self.state[self.keys.mode], true)
    if self.snapshotReused and self.snapshot.Refresh then self.snapshot:Refresh() end
    return self
end

-- Reuse cached requirement graphs and states per character while refreshing quietly in the background.
function AchievementsPage:AcquireSnapshot()
    local onChanged = function()
        if self.activeView == nil then return end
        if self.activeView.RefreshProgress ~= nil then
            self.activeView:RefreshProgress()
        else
            self.activeView:ApplyFilters(true)
        end
    end
    local owner = self.options.cacheOwner
    local namespace = config and config.Achievement
    if owner ~= nil and namespace ~= nil then
        local byNamespace = SNAPSHOT_CACHE[owner]
        if byNamespace == nil then
            byNamespace = setmetatable({}, { __mode = "k" })
            SNAPSHOT_CACHE[owner] = byNamespace
        end
        local byPlayer = byNamespace[namespace]
        if byPlayer == nil then
            byPlayer = {}
            byNamespace[namespace] = byPlayer
        end
        local playerKey = tostring(self.options.playerID or "unknown")
        local cached = byPlayer[playerKey]
        if cached ~= nil then
            cached:SetCallbacks(self.options.isVisible, onChanged)
            cached:Wake()
            return cached, true
        end
        local created = CapeRequirements.NewSnapshot({
            isVisible = self.options.isVisible,
            onChanged = onChanged,
        })
        byPlayer[playerKey] = created
        return created, false
    end
    return CapeRequirements.NewSnapshot({
        isVisible = self.options.isVisible,
        onChanged = onChanged,
    }), false
end

-- Save search
function AchievementsPage:PersistSearch()
    if not self.searchDirty then return end
    self.searchDirty = false
    self.options.saveState()
end

function AchievementsPage:SetMode(modeID, force)
    local mode = self.tabHost:Mode(modeID) or (self.section.capeModes or self.section.modes)[1]
    if mode == nil or not force and self.state[self.keys.mode] == mode.id then return end

    -- Save pending search text with the selected mode
    self.searchDirty = false
    self.state[self.keys.mode] = mode.id
    self.snapshot.visible = {}
    self.activeView = select(1, self.tabHost:Activate(mode.id, true, function(_, page)
        return CapeRequirementsView.new(page, {
            width = page.width,
            height = page.height,
            cape = mode.cape,
            isVisible = self.options.isVisible,
            asyncBuild = self.options.asyncBuild,
            snapshot = self.snapshot,
            orderView = self.options.orderView or self.state.achievementOrderView,
            filterMode = self.state[self.keys.filter],
            search = self.state[self.keys.search],
            onFilterChange = function(value)
                self.state[self.keys.filter] = value
                self.options.saveState()
            end,
            onSearchChange = function(value, persist)
                self.state[self.keys.search] = value
                self.searchDirty = true
                if persist then self:PersistSearch() end
            end,
        })
    end))
    if self.prefetch ~= nil then self.prefetch:Cancel() end
    self.options.saveState()
end

function AchievementsPage:SetOrderView(value)
    local normalized = value == "tree" and "tree" or "linear"
    if self.state.achievementOrderView == normalized and self.activeView
        and self.activeView.orderView == normalized then return end
    self.state.achievementOrderView = normalized
    self.options.saveState()
    self:SetMode(self.state[self.keys.mode], true)
end

function AchievementsPage:RefreshAccountState()
    if self.snapshot.Refresh then
        self.snapshot:Refresh()
    else
        if self.snapshot.Stop then self.snapshot:Stop() end
        self.snapshot = select(1, self:AcquireSnapshot())
        self:SetMode(self.state[self.keys.mode], true)
    end
end

function AchievementsPage:Destroy()
    if self.prefetch ~= nil then self.prefetch:Destroy(); self.prefetch = nil end
    if self.snapshot.Stop then self.snapshot:Stop() end
    if self.snapshot.SetCallbacks then self.snapshot:SetCallbacks(nil, nil) end
    self:PersistSearch()
    if self.tabHost ~= nil then self.tabHost:Destroy() end
    if self.root ~= nil then self.root:Destroy() end
    self.tabHost = nil
    self.tabs = nil
    self.root = nil
end

return AchievementsPage
