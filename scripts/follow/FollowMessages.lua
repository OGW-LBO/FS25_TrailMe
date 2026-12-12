--
-- FollowMessages
--
-- All notifications of the mod. The server sends the index of a message, the text is looked up on the
-- computer that shows it.
--
-- OGW
--

FollowMessages = {}

FollowMessages.LIST = {
    "started", "joined", "received", "stopped", "allStopped", "noFollowers", "noneNearby", "onlyInVehicle",
    "lineFull", "noPlayerNearby", "handedOver", "handoverFull", "notAllowed", "notAvailable", "tooFar",
    "helperActive",
    "endLeaderGone", "endEntered", "endEngine", "endTooFar", "endStuck", "endDriverGone", "endHelper",
    "lineClosed", "warnStuck", "warnFuel", "warnDistance", "warnObstacle",
}

FollowMessages.INDEX = {}
for index, id in ipairs(FollowMessages.LIST) do
    FollowMessages.INDEX[id] = index
end


function FollowMessages.show(id, name)
    local text = g_i18n:getText("trailMe_msg_" .. id)
    if name ~= nil and name ~= "" then
        text = string.format("%s: %s", text, name)
    end
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO, text)
end

-- Shows a message to the player leading the line. If nobody is at the wheel, for example while a gate is
-- being opened, everybody of the farm gets it.
function FollowMessages.showForLine(id, head, farmId)
    if g_dedicatedServer ~= nil or g_localPlayer == nil then
        return
    end

    local isConcerned
    if head ~= nil and Combination.getDriverId(head) ~= nil then
        isConcerned = head == FollowControls.getOwnVehicle()
    else
        isConcerned = farmId ~= FarmManager.SPECTATOR_FARM_ID and farmId == g_currentMission:getFarmId()
    end

    if isConcerned then
        FollowMessages.show(id)
    end
end

-- Server only: tells the line the given follower belongs to.
function FollowMessages.sendToLine(id, vehicle, head)
    if head ~= nil and not Combination.getIsAvailable(head) then
        head = nil
    end

    local farmId = vehicle:getOwnerFarmId()
    g_server:broadcastEvent(TrailMeMessageEvent.newForLine(id, head, farmId), false)
    FollowMessages.showForLine(id, head, farmId)
end

-- Server only: answers the player who pressed the key. Without a connection that is the local player.
function FollowMessages.reply(connection, id, name)
    if connection == nil then
        FollowMessages.show(id, name)
    else
        connection:sendEvent(TrailMeMessageEvent.newReply(id, name))
    end
end
