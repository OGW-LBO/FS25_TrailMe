--
-- FollowLights
--
-- Server only. Switches headlights and beacon of a follower and puts them back to what the player had
-- chosen. The game sends every change to the clients by itself.
--
-- OGW
--

FollowLights = {}


-- The mask also contains brake lights and indicators, only the headlights count here.
local function getHasHeadlights(vehicle)
    local lights = vehicle ~= nil and vehicle.spec_lights or nil
    return lights ~= nil and bit32.band(vehicle:getLightsTypesMask(), lights.maxLightStateMask) ~= 0
end

local function getHasBeacon(vehicle)
    return vehicle ~= nil and vehicle.spec_lights ~= nil and vehicle:getBeaconLightsVisibility() == true
end

function FollowLights.remember(vehicle)
    if vehicle.spec_lights == nil then
        return nil
    end

    local hasHeadlights, hasBeacon = getHasHeadlights(vehicle), getHasBeacon(vehicle)
    return {
        mask = vehicle:getLightsTypesMask(),
        originalHeadlights = hasHeadlights,
        originalBeacon = hasBeacon,
        headlights = hasHeadlights,
        beacon = hasBeacon,
    }
end

function FollowLights.update(vehicle, state, head, isInTrouble)
    if state == nil then
        return
    end

    local headlights = state.originalHeadlights
    if TrailMeSettings.values.lights == TrailMeSettings.LIGHTS_LIKE_LEADER then
        headlights = getHasHeadlights(head)
    elseif TrailMeSettings.values.lights == TrailMeSettings.LIGHTS_WHEN_DARK then
        headlights = not g_currentMission.environment.isSunOn
    end

    if headlights ~= state.headlights then
        state.headlights = headlights
        vehicle:updateAutomaticLights(headlights, false)
    end

    local beacon = state.originalBeacon
    if isInTrouble or TrailMeSettings.values.beacon == TrailMeSettings.BEACON_ALWAYS then
        beacon = true
    elseif TrailMeSettings.values.beacon == TrailMeSettings.BEACON_LIKE_LEADER then
        beacon = getHasBeacon(head)
    end

    if beacon ~= state.beacon then
        state.beacon = beacon
        vehicle:setBeaconLightsVisibility(beacon)
    end
end

function FollowLights.restore(vehicle, state)
    if state == nil then
        return
    end

    if state.headlights ~= state.originalHeadlights then
        vehicle:setLightsTypesMask(state.mask)
    end
    if state.beacon ~= state.originalBeacon then
        vehicle:setBeaconLightsVisibility(state.originalBeacon)
    end
end
