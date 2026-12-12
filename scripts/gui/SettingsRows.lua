--
-- SettingsRows
--
-- Client only. Adds a section to the general settings of the in-game menu. The rows are copies of the ones
-- the game uses itself, so size, font and colours always match.
--
-- OGW
--

SettingsRows = {}

-- frames to wait for the menu before the section is given up
SettingsRows.MAX_ATTEMPTS = 60

SettingsRows.numAttempts = 0
SettingsRows.rows = {}
SettingsRows.isUnlocked = nil


local function getTexts(definition)
    local texts = {}
    for index, choice in ipairs(definition.choices) do
        if definition.texts ~= nil then
            texts[index] = g_i18n:getText(definition.texts[index])
        elseif definition.unit ~= nil then
            texts[index] = string.format("%d %s", choice, definition.unit)
        else
            texts[index] = tostring(choice)
        end
    end
    return texts
end

-- The console accepts values in between, the menu then shows the nearest one.
local function getState(definition)
    local value = TrailMeSettings.values[definition.id]
    local state, smallestDifference = 1, math.huge
    for index, choice in ipairs(definition.choices) do
        local difference = math.abs(choice - value)
        if difference < smallestDifference then
            state, smallestDifference = index, difference
        end
    end
    return state
end

local function assignFocusIds(element)
    element.focusId = FocusManager:serveAutoFocusId()
    for _, child in ipairs(element.elements) do
        assignFocusIds(child)
    end
end

local function createHeader(page, layout)
    for _, element in ipairs(layout.elements) do
        if element.name == "sectionHeader" then
            local header = element:clone(layout)
            header.focusId = FocusManager:serveAutoFocusId()
            table.insert(page.controlsList, header)
            return header
        end
    end
    return nil
end

local function createRow(page, layout, definition)
    local box = page.multiVolumeVoiceBox:clone(layout)
    assignFocusIds(box)
    box.id = "trailMe_" .. definition.id .. "Box"

    local option, title = box.elements[1], box.elements[2]
    option.id = "trailMe_" .. definition.id
    option.target = SettingsRows
    option.onClickCallback = function(_, state)
        SettingsRows.onChanged(definition, state)
    end
    option:setTexts(getTexts(definition))
    option.elements[1]:setText(g_i18n:getText("trailMe_" .. definition.id .. "_tooltip"))
    title:setText(g_i18n:getText("trailMe_" .. definition.id .. "_title"))

    table.insert(page.controlsList, box)
    return { definition = definition, box = box, option = option }
end

-- Every section of the menu starts with the same colour again.
local function updateRowColors()
    local isAlternate = true
    for _, row in ipairs(SettingsRows.rows) do
        row.box:setImageColor(nil, unpack(InGameMenuSettingsFrame.COLOR_ALTERNATING[isAlternate]))
        isAlternate = not isAlternate
    end
end


function SettingsRows.onChanged(definition, state)
    local value = definition.choices[state]
    if value == nil or not TrailMeSettings.change(definition, value) then
        SettingsRows.refresh()
    end
end

-- Shows the current values and locks the rows of the server for players without admin rights.
function SettingsRows.refresh()
    if SettingsRows.header == nil then
        return
    end

    SettingsRows.isUnlocked = TrailMeSettings.getIsAdmin()

    local title = g_i18n:getText("trailMe_section")
    if not SettingsRows.isUnlocked then
        title = string.format("%s (%s)", title, g_i18n:getText("trailMe_adminOnly"))
    end
    SettingsRows.header:setText(title)

    for _, row in ipairs(SettingsRows.rows) do
        local isLocked = not TrailMeSettings.getCanEdit(row.definition)
        row.option:setState(getState(row.definition))
        row.option:setDisabled(isLocked)
        row.option:setCanChangeState(not isLocked)
    end
end

-- The focus manager only knows the elements that were there when the page was loaded.
local function registerFocus()
    for _, row in ipairs(SettingsRows.rows) do
        local data = FocusManager.currentFocusData
        if data ~= nil and data.idToElementMapping ~= nil
                and data.idToElementMapping[row.box.focusId] == nil then
            FocusManager:loadElementFromCustomValues(row.box, nil, nil, false, false)
        end
    end
end


function SettingsRows.create()
    local menu = g_gui.screenControllers[InGameMenu]
    local page = menu ~= nil and menu.pageSettings or nil
    local layout = page ~= nil and page.generalSettingsLayout or nil
    if layout == nil or page.multiVolumeVoiceBox == nil then
        return false
    end

    -- the focus manager skips elements whose target has another name than the page
    SettingsRows.name = page.name
    SettingsRows.header = createHeader(page, layout)
    if SettingsRows.header == nil then
        return false
    end

    for _, definition in ipairs(TrailMeSettings.LIST) do
        if definition.choices ~= nil then
            table.insert(SettingsRows.rows, createRow(page, layout, definition))
        end
    end

    updateRowColors()
    layout:invalidateLayout()
    SettingsRows.refresh()

    FocusManager.setGui = Utils.appendedFunction(FocusManager.setGui, registerFocus)
    InGameMenuSettingsFrame.onFrameOpen = Utils.appendedFunction(InGameMenuSettingsFrame.onFrameOpen, function()
        updateRowColors()
        SettingsRows.refresh()
    end)
    return true
end

-- A player may log in as admin at any time, even while the page is open.
local function updateRights()
    local isUnlocked = TrailMeSettings.getIsAdmin()
    if isUnlocked ~= SettingsRows.isUnlocked then
        SettingsRows.refresh()
        Logging.info("%sSettings in the menu are now %s", TrailMe.LOG_PREFIX, isUnlocked and "unlocked" or "locked")
    end
end

function SettingsRows.update()
    if SettingsRows.header ~= nil then
        updateRights()
        return
    end
    if SettingsRows.numAttempts >= SettingsRows.MAX_ATTEMPTS then
        return
    end

    SettingsRows.numAttempts = SettingsRows.numAttempts + 1
    if not SettingsRows.create() and SettingsRows.numAttempts == SettingsRows.MAX_ATTEMPTS then
        Logging.warning("%sThe settings could not be added to the menu", TrailMe.LOG_PREFIX)
    end
end
