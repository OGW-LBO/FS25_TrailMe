--
-- TrailMe
--
-- Entry point: adds the specialization to the vehicle types and connects the modules with the map.
--
-- OGW
--

TrailMe = {}

TrailMe.LOG_PREFIX = "[TrailMe] "

-- Only valid while the mod is being loaded, later the variable belongs to another mod.
TrailMe.SETTINGS_DIRECTORY = g_currentModSettingsDirectory
TrailMe.SPECIALIZATION_NAME = string.format("%s.trailMe", g_currentModName)


function TrailMe.addSpecialization(typeManager)
    if typeManager.typeName ~= "vehicle" then
        return
    end

    local numTypes = 0
    for typeName, typeEntry in pairs(typeManager:getTypes()) do
        if TrailMeVehicle.prerequisitesPresent(typeEntry.specializations)
                and typeEntry.specializationsByName[TrailMe.SPECIALIZATION_NAME] == nil
                and typeManager:addSpecialization(typeName, TrailMe.SPECIALIZATION_NAME) then
            numTypes = numTypes + 1
        end
    end
    Logging.info("%sAdded to %d vehicle types", TrailMe.LOG_PREFIX, numTypes)
end

TypeManager.validateTypes = Utils.prependedFunction(TypeManager.validateTypes, TrailMe.addSpecialization)


function TrailMe:loadMap()
    TrailMeSettings.loadFromFile()
    TrailMeConsole.register()
    g_messageCenter:subscribeOneshot(MessageType.CURRENT_MISSION_LOADED, TrailMe.onMissionLoaded, TrailMe)
end

function TrailMe:onMissionLoaded()
    if not TrailMeSettings.getIsServer() then
        g_client:getServerConnection():sendEvent(TrailMeSettingsEvent.newRequest())
    end
end

function TrailMe:deleteMap()
    g_messageCenter:unsubscribeAll(TrailMe)
    TrailMeConsole.unregister()
    FollowerChain.followers = {}
    if g_dedicatedServer == nil then
        FollowHud.delete()
    end
end

function TrailMe:update(dt)
    if TrailMeSettings.getIsServer() then
        TrailMeVehicle.updateSleepingFollowers(dt)
    end
    if g_dedicatedServer == nil and g_localPlayer ~= nil then
        SettingsRows.update()
    end
end

function TrailMe:draw()
    if g_dedicatedServer == nil then
        FollowHud.draw()
    end
end

addModEventListener(TrailMe)
