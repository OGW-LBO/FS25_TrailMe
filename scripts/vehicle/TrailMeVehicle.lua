--
-- TrailMeVehicle
--
-- Specialization for everything with a seat and an engine. The server drives, a client only knows who
-- follows whom. fmFolgtGerade and fmGetZiel are also used by other mods and keep their names.
--
-- OGW
--

TrailMeVehicle = {}


function TrailMeVehicle.prerequisitesPresent(specializations)
    return SpecializationUtil.hasSpecialization(AIJobVehicle, specializations)
        and SpecializationUtil.hasSpecialization(Motorized, specializations)
        and SpecializationUtil.hasSpecialization(Enterable, specializations)
        and SpecializationUtil.hasSpecialization(Wheels, specializations)
        and not SpecializationUtil.hasSpecialization(Locomotive, specializations)
        and not SpecializationUtil.hasSpecialization(Rideable, specializations)
end

function TrailMeVehicle.registerFunctions(vehicleType)
    SpecializationUtil.registerFunction(vehicleType, "fmFolgtGerade", TrailMeVehicle.fmFolgtGerade)
    SpecializationUtil.registerFunction(vehicleType, "fmGetZiel", TrailMeVehicle.fmGetZiel)
end

function TrailMeVehicle.registerEventListeners(vehicleType)
    for _, name in ipairs({
        "onLoad", "onDelete", "onUpdate", "onReadStream", "onWriteStream", "onRegisterActionEvents",
    }) do
        SpecializationUtil.registerEventListener(vehicleType, name, TrailMeVehicle)
    end
end

function TrailMeVehicle.getSpec(vehicle)
    return vehicle["spec_" .. TrailMe.SPECIALIZATION_NAME]
end


function TrailMeVehicle:fmFolgtGerade()
    return TrailMeVehicle.getSpec(self).isFollowing
end

-- On a client the leader may arrive later than the follower, so it is looked up by its id.
function TrailMeVehicle:fmGetZiel()
    local spec = TrailMeVehicle.getSpec(self)
    if not spec.isFollowing then
        return nil
    end
    if self.isServer then
        return spec.leader
    end

    local leader = NetworkUtil.getObject(spec.leaderId)
    if leader == nil or leader.isDeleted or leader.rootVehicle == nil then
        return nil
    end
    return leader
end


function TrailMeVehicle:onLoad()
    local spec = TrailMeVehicle.getSpec(self)
    spec.isFollowing = false
    spec.actionEvents = {}
end

function TrailMeVehicle:onDelete()
    if self.isServer and not g_currentMission.isExitingGame then
        FollowServer.onVehicleDeleted(self)
    end
    FollowerChain.setIsFollowing(self, false)
end

function TrailMeVehicle:onUpdate(dt)
    if self.isServer and TrailMeVehicle.getSpec(self).isFollowing then
        TrailMeVehicle.updateFollower(self, dt)
    end
end

-- Server only.
function TrailMeVehicle.updateFollower(vehicle, dt)
    local spec = TrailMeVehicle.getSpec(vehicle)
    spec.driver:update(dt, spec.leader, spec.trail)
    if spec.isFollowing then
        vehicle:raiseActive()
    end
end

-- Server only. A vehicle that was parked far away may not get an update of its own.
function TrailMeVehicle.updateSleepingFollowers(dt)
    local vehicles = {}
    for vehicle in pairs(FollowerChain.followers) do
        local lastIndex = TrailMeVehicle.getSpec(vehicle).driver.lastUpdateIndex
        if lastIndex == nil or g_updateLoopIndex - lastIndex > 2 then
            table.insert(vehicles, vehicle)
        end
    end

    for _, vehicle in ipairs(vehicles) do
        if FollowerChain.getIsFollowing(vehicle) then
            TrailMeVehicle.updateFollower(vehicle, dt)
        end
    end
end


-- Server only. remainingTrail is the way from a vehicle that has dropped out to the new leader.
function TrailMeVehicle.setLeader(vehicle, leader, remainingTrail)
    local spec = TrailMeVehicle.getSpec(vehicle)
    spec.leader = leader

    if remainingTrail ~= nil and spec.trail ~= nil then
        spec.trail:append(remainingTrail)
    else
        spec.trail = Trail.new(getWorldTranslation(Combination.getSteeringNode(leader)))
    end

    if spec.driver == nil then
        spec.driver = FollowDriver.new(vehicle)
    else
        spec.driver:reset()
    end

    spec.isFollowing = true
    FollowerChain.setIsFollowing(vehicle, true)
    vehicle:raiseActive()

    local leaderId = NetworkUtil.getObjectId(leader)
    g_server:broadcastEvent(TrailMeStateEvent.new(vehicle, leaderId), false, nil, vehicle)
end

-- Server only.
function TrailMeVehicle.clearLeader(vehicle)
    local spec = TrailMeVehicle.getSpec(vehicle)
    if not spec.isFollowing then
        return
    end

    local driver = spec.driver
    spec.isFollowing = false
    spec.leader, spec.trail, spec.driver = nil, nil, nil
    FollowerChain.setIsFollowing(vehicle, false)
    driver:delete()

    if not vehicle.isDeleting then
        g_server:broadcastEvent(TrailMeStateEvent.new(vehicle, nil), false, nil, vehicle)
    end
end

-- Client only.
function TrailMeVehicle.setClientState(vehicle, leaderId)
    local spec = TrailMeVehicle.getSpec(vehicle)
    spec.leaderId = leaderId
    spec.isFollowing = leaderId ~= nil
    FollowerChain.setIsFollowing(vehicle, spec.isFollowing)
end


function TrailMeVehicle:onWriteStream(streamId, connection)
    local spec = TrailMeVehicle.getSpec(self)
    if streamWriteBool(streamId, spec.isFollowing) then
        NetworkUtil.writeNodeObjectId(streamId, NetworkUtil.getObjectId(spec.leader))
    end
end

function TrailMeVehicle:onReadStream(streamId, connection)
    local leaderId
    if streamReadBool(streamId) then
        leaderId = NetworkUtil.readNodeObjectId(streamId)
    end
    TrailMeVehicle.setClientState(self, leaderId)
end


-- The keys belong to the vehicle, a global binding does not work while somebody is sitting in it.
function TrailMeVehicle:onRegisterActionEvents(isActiveForInput, isActiveForInputIgnoreSelection)
    if not self.isClient then
        return
    end

    local spec = TrailMeVehicle.getSpec(self)
    self:clearActionEventsTable(spec.actionEvents)
    if not isActiveForInputIgnoreSelection or not self:getIsEntered() then
        return
    end

    for _, binding in ipairs(FollowControls.BINDINGS) do
        local _, eventId = self:addActionEvent(spec.actionEvents, InputAction[binding.action], self,
            binding.callback, false, true, false, true, nil)
        g_inputBinding:setActionEventText(eventId, g_i18n:getText("input_" .. binding.action))
        g_inputBinding:setActionEventTextPriority(eventId, GS_PRIO_LOW)
        g_inputBinding:setActionEventTextVisibility(eventId, binding.isVisible)
    end
end
