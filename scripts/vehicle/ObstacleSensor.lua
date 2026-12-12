--
-- ObstacleSensor
--
-- Server only. Looks along the path in front of a follower. Vehicles are found by overlap boxes the physics
-- engine works off in the background, players on foot by their position.
--
-- OGW
--

ObstacleSensor = {}

local ObstacleSensor_mt = Class(ObstacleSensor)

ObstacleSensor.INTERVAL = 100
ObstacleSensor.MIN_RANGE = 6

-- lengths of the boxes one behind the other, short ones close to the vehicle for an exact distance
ObstacleSensor.PROBE_LENGTHS = { 2, 2, 2, 3, 5, 7, 10, 14 }

-- m/s^2 used to plan the range
ObstacleSensor.DECELERATION = 2
ObstacleSensor.REACTION_TIME = 0.8

-- the boxes float above the ground, so that neither the road nor a kerb gets in the way
ObstacleSensor.CENTER_HEIGHT = 1.3
ObstacleSensor.HALF_HEIGHT = 0.8
ObstacleSensor.SIDE_MARGIN = 0.15
ObstacleSensor.PLAYER_MARGIN = 0.6

ObstacleSensor.MAX_PARENTS = 8

local ObstacleProbe = {}
local ObstacleProbe_mt = Class(ObstacleProbe)


function ObstacleSensor.new(vehicle)
    local self = setmetatable({}, ObstacleSensor_mt)
    self.vehicle = vehicle
    self.mask = CollisionFlag.VEHICLE + CollisionFlag.TRAFFIC_VEHICLE
    self.probes = {}
    for index = 1, #ObstacleSensor.PROBE_LENGTHS do
        self.probes[index] = setmetatable({ sensor = self, distance = 0 }, ObstacleProbe_mt)
    end

    -- spreads the queries of several followers over the frames
    self.timer = math.random() * ObstacleSensor.INTERVAL
    self.found = math.huge
    self.distance = math.huge
    return self
end

function ObstacleSensor:delete()
    self.isDeleted = true
end

-- Called by the physics engine for every object inside the box, with 0 if there is none.
function ObstacleProbe:onOverlap(node)
    local sensor = self.sensor
    if not sensor.isDeleted and node ~= nil and node ~= 0 and self.distance < sensor.found
            and sensor:getIsObstacle(node) then
        sensor:setFound(self.distance)
    end
end

function ObstacleSensor:setFound(distance)
    self.found = math.min(self.found, distance)
    self.distance = math.min(self.distance, distance)
end

function ObstacleSensor:getIsObstacle(node)
    if not entityExists(node) or getHasTrigger(node) then
        return false
    end
    if CollisionFlag.getHasGroupFlagSet(node, CollisionFlag.TRAFFIC_VEHICLE) then
        return true
    end

    -- A collision may sit on a part below the component the game knows the vehicle by.
    local object
    for _ = 1, ObstacleSensor.MAX_PARENTS do
        object = g_currentMission:getNodeObject(node)
        if object ~= nil then
            break
        end
        node = getParent(node)
        if node == nil or node == 0 then
            break
        end
    end

    local root = object ~= nil and object.rootVehicle or nil
    return root ~= nil and root ~= self.vehicle and root ~= self.leader
end

-- Distance between the own front and the nearest obstacle on the path, math.huge if the way is free.
function ObstacleSensor:update(dt, leader, trail, node, front, width, gap, speed)
    self.leader = leader.rootVehicle
    self.distance = math.max(self.distance - speed * dt * 0.001, 0)
    self.timer = self.timer - dt

    if self.timer <= 0 then
        self.timer = ObstacleSensor.INTERVAL
        self.distance = self.found
        self.found = math.huge

        local range = ObstacleSensor.MIN_RANGE + speed * ObstacleSensor.REACTION_TIME
            + speed * speed / (2 * ObstacleSensor.DECELERATION)
        self:scan(trail, node, front, width, math.min(range, gap))
    end
    return self.distance
end

function ObstacleSensor:scan(trail, node, front, width, range)
    local halfWidth = width * 0.5 + ObstacleSensor.SIDE_MARGIN
    local x, y, z = getWorldTranslation(node)

    local to = 0

    for index, probe in ipairs(self.probes) do
        local from = to
        to = math.min(from + ObstacleSensor.PROBE_LENGTHS[index], range)
        if to - from < 0.5 then
            return
        end

        local x1, y1, z1 = trail:getPointAheadFrom(x, y, z, front + from)
        local x2, y2, z2 = trail:getPointAheadFrom(x, y, z, front + to)
        if x1 == nil or x2 == nil then
            return
        end

        local dirX, dirZ = x2 - x1, z2 - z1
        local length = MathUtil.vector2Length(dirX, dirZ)
        if length > 0.1 then
            dirX, dirZ = dirX / length, dirZ / length
            probe.distance = from

            local pitch = -math.atan2(y2 - y1, length)
            overlapBoxAsync((x1 + x2) * 0.5, (y1 + y2) * 0.5 + ObstacleSensor.CENTER_HEIGHT, (z1 + z2) * 0.5,
                pitch, MathUtil.getYRotationFromDirection(dirX, dirZ), 0,
                halfWidth, ObstacleSensor.HALF_HEIGHT, length * 0.5,
                "onOverlap", probe, self.mask, true, true, true, true)

            self:checkPlayers(x1, y1, z1, dirX, dirZ, length, halfWidth, from)
        end
    end
end

function ObstacleSensor:checkPlayers(x, y, z, dirX, dirZ, length, halfWidth, from)
    for _, player in pairs(g_currentMission.playerSystem.players) do
        if player.rootNode ~= nil and entityExists(player.rootNode) and not player:getIsInVehicle() then
            local playerX, playerY, playerZ = getWorldTranslation(player.rootNode)
            local dx, dz = playerX - x, playerZ - z
            local along = dx * dirX + dz * dirZ
            local side = math.abs(dx * dirZ - dz * dirX)

            if along > -ObstacleSensor.PLAYER_MARGIN and along < length + ObstacleSensor.PLAYER_MARGIN
                    and side < halfWidth + ObstacleSensor.PLAYER_MARGIN and math.abs(playerY - y) < 4 then
                self:setFound(from + math.max(along - ObstacleSensor.PLAYER_MARGIN, 0))
            end
        end
    end
end
