--
-- FollowServer
--
-- Server only. Checks what players ask for and is the only place that changes a line.
--
-- OGW
--

FollowServer = {}

-- the position a client sees is a little older than the one of the server, in m
FollowServer.DISTANCE_TOLERANCE = 10


local function getRequester(connection)
    if connection == nil then
        return { userId = g_localPlayer.userId, farmId = g_currentMission:getFarmId(), isAdmin = true }
    end

    local user = g_currentMission.userManager:getUserByConnection(connection)
    if user == nil then
        return nil
    end

    local farm = g_farmManager:getFarmByUserId(user:getId())
    return {
        userId = user:getId(),
        farmId = farm ~= nil and farm.farmId or nil,
        isAdmin = user:getIsMasterUser(),
        connection = connection,
    }
end

local function getHasAccess(requester, vehicle)
    return requester.farmId ~= nil
        and g_currentMission.accessHandler:canFarmAccess(requester.farmId, vehicle, false)
end

local function getIsNear(vehicle, other)
    local radius = TrailMeSettings.values.searchRadius + FollowServer.DISTANCE_TOLERANCE
    return Combination.getDistance(vehicle, other) <= radius
end


function FollowServer.handleRequest(connection, action, ownVehicle, other)
    local requester = getRequester(connection)
    if requester == nil then
        return
    end

    if action == TrailMeRequestEvent.ACTION_STOP_EVERYTHING then
        if requester.isAdmin then
            FollowServer.stopEverything()
        end
        return
    end

    if not Combination.getIsAvailable(ownVehicle) or Combination.getDriverId(ownVehicle) ~= requester.userId then
        return
    end
    ownVehicle = ownVehicle.rootVehicle

    local id, name
    if action == TrailMeRequestEvent.ACTION_STOP_LINE then
        id = FollowServer.stopLine(ownVehicle)
    elseif not Combination.getIsAvailable(other) then
        id = "notAvailable"
    elseif action == TrailMeRequestEvent.ACTION_START then
        id = FollowServer.requestStart(requester, ownVehicle, other.rootVehicle)
    elseif action == TrailMeRequestEvent.ACTION_STOP then
        id = FollowServer.requestStop(requester, ownVehicle, other.rootVehicle)
    elseif action == TrailMeRequestEvent.ACTION_HAND_OVER then
        id, name = FollowServer.requestHandover(ownVehicle, other.rootVehicle)
    end

    if id ~= nil then
        FollowMessages.reply(connection, id, name)
    end
end

function FollowServer.requestStart(requester, ownVehicle, vehicle)
    if TrailMeVehicle.getSpec(vehicle) == nil or vehicle == ownVehicle
            or FollowerChain.getIsFollowing(vehicle) or Combination.getDriverId(vehicle) ~= nil then
        return "notAvailable"
    elseif Combination.getIsHelperActive(vehicle) then
        return "helperActive"
    elseif not getHasAccess(requester, vehicle) then
        return "notAllowed"
    elseif not getIsNear(ownVehicle, vehicle) then
        return "tooFar"
    end

    -- Somebody may have left a line behind this vehicle when getting out, it comes along.
    local line = FollowerChain.getLine(ownVehicle)
    local numFollowers = #line + 1 + #FollowerChain.getLine(vehicle)
    if numFollowers > TrailMeSettings.values.maxFollowers then
        return "lineFull"
    end

    TrailMeVehicle.setLeader(vehicle, line[#line] or ownVehicle)
    return #line > 0 and "joined" or "started"
end

function FollowServer.requestStop(requester, ownVehicle, vehicle)
    if not FollowerChain.getIsFollowing(vehicle) then
        return "notAvailable"
    end

    local isOwnLine = FollowerChain.getHead(vehicle) == ownVehicle
    if not isOwnLine and not requester.isAdmin and not getHasAccess(requester, vehicle) then
        return "notAllowed"
    end

    FollowServer.release(vehicle)
    return "stopped"
end

-- The line joins the back of the line the other player already has.
function FollowServer.requestHandover(ownVehicle, otherVehicle)
    local line = FollowerChain.getLine(ownVehicle)
    if #line == 0 then
        return "noFollowers"
    elseif otherVehicle == ownVehicle or Combination.getDriverId(otherVehicle) == nil
            or Combination.getIsHelperActive(otherVehicle) or FollowerChain.getIsFollowing(otherVehicle) then
        return "noPlayerNearby"
    elseif not getIsNear(ownVehicle, otherVehicle) then
        return "tooFar"
    end

    local otherLine = FollowerChain.getLine(otherVehicle)
    if #line + #otherLine > TrailMeSettings.values.maxFollowers then
        return "handoverFull"
    end

    TrailMeVehicle.setLeader(line[1], otherLine[#otherLine] or otherVehicle)
    FollowMessages.sendToLine("received", line[1], otherVehicle)

    local user = g_currentMission.userManager:getUserByUserId(Combination.getDriverId(otherVehicle))
    return "handedOver", user ~= nil and user:getNickname() or nil
end


function FollowServer.stopLine(ownVehicle)
    local line = FollowerChain.getLine(ownVehicle)
    for index = #line, 1, -1 do
        TrailMeVehicle.clearLeader(line[index])
    end
    return #line > 0 and "allStopped" or "noFollowers"
end

function FollowServer.stopEverything()
    local vehicles = {}
    for vehicle in pairs(FollowerChain.followers) do
        table.insert(vehicles, vehicle)
    end
    for _, vehicle in ipairs(vehicles) do
        TrailMeVehicle.clearLeader(vehicle)
    end
    return #vehicles
end

-- Takes a vehicle out of its line. The one behind it closes the gap and keeps to the driven path.
function FollowServer.release(vehicle, reason)
    local leader = FollowerChain.getLeader(vehicle)
    if not Combination.getIsAvailable(leader) then
        FollowServer.dissolve(vehicle, reason)
        return
    end

    local follower = FollowerChain.getFollower(vehicle)
    local trail = TrailMeVehicle.getSpec(vehicle).trail
    TrailMeVehicle.clearLeader(vehicle)
    if follower ~= nil then
        TrailMeVehicle.setLeader(follower, leader, trail)
    end

    if reason ~= nil then
        FollowMessages.sendToLine(reason, vehicle, FollowerChain.getHead(leader))
    end
end

-- Ends the line from the given vehicle to its last one.
function FollowServer.dissolve(vehicle, reason)
    local head = FollowerChain.getHead(vehicle)
    local line = FollowerChain.getLine(vehicle)
    for index = #line, 1, -1 do
        TrailMeVehicle.clearLeader(line[index])
    end
    TrailMeVehicle.clearLeader(vehicle)

    if reason ~= nil then
        FollowMessages.sendToLine(reason, vehicle, head)
    end
end

-- A sold or reset vehicle must not tear the line apart.
function FollowServer.onVehicleDeleted(vehicle)
    local follower = FollowerChain.getFollower(vehicle)
    if FollowerChain.getIsFollowing(vehicle) then
        FollowServer.release(vehicle, follower ~= nil and "lineClosed" or nil)
    elseif follower ~= nil then
        FollowServer.dissolve(follower, "endLeaderGone")
    end
end
