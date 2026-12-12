--
-- TrailMeSettings
--
-- Definitions, values and storage of the settings. The server decides about everything that affects
-- driving, a client only keeps its own display settings.
--
-- OGW
--

TrailMeSettings = {}

TrailMeSettings.FILE_NAME = "settings.xml"

TrailMeSettings.LIGHTS_OFF = 0
TrailMeSettings.LIGHTS_LIKE_LEADER = 1
TrailMeSettings.LIGHTS_WHEN_DARK = 2

TrailMeSettings.BEACON_OFF = 0
TrailMeSettings.BEACON_LIKE_LEADER = 1
TrailMeSettings.BEACON_ALWAYS = 2

TrailMeSettings.HUD_OFF = 0
TrailMeSettings.HUD_TOP_RIGHT = 1
TrailMeSettings.HUD_FREE = 2

-- The order is also the order on the network and in the menu. legacyId is the name up to version 1.1.
TrailMeSettings.LIST = {
    { id = "distance", legacyId = "abstand", default = 10, min = 3, max = 60,
        choices = { 3, 5, 8, 10, 12, 15, 20, 25, 30, 40, 50, 60 }, unit = "m" },
    { id = "maxSpeed", legacyId = "maxTempo", default = 60, min = 5, max = 90,
        choices = { 5, 10, 15, 20, 25, 30, 40, 50, 60, 75, 90 }, unit = "km/h" },
    { id = "brakeForObstacles", default = 1, min = 0, max = 1,
        choices = { 0, 1 }, texts = { "trailMe_off", "trailMe_on" } },
    { id = "stuckTime", legacyId = "festSekunden", default = 30, min = 10, max = 300,
        choices = { 12, 20, 30, 45, 60, 120 }, unit = "s" },
    { id = "abandonTime", legacyId = "leerlaufSekunden", default = 120, min = 10, max = 1800,
        choices = { 10, 30, 60, 120, 300, 600, 1800 }, unit = "s" },
    { id = "maxFollowers", legacyId = "maxFolger", default = 4, min = 1, max = 10,
        choices = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 } },
    { id = "searchRadius", legacyId = "suchradius", default = 20, min = 5, max = 60,
        choices = { 5, 10, 15, 20, 30, 40, 60 }, unit = "m" },
    { id = "range", legacyId = "maxZielentfernung", default = 250, min = 50, max = 800,
        choices = { 50, 100, 150, 250, 400, 600, 800 }, unit = "m" },
    { id = "lights", legacyId = "licht", default = 1, min = 0, max = 2,
        choices = { 0, 1, 2 }, texts = { "trailMe_off", "trailMe_likeLeader", "trailMe_whenDark" } },
    { id = "beacon", legacyId = "warnleuchte", default = 1, min = 0, max = 2,
        choices = { 0, 1, 2 }, texts = { "trailMe_off", "trailMe_likeLeader", "trailMe_always" } },
    { id = "hudMode", legacyId = "hudAnzeigen", default = 1, min = 0, max = 2, isLocal = true,
        choices = { 0, 1, 2 }, texts = { "trailMe_off", "trailMe_topRight", "trailMe_freePosition" } },
    { id = "showTrail", legacyId = "spurZeigen", default = 0, min = 0, max = 1, isLocal = true,
        choices = { 0, 1 }, texts = { "trailMe_off", "trailMe_on" } },
    { id = "hudX", legacyId = "hudX", default = 0.015, min = 0, max = 1, isLocal = true },
    { id = "hudY", legacyId = "hudY", default = 0.30, min = 0, max = 1, isLocal = true },
}

-- values is what applies right now, stored is what belongs into the file of this computer
TrailMeSettings.values = {}
TrailMeSettings.stored = {}

for index, definition in ipairs(TrailMeSettings.LIST) do
    definition.index = index
    TrailMeSettings.values[definition.id] = definition.default
    TrailMeSettings.stored[definition.id] = definition.default
end


function TrailMeSettings.getIsServer()
    return g_currentMission ~= nil and g_currentMission:getIsServer()
end

function TrailMeSettings.getIsAdmin()
    return TrailMeSettings.getIsServer() or g_currentMission.isMasterUser == true
end

function TrailMeSettings.getCanEdit(definition)
    return definition.isLocal or TrailMeSettings.getIsAdmin()
end

function TrailMeSettings.find(name)
    for _, definition in ipairs(TrailMeSettings.LIST) do
        if definition.id == name or definition.legacyId == name then
            return definition
        end
    end
    return nil
end

function TrailMeSettings.sanitize(definition, value)
    if value == nil or value ~= value then
        return nil
    end

    value = math.clamp(value, definition.min, definition.max)
    if definition.texts ~= nil then
        value = math.floor(value + 0.5)
    end
    return value
end


-- A client only asks for a change, the new value arrives with the answer of the server.
function TrailMeSettings.change(definition, value)
    value = TrailMeSettings.sanitize(definition, value)
    if value == nil or not TrailMeSettings.getCanEdit(definition) then
        return false
    end

    if definition.isLocal or TrailMeSettings.getIsServer() then
        TrailMeSettings.apply(definition, value)
    else
        g_client:getServerConnection():sendEvent(TrailMeSettingsEvent.newChange(definition, value))
    end
    return true
end

function TrailMeSettings.apply(definition, value)
    TrailMeSettings.values[definition.id] = value
    TrailMeSettings.stored[definition.id] = value
    TrailMeSettings.saveToFile()

    if not definition.isLocal and g_server ~= nil then
        g_server:broadcastEvent(TrailMeSettingsEvent.newSnapshot(), false)
    end
end


function TrailMeSettings.loadFromFile()
    if TrailMe.SETTINGS_DIRECTORY == nil then
        return
    end

    local path = TrailMe.SETTINGS_DIRECTORY .. TrailMeSettings.FILE_NAME
    local xmlFile = XMLFile.loadIfExists("trailMeSettings", path)
    if xmlFile == nil then
        TrailMeSettings.saveToFile()
        return
    end

    for _, definition in ipairs(TrailMeSettings.LIST) do
        local value = xmlFile:getFloat("trailMe." .. definition.id)
        if value == nil and definition.legacyId ~= nil then
            value = xmlFile:getFloat("folgeMir." .. definition.legacyId)
        end

        value = TrailMeSettings.sanitize(definition, value)
        if value ~= nil then
            TrailMeSettings.values[definition.id] = value
            TrailMeSettings.stored[definition.id] = value
        end
    end
    xmlFile:delete()

    Logging.info("%sSettings loaded from %s", TrailMe.LOG_PREFIX, path)
end

function TrailMeSettings.saveToFile()
    if TrailMe.SETTINGS_DIRECTORY == nil then
        return
    end

    createFolder(TrailMe.SETTINGS_DIRECTORY)
    local path = TrailMe.SETTINGS_DIRECTORY .. TrailMeSettings.FILE_NAME
    local xmlFile = XMLFile.create("trailMeSettings", path, "trailMe")
    if xmlFile == nil then
        Logging.warning("%sCould not write %s", TrailMe.LOG_PREFIX, path)
        return
    end

    for _, definition in ipairs(TrailMeSettings.LIST) do
        xmlFile:setFloat("trailMe." .. definition.id, TrailMeSettings.stored[definition.id])
    end
    xmlFile:save()
    xmlFile:delete()
end
