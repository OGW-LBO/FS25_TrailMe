--
-- TrailMeConsole
--
-- Console commands for servers without a menu and for looking for faults.
--
-- OGW
--

TrailMeConsole = {}

TrailMeConsole.COMMANDS = {
    { name = "fmInfo", description = "Shows settings and state", method = "showInfo" },
    { name = "fmSet", description = "Changes a setting: fmSet <name> <value>", method = "setValue" },
    { name = "fmFolge", description = "Does the same as the key", method = "toggle" },
    { name = "fmDebug", description = "Shows the values of all followers", method = "showFollowers" },
    { name = "fmStopp", description = "Stops all followers", method = "stopAll" },
}


function TrailMeConsole.register()
    for _, command in ipairs(TrailMeConsole.COMMANDS) do
        addConsoleCommand(command.name, command.description, command.method, TrailMeConsole)
    end
end

function TrailMeConsole.unregister()
    for _, command in ipairs(TrailMeConsole.COMMANDS) do
        removeConsoleCommand(command.name)
    end
end


function TrailMeConsole:showInfo()
    local lines = {}
    for _, definition in ipairs(TrailMeSettings.LIST) do
        table.insert(lines, string.format("%-18s = %g  (%g - %g)", definition.id,
            TrailMeSettings.values[definition.id], definition.min, definition.max))
    end

    local ownVehicle = g_dedicatedServer == nil and FollowControls.getOwnVehicle() or nil
    if ownVehicle ~= nil then
        local vehicle = FollowControls.findNearest(ownVehicle, FollowControls.getIsFree)
        table.insert(lines, "own vehicle        = " .. ownVehicle:getName())
        table.insert(lines, "next free vehicle  = " .. (vehicle ~= nil and vehicle:getName() or "none"))
    end
    table.insert(lines, "followers          = " .. table.size(FollowerChain.followers))
    return table.concat(lines, "\n")
end

function TrailMeConsole:setValue(name, value)
    local definition = TrailMeSettings.find(name)
    if definition == nil then
        return "Usage: fmSet <name> <value>, fmInfo lists the names"
    elseif tonumber(value) == nil then
        return "The value has to be a number"
    elseif not TrailMeSettings.change(definition, tonumber(value)) then
        return "Only an administrator may change this setting"
    end

    if g_dedicatedServer == nil then
        SettingsRows.refresh()
    end
    if definition.isLocal or TrailMeSettings.getIsServer() then
        return string.format("%s = %g", definition.id, TrailMeSettings.values[definition.id])
    end
    return "Sent to the server"
end

function TrailMeConsole:toggle()
    if g_dedicatedServer ~= nil then
        return "Not available on a dedicated server"
    end
    FollowControls.toggle()
    return "Done"
end

function TrailMeConsole:showFollowers()
    if not TrailMeSettings.getIsServer() then
        return "Only the server knows these values"
    end

    local lines = {}
    for vehicle in pairs(FollowerChain.followers) do
        local spec = TrailMeVehicle.getSpec(vehicle)
        local driver = spec.driver
        table.insert(lines, string.format("%s follows %s", vehicle:getName(), spec.leader:getName()))
        table.insert(lines, string.format("  speed %.1f of %.1f km/h, leader %.1f km/h",
            vehicle:getLastSpeed(), driver.speed * 3.6, driver.leaderSpeed * 3.6))
        table.insert(lines, string.format("  gap %.1f m, obstacle %.1f m, holding %s, blocked %s",
            driver.gap, driver.obstacleDistance, tostring(driver.isHolding), tostring(driver.isBlocked)))
        table.insert(lines, string.format("  look ahead %.1f m, path %.1f m, front %.1f m, leader rear %.1f m",
            driver.lookAhead, spec.trail:getLength(), driver.front, driver.leaderRear))
    end
    return #lines > 0 and table.concat(lines, "\n") or "No vehicle is following"
end

function TrailMeConsole:stopAll()
    if TrailMeSettings.getIsServer() then
        return string.format("%d vehicles stopped", FollowServer.stopEverything())
    elseif g_currentMission.isMasterUser then
        TrailMeRequestEvent.send(TrailMeRequestEvent.ACTION_STOP_EVERYTHING)
    else
        FollowControls.stopLine()
    end
    return "Sent to the server"
end
