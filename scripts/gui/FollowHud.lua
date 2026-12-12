--
-- FollowHud
--
-- Client only. Shows who is following, as one more line below the notifications of the game.
--
-- OGW
--

FollowHud = {}

FollowHud.FREE_TEXT_SIZE = 16
FollowHud.FREE_SHADOW_OFFSET = 1

FollowHud.progressHeight = 0
FollowHud.progressIndex = 0


-- The game hides all progress bars again while drawing them, so their height has to be taken before.
function FollowHud.measureProgressBars(display)
    local height = 0
    for _, bar in ipairs(display.progressBars) do
        if bar.isVisible then
            height = height + display.notificationOffsetY + FollowHud.getBarHeight(display, bar)
        end
    end

    if height > 0 then
        height = height + display.progressBarSectionOffsetY
    end
    FollowHud.progressHeight = height
    FollowHud.progressIndex = g_updateLoopIndex
end

function FollowHud.getBarHeight(display, bar)
    local title = bar.title ~= nil and utf8ToUpper(bar.title .. (bar.text ~= nil and ": " or "")) or ""
    local text = bar.text ~= nil and utf8ToUpper(bar.text) or ""

    setTextBold(true)
    local titleWidth = getTextWidth(display.progressBarTextSize, title)
    local textWidth = getTextWidth(display.progressBarTextSize, text)
    setTextBold(false)
    if titleWidth + textWidth > display.textMaxWidth and titleWidth > textWidth then
        titleWidth = display.textMaxWidth - textWidth
    end

    setTextWrapWidth(math.max(display.textMaxWidth - titleWidth, 0))
    local textHeight = getTextHeight(display.progressBarTextSize, text)
    setTextWrapWidth(0)
    return textHeight + display.textOffsetY * 2 + display.barHeight
end

if g_dedicatedServer == nil then
    SideNotification.draw = Utils.prependedFunction(SideNotification.draw, FollowHud.measureProgressBars)
end


local function getText(line)
    if #line == 1 then
        return string.format("%s %s", g_i18n:getText("trailMe_hud_single"), line[1]:getName())
    end
    return string.format("%s %d", g_i18n:getText("trailMe_hud_several"), #line)
end

local function getBackground()
    if FollowHud.background == nil then
        local r, g, b, a = unpack(HUD.COLOR.BACKGROUND)
        FollowHud.background = {}
        for _, part in ipairs({ "left", "center", "right" }) do
            local overlay = g_overlayManager:createOverlay("gui.rectangle_" .. part, 0, 0, 0, 0)
            overlay:setColor(r, g, b, a)
            FollowHud.background[part] = overlay
        end
    end
    return FollowHud.background
end

local function renderPart(overlay, x, y, width, height)
    overlay:setDimension(width, height)
    overlay:setPosition(x, y)
    overlay:render()
end

-- Position below everything the game shows there at the moment.
local function getLineY(display, posY)
    local numLines = math.min(#display.notificationQueue, SideNotification.MAX_NOTIFICATIONS) + 1
    if display.isSaving then
        numLines = numLines + 1
    end

    local progressHeight = g_updateLoopIndex - FollowHud.progressIndex <= 2 and FollowHud.progressHeight or 0
    return posY - progressHeight - numLines * (display.bgRight.height + display.notificationOffsetY)
end

local function drawBelowNotifications(display, text)
    local posX, posY = display:getPosition()
    local capWidth, height = display.bgRight.width, display.bgRight.height
    local y = getLineY(display, posY)
    local background = getBackground()

    setTextBold(true)
    local width = getTextWidth(display.textSize, text)
    renderPart(background.right, posX - capWidth, y, capWidth, height)
    renderPart(background.center, posX - capWidth - width, y, width, height)
    renderPart(background.left, posX - 2 * capWidth - width, y, capWidth, height)

    setTextAlignment(RenderText.ALIGN_RIGHT)
    setTextColor(unpack(HUD.COLOR.ACTIVE))
    renderText(posX - capWidth, y + display.textOffsetY, display.textSize, text)
end

local function drawFree(display, text)
    local x, y = TrailMeSettings.values.hudX, TrailMeSettings.values.hudY
    local size = display:scalePixelToScreenHeight(FollowHud.FREE_TEXT_SIZE)
    local shadowX, shadowY = display:scalePixelValuesToScreenVector(FollowHud.FREE_SHADOW_OFFSET,
        -FollowHud.FREE_SHADOW_OFFSET)

    setTextBold(true)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextColor(0, 0, 0, 0.75)
    renderText(x + shadowX, y + shadowY, size, text)
    setTextColor(unpack(HUD.COLOR.ACTIVE))
    renderText(x, y, size, text)
end


function FollowHud.draw()
    if TrailMeSettings.values.showTrail == 1 then
        FollowHud.drawTrails()
    end

    local mode = TrailMeSettings.values.hudMode
    local hud = g_currentMission.hud
    if mode == TrailMeSettings.HUD_OFF or g_gui.currentGui ~= nil or hud.isVisible == false
            or hud.sideNotification == nil then
        return
    end

    local line = FollowerChain.getLine(FollowControls.getOwnVehicle())
    if #line == 0 then
        return
    end

    if mode == TrailMeSettings.HUD_FREE then
        drawFree(hud.sideNotification, getText(line))
    else
        drawBelowNotifications(hud.sideNotification, getText(line))
    end

    setTextColor(1, 1, 1, 1)
    setTextBold(false)
    setTextAlignment(RenderText.ALIGN_LEFT)
end

-- Only the server knows the paths, so a client on a server does not see any.
function FollowHud.drawTrails()
    if not TrailMeSettings.getIsServer() then
        return
    end

    for vehicle in pairs(FollowerChain.followers) do
        local trail = TrailMeVehicle.getSpec(vehicle).trail
        for index = trail.cursor, trail.last - 1 do
            local x1, y1, z1 = trail:getPoint(index)
            local x2, y2, z2 = trail:getPoint(index + 1)
            drawDebugLine(x1, y1 + 0.3, z1, 0, 0.8, 0, x2, y2 + 0.3, z2, 0, 0.8, 0)
        end
    end
end

function FollowHud.delete()
    if FollowHud.background ~= nil then
        for _, overlay in pairs(FollowHud.background) do
            overlay:delete()
        end
        FollowHud.background = nil
    end
end
