--
-- FollowDriver
--
-- Server only. Drives one follower along the path of its leader and decides when following ends. How
-- fast it goes is up to the FollowSpeed module. Speeds are in m/s unless the name says otherwise.
--
-- OGW
--

FollowDriver = {}

local FollowDriver_mt = Class(FollowDriver)

FollowDriver.MEASURE_INTERVAL = 2000

-- steering: short look ahead at field speed, longer on the road
FollowDriver.LOOK_AHEAD_BASE = 2
FollowDriver.LOOK_AHEAD_TIME = 0.7
FollowDriver.LOOK_AHEAD_MIN = 3.5
FollowDriver.LOOK_AHEAD_MAX = 16

FollowDriver.WARN_TIME = 6000
FollowDriver.STANDSTILL_SPEED = 0.14
FollowDriver.FUEL_WARN_LEVEL = 0.10
FollowDriver.FUEL_OK_LEVEL = 0.15
FollowDriver.RANGE_WARN_FACTOR = 0.8
FollowDriver.RANGE_OK_FACTOR = 0.6


function FollowDriver.new(vehicle)
    local self = setmetatable({}, FollowDriver_mt)
    self.vehicle = vehicle
    self.sensor = ObstacleSensor.new(vehicle)
    self.lights = FollowLights.remember(vehicle)
    self.warnings = {}
    self:takeOver()
    self:reset()
    return self
end

-- After a change of the leader everything measured so far is worthless.
function FollowDriver:reset()
    self.isHolding = true
    self.isBlocked = false
    self.leaderSpeed = 0
    self.measureTimer = 0
    self.stuckTimer = 0
    self.blockedTimer = 0
    self.abandonedTimer = 0
    self.leaderRear, self.front, self.width = 0, 0, Combination.DEFAULT_WIDTH
    self.gap, self.speed, self.lookAhead, self.obstacleDistance = 0, 0, 0, math.huge
end

function FollowDriver:takeOver()
    local vehicle = self.vehicle
    local motorized = vehicle.spec_motorized

    self.forceIsActive = vehicle.forceIsActive
    self.stopMotorOnLeave = motorized.stopMotorOnLeave
    self.wasMotorStarted = vehicle:getIsMotorStarted()
    self.cruiseSpeed = vehicle.spec_drivable.cruiseControl.speed

    -- without this the wheels of an empty vehicle do not steer
    vehicle.forceIsActive = true
    motorized.stopMotorOnLeave = false

    -- the last driver may have shifted by hand, nobody does that now
    motorized.motor:setGearShiftMode(VehicleMotor.SHIFT_MODE_AUTOMATIC)
    motorized.motor:setDirectionChangeMode(VehicleMotor.DIRECTION_CHANGE_MODE_AUTOMATIC)
end

-- Hands the vehicle back the way it was. A player or a helper who has taken over is not braked.
function FollowDriver:delete()
    local vehicle = self.vehicle
    local motorized = vehicle.spec_motorized
    self.sensor:delete()

    if vehicle.isDeleting or vehicle.isDeleted then
        return
    end

    local isHelperActive = Combination.getIsHelperActive(vehicle)
    local isTakenOver = isHelperActive or Combination.getDriverId(vehicle) ~= nil

    if not isTakenOver then
        AIVehicleUtil.driveToPoint(vehicle, 16, 0, false, true, 0, 1, 0, true)
        vehicle:brake(1)
    end

    vehicle.forceIsActive = self.forceIsActive
    motorized.stopMotorOnLeave = self.stopMotorOnLeave
    vehicle:setCruiseControlMaxSpeed(self.cruiseSpeed)

    if not isHelperActive then
        motorized.motor:setGearShiftMode(motorized.gearShiftMode)
        motorized.motor:setDirectionChangeMode(motorized.directionChangeMode)
        vehicle:setCruiseControlState(Drivable.CRUISECONTROL_STATE_OFF)
    end

    if not isTakenOver then
        if not self.wasMotorStarted then
            vehicle:stopMotor()
        end
        FollowLights.restore(vehicle, self.lights)
    end
end


-- Sends a warning once until the reason for it is gone.
function FollowDriver:setWarning(id, isActive)
    if isActive and not self.warnings[id] then
        FollowMessages.sendToLine(id, self.vehicle, FollowerChain.getHead(self.vehicle))
    end
    self.warnings[id] = isActive or nil
end

-- Returns true if the vehicle no longer follows.
function FollowDriver:checkEnd(leader)
    local vehicle = self.vehicle
    if not Combination.getIsAvailable(leader) then
        FollowServer.dissolve(vehicle, "endLeaderGone")
    elseif Combination.getDriverId(vehicle) ~= nil then
        FollowServer.release(vehicle, "endEntered")
    elseif Combination.getIsHelperActive(vehicle) then
        FollowServer.release(vehicle, "endHelper")
    elseif not vehicle:getCanMotorRun() then
        FollowServer.release(vehicle, "endEngine")
    else
        return false
    end
    return true
end

-- Getting out to open a gate only makes the line wait. It ends once the driver has left the game.
function FollowDriver:checkAbandoned(dt, head)
    local driverId = Combination.getDriverId(head)
    if driverId ~= nil then
        self.driverId = driverId
    end

    if driverId ~= nil or (self.driverId ~= nil
            and g_currentMission.userManager:getUserByUserId(self.driverId) ~= nil) then
        self.abandonedTimer = 0
        return false
    end

    self.abandonedTimer = self.abandonedTimer + dt
    if self.abandonedTimer <= TrailMeSettings.values.abandonTime * 1000 then
        return false
    end
    FollowServer.dissolve(FollowerChain.getLine(head)[1], "endDriverGone")
    return true
end

function FollowDriver:checkRange(straight)
    local range = TrailMeSettings.values.range
    if straight > range then
        FollowServer.dissolve(self.vehicle, "endTooFar")
        return true
    elseif straight > range * FollowDriver.RANGE_WARN_FACTOR then
        self:setWarning("warnDistance", true)
    elseif straight < range * FollowDriver.RANGE_OK_FACTOR then
        self:setWarning("warnDistance", false)
    end
    return false
end

function FollowDriver:measure(dt, leader, leaderNode, node)
    self.measureTimer = self.measureTimer - dt
    if self.measureTimer > 0 then
        return
    end
    self.measureTimer = FollowDriver.MEASURE_INTERVAL

    local _
    _, self.leaderRear = Combination.measure(leader, leaderNode)
    self.front, _, self.width = Combination.measure(self.vehicle, node)

    local fuelLevel = Combination.getFuelLevel(self.vehicle) or 1
    if fuelLevel < FollowDriver.FUEL_WARN_LEVEL then
        self:setWarning("warnFuel", true)
    elseif fuelLevel > FollowDriver.FUEL_OK_LEVEL then
        self:setWarning("warnFuel", false)
    end
end

function FollowDriver:updateTrail(dt, trail, leader, x, y, z)
    local direction = leader.movingDirection * Combination.getSeatDirection(leader)
    if direction < 0 then
        trail:rewind(x, z)
    else
        trail:extend(x, y, z)
    end

    local speed = direction > 0 and leader.lastSpeedReal * 1000 or 0
    self.leaderSpeed = self.leaderSpeed + (speed - self.leaderSpeed) * math.min(dt / 250, 1)
end

-- Way along the path between both vehicles. Once the path is used up, the direct distance counts.
function FollowDriver:getRemainingDistance(trail, beside, straight, leaderX, leaderZ)
    local length = trail:getLength()
    if length < Trail.SPACING then
        return straight
    end

    local lastX, _, lastZ = trail:getPoint(trail.last)
    return length + MathUtil.vector2Length(leaderX - lastX, leaderZ - lastZ) + math.max(beside - 1, 0)
end


function FollowDriver:update(dt, leader, trail)
    local vehicle = self.vehicle
    self.lastUpdateIndex = g_updateLoopIndex

    if self:checkEnd(leader) then
        return
    end
    local head = FollowerChain.getHead(vehicle)
    if self:checkAbandoned(dt, head) then
        return
    end

    local node, leaderNode = Combination.getSteeringNode(vehicle), Combination.getSteeringNode(leader)
    local x, _, z = getWorldTranslation(node)
    local leaderX, leaderY, leaderZ = getWorldTranslation(leaderNode)
    local straight = MathUtil.vector2Length(leaderX - x, leaderZ - z)
    if self:checkRange(straight) then
        return
    end

    self:measure(dt, leader, leaderNode, node)
    self:updateTrail(dt, trail, leader, leaderX, leaderY, leaderZ)

    local beside = trail:advance(x, z)
    local ownSpeed = vehicle.lastSpeedReal * 1000
    local lengths = self.leaderRear + self.front
    self.gap = self:getRemainingDistance(trail, beside, straight, leaderX, leaderZ) - lengths

    self.obstacleDistance = math.huge
    if TrailMeSettings.values.brakeForObstacles == 1 then
        self.obstacleDistance = self.sensor:update(dt, leader, trail, node, self.front, self.width, self.gap,
            ownSpeed)
    end

    self.speed = FollowSpeed.calculate(self, trail, straight - lengths)
    if self:checkStuck(dt, ownSpeed) then
        return
    end

    FollowLights.update(vehicle, self.lights, head, self.warnings.warnStuck or self.warnings.warnFuel)
    self:drive(dt, node, trail, beside, ownSpeed, leaderX, leaderY, leaderZ)
end

-- Waiting for an obstacle is not the same as being stuck: the engine is pulling and nothing moves.
function FollowDriver:checkStuck(dt, ownSpeed)
    self.blockedTimer = self.isBlocked and self.blockedTimer + dt or 0
    self:setWarning("warnObstacle", self.blockedTimer > FollowDriver.WARN_TIME)

    if self.speed > 0 and ownSpeed < FollowDriver.STANDSTILL_SPEED then
        self.stuckTimer = self.stuckTimer + dt
    else
        self.stuckTimer = 0
    end

    if self.stuckTimer > TrailMeSettings.values.stuckTime * 1000 then
        FollowServer.release(self.vehicle, "endStuck")
        return true
    end
    self:setWarning("warnStuck", self.stuckTimer > FollowDriver.WARN_TIME)
    return false
end

-- Where to steer to, as seen from the vehicle.
function FollowDriver:getSteeringTarget(node, trail, beside, ownSpeed, leaderX, leaderY, leaderZ)
    self.lookAhead = math.clamp(FollowDriver.LOOK_AHEAD_BASE + ownSpeed * FollowDriver.LOOK_AHEAD_TIME,
        FollowDriver.LOOK_AHEAD_MIN, FollowDriver.LOOK_AHEAD_MAX)

    local ahead = math.sqrt(math.max(self.lookAhead * self.lookAhead - beside * beside, 0))
    local x, y, z = trail:getPointAhead(ahead)
    if x == nil then
        x, y, z = leaderX, leaderY, leaderZ
    end

    local targetX, _, targetZ = worldToLocal(node, x, y, z)
    if Combination.getSeatDirection(self.vehicle) < 0 then
        targetX, targetZ = -targetX, -targetZ
    end

    -- A point behind the vehicle can only be reached with the steering at full lock.
    if targetZ < 0 then
        targetX = targetX < 0 and math.min(targetX, -2) or math.max(targetX, 2)
        targetZ = 0.1
    end
    return targetX, targetZ
end

function FollowDriver:drive(dt, node, trail, beside, ownSpeed, leaderX, leaderY, leaderZ)
    local vehicle = self.vehicle
    if self.speed <= 0 then
        AIVehicleUtil.driveToPoint(vehicle, dt, 0, false, true, 0, 1, 0, true)
        return
    end

    if not vehicle:getIsMotorStarted() then
        vehicle:startMotor()
    end

    -- the game never drives faster than the cruise control is set to
    if self.appliedCruiseSpeed ~= TrailMeSettings.values.maxSpeed then
        self.appliedCruiseSpeed = TrailMeSettings.values.maxSpeed
        vehicle:setCruiseControlMaxSpeed(self.appliedCruiseSpeed)
    end

    local targetX, targetZ = self:getSteeringTarget(node, trail, beside, ownSpeed, leaderX, leaderY, leaderZ)
    AIVehicleUtil.driveToPoint(vehicle, dt, 1, true, true, targetX, targetZ, self.speed * 3.6, false)
end
