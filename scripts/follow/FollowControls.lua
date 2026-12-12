--
-- FollowControls
--
-- Client only. Finds out what the player means when pressing a key and asks the server for it.
--
-- OGW
--

FollowControls = {}


function FollowControls.getOwnVehicle()
    local vehicle = g_localPlayer ~= nil and g_localPlayer:getCurrentVehicle() or nil
    return vehicle ~= nil and vehicle.rootVehicle or nil
end

function FollowControls.findNearest(ownVehicle, isWanted)
    local nearest
    local nearestDistance = TrailMeSettings.values.searchRadius
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if vehicle ~= ownVehicle and vehicle.rootVehicle == vehicle and Combination.getIsAvailable(vehicle)
                and isWanted(vehicle) then
            local distance = Combination.getDistance(ownVehicle, vehicle)
            if distance <= nearestDistance then
                nearest, nearestDistance = vehicle, distance
            end
        end
    end
    return nearest
end

local function getHasAccess(vehicle)
    return g_currentMission.accessHandler:canFarmAccess(g_currentMission:getFarmId(), vehicle, false)
end

local function getIsOwnFollower(vehicle)
    return FollowerChain.getIsFollowing(vehicle) and getHasAccess(vehicle)
end

local function getHasDriver(vehicle)
    return Combination.getDriverId(vehicle) ~= nil
end

function FollowControls.getIsFree(vehicle)
    return TrailMeVehicle.getSpec(vehicle) ~= nil and not FollowerChain.getIsFollowing(vehicle)
        and not getHasDriver(vehicle) and not Combination.getIsHelperActive(vehicle) and getHasAccess(vehicle)
end


function FollowControls.toggle()
    local ownVehicle = FollowControls.getOwnVehicle()
    if ownVehicle == nil then
        FollowMessages.show("onlyInVehicle")
        return
    end

    local vehicle = FollowControls.findNearest(ownVehicle, FollowControls.getIsFree)
    if vehicle ~= nil then
        TrailMeRequestEvent.send(TrailMeRequestEvent.ACTION_START, ownVehicle, vehicle)
        return
    end

    vehicle = FollowControls.findNearest(ownVehicle, getIsOwnFollower)
    if vehicle ~= nil then
        TrailMeRequestEvent.send(TrailMeRequestEvent.ACTION_STOP, ownVehicle, vehicle)
    else
        FollowMessages.show("noneNearby")
    end
end

function FollowControls.handOver()
    local ownVehicle = FollowControls.getOwnVehicle()
    if ownVehicle == nil then
        FollowMessages.show("onlyInVehicle")
        return
    elseif #FollowerChain.getLine(ownVehicle) == 0 then
        FollowMessages.show("noFollowers")
        return
    end

    local other = FollowControls.findNearest(ownVehicle, getHasDriver)
    if other ~= nil then
        TrailMeRequestEvent.send(TrailMeRequestEvent.ACTION_HAND_OVER, ownVehicle, other)
    else
        FollowMessages.show("noPlayerNearby")
    end
end

function FollowControls.stopLine()
    local ownVehicle = FollowControls.getOwnVehicle()
    if ownVehicle == nil then
        FollowMessages.show("onlyInVehicle")
    else
        TrailMeRequestEvent.send(TrailMeRequestEvent.ACTION_STOP_LINE, ownVehicle)
    end
end


FollowControls.BINDINGS = {
    { action = "FOLGEMIR_TOGGLE", callback = FollowControls.toggle, isVisible = true },
    { action = "FOLGEMIR_UEBERGABE", callback = FollowControls.handOver, isVisible = false },
    { action = "FOLGEMIR_STOPP", callback = FollowControls.stopLine, isVisible = false },
}
