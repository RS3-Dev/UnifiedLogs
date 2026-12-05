-- Render a consistent animated loading state across pages and tabs.
local UI = require("Resources/Shared/ui/components")

local LoadingState = {}
LoadingState.__index = LoadingState

local GOLD = 0xF2C66DFF
local MUTED = 0xC9BEA4FF
local BACKDROP = 0x17140FFF
local TRACK = 0x0D0C09FF
local BORDER = 0x574936FF
local SPINNER_SIZE = 56
local BAR_WIDTH = 220
local BAR_HEIGHT = 6

function LoadingState.new(parent, options)
    options = options or {}
    local self = setmetatable({}, LoadingState)
    local width = options.width or (parent and parent.width) or 400
    local height = options.height or (parent and parent.height) or 240
    local spinnerSize = math.max(24, math.min(72, tonumber(options.spinnerSize) or SPINNER_SIZE))

    self.root = UI.ContentLayer(parent)
    self.root:SetPos(options.x or 0, options.y or 0)
    self.root:SetSize(width, height)
    self.root.clickthrough = options.blockInput ~= true

    if options.backdrop ~= false then
        self.backdrop = UI.Rectangle(self.root, 0, 0, width, height, options.backdropColour or BACKDROP)
        if options.backdropAlpha ~= nil then self.backdrop.alpha = options.backdropAlpha end
        self.backdrop:MoveToBack()
    end

    local blockHeight = spinnerSize + 64
    local topY = math.max(12, math.floor((height - blockHeight) / 2))
    local spinnerX = math.max(0, math.floor((width - spinnerSize) / 2))
    local Spinner = prettyui ~= nil and (prettyui.Spinner or prettyui.BigSpinner) or nil
    if Spinner ~= nil and type(Spinner.new) == "function" then
        self.spinner = Spinner.new(self.root, {
            categoryID = "auto",
            x = spinnerX,
            y = topY,
            size = spinnerSize,
            autoPlay = true,
        })
    end

    local titleY = topY + spinnerSize + 8
    self.title = UI.Text(self.root, options.title or "Loading...", 16, titleY, math.max(120, width - 32), 24, {
        font = id.Font.MUSEO_SANS_13PT_BOLD,
        colour = GOLD,
        alignHorizontal = ui.AlignMode.CENTRE,
    })
    self.detail = UI.Text(self.root, options.detail or "", 16, titleY + 24, math.max(120, width - 32), 20, {
        font = id.Font.MUSEO_SANS_11PT_REGULAR,
        colour = MUTED,
        alignHorizontal = ui.AlignMode.CENTRE,
    })
    self.detail.hidden = (options.detail or "") == ""

    local barWidth = math.min(BAR_WIDTH, math.max(80, width - 64))
    local barX = math.max(0, math.floor((width - barWidth) / 2))
    local barY = titleY + 48
    self.barWidth = barWidth
    self.track = UI.Rectangle(self.root, barX, barY, barWidth, BAR_HEIGHT, TRACK)
    self.trackBorder = UI.Frame(self.root, barX - 1, barY - 1, barWidth + 2, BAR_HEIGHT + 2, {
        colour = BORDER,
        moveToFront = false,
    })
    self.fill = UI.Rectangle(self.root, barX, barY, 0, BAR_HEIGHT, GOLD)
    self:_SetBarVisible(false)

    -- Expose `.content` on the loading state so callers/tests reading `loadingMessage.content` work seamlessly.
    self.content = self.title.content
    return self
end

function LoadingState:_SetBarVisible(visible)
    local hidden = visible ~= true
    if self.track ~= nil then self.track.hidden = hidden end
    if self.fill ~= nil then self.fill.hidden = hidden or (self.fill.width or 0) <= 0 end
    for _, edge in ipairs(self.trackBorder or {}) do
        edge.hidden = hidden
    end
end

function LoadingState:SetMessage(title, detail)
    if self.title ~= nil and title ~= nil then
        self.title.content = tostring(title)
        self.content = self.title.content
    end
    if self.detail ~= nil and detail ~= nil then
        local text = tostring(detail)
        self.detail.content = text
        self.detail.hidden = text == ""
    end
end

function LoadingState:SetError(message)
    if self.spinner ~= nil and self.spinner.Stop ~= nil then
        self.spinner:Stop()
        if self.spinner.root ~= nil then self.spinner.root.hidden = true end
    end
    self:_SetBarVisible(false)
    self:SetMessage(message or "Unable to load this page.", "")
end

function LoadingState:SetProgress(done, total, detail)
    done = tonumber(done) or 0
    total = tonumber(total) or 0
    if total > 0 then
        local fraction = math.max(0, math.min(1, done / total))
        local fillWidth = math.floor(self.barWidth * fraction)
        if done > 0 and fillWidth == 0 then fillWidth = 1 end
        self.fill:SetSize(fillWidth, BAR_HEIGHT)
        self:_SetBarVisible(true)
        local label = detail or (tostring(math.floor(done)) .. " / " .. tostring(math.floor(total)))
        self:SetMessage(nil, label)
    else
        self:_SetBarVisible(false)
        if detail ~= nil then self:SetMessage(nil, detail) end
    end
end

function LoadingState:SetHidden(hidden)
    local isHidden = hidden == true
    if self.root ~= nil then self.root.hidden = isHidden end
    if self.spinner ~= nil then
        if isHidden then
            if self.spinner.Stop ~= nil then self.spinner:Stop() end
        else
            if self.spinner.Start ~= nil then self.spinner:Start() end
        end
    end
end

function LoadingState:MoveToFront()
    if self.root ~= nil then self.root:MoveToFront() end
end

function LoadingState:Destroy()
    if self.spinner ~= nil and self.spinner.Destroy ~= nil then
        self.spinner:Destroy()
    end
    self.spinner = nil
    if self.root ~= nil then self.root:Destroy() end
    self.root, self.backdrop, self.title, self.detail = nil, nil, nil, nil
    self.track, self.trackBorder, self.fill = nil, nil, nil
end

-- Show, raise, or destroy a loading overlay from a single condition.
function LoadingState.Sync(current, show, parent, options)
    if not show then
        if current ~= nil then current:Destroy() end
        return nil
    end
    if current == nil then
        options = options or {}
        if options.backdrop == nil then options.backdrop = true end
        if options.backdrop and options.backdropAlpha == nil then options.backdropAlpha = 0.85 end
        current = LoadingState.new(parent, options)
    end
    current:MoveToFront()
    return current
end

return LoadingState
