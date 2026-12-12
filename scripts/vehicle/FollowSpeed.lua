--
-- FollowSpeed
--
-- Server only. Works out how fast a follower may go: as fast as the leader, a little more or less to keep
-- the distance, slower in bends and in front of obstacles. All speeds are in m/s.
--
-- OGW
--

FollowSpeed = {}

-- m/s^2 the braking distances are planned with
FollowSpeed.DECELERATION = 2
FollowSpeed.LATERAL_ACCELERATION = 2

-- m/s per metre, and the distance that is added with growing speed in seconds
FollowSpeed.GAP_GAIN = 0.42
FollowSpeed.GAP_TIME = 0.25

FollowSpeed.RESUME_DISTANCE = 2
FollowSpeed.HOLD_DISTANCE = 0.5
FollowSpeed.SAFETY_DISTANCE = 2
FollowSpeed.MIN_SPEED = 0.6

FollowSpeed.OBSTACLE_DISTANCE = 3
FollowSpeed.OBSTACLE_RESUME_DISTANCE = 4.5

FollowSpeed.CURVE_STEP = 4
FollowSpeed.CURVE_STEPS = 6


local function getBrakingSpeed(distance, endSpeed)
    return math.sqrt(endSpeed * endSpeed + 2 * FollowSpeed.DECELERATION * math.max(distance, 0))
end

-- Highest speed for the bends in front of the vehicle, further ones leave room to slow down.
function FollowSpeed.getCurveSpeed(trail)
    local limit = math.huge
    local lastDirX, lastDirZ
    local x1, _, z1 = trail:getPointAhead(0)

    for step = 1, FollowSpeed.CURVE_STEPS do
        local x2, _, z2 = trail:getPointAhead(step * FollowSpeed.CURVE_STEP)
        if x1 == nil or x2 == nil then
            break
        end

        local dirX, dirZ = x2 - x1, z2 - z1
        local length = MathUtil.vector2Length(dirX, dirZ)
        if length > 0.1 then
            dirX, dirZ = dirX / length, dirZ / length
            if lastDirX ~= nil then
                local angle = math.acos(math.clamp(dirX * lastDirX + dirZ * lastDirZ, -1, 1))
                local curvature = math.max(angle / FollowSpeed.CURVE_STEP, 0.001)
                local curveSpeed = math.sqrt(FollowSpeed.LATERAL_ACCELERATION / curvature)
                limit = math.min(limit, getBrakingSpeed((step - 2) * FollowSpeed.CURVE_STEP, curveSpeed))
            end
            lastDirX, lastDirZ = dirX, dirZ
        end
        x1, z1 = x2, z2
    end
    return limit
end

-- Both states end later than they begin, otherwise the vehicle would keep starting and stopping.
function FollowSpeed.updateStates(driver, surplus)
    if driver.isBlocked then
        driver.isBlocked = driver.obstacleDistance < FollowSpeed.OBSTACLE_RESUME_DISTANCE
    else
        driver.isBlocked = driver.obstacleDistance <= FollowSpeed.OBSTACLE_DISTANCE
    end

    if driver.isHolding then
        driver.isHolding = surplus < FollowSpeed.RESUME_DISTANCE and (surplus < 0 or driver.leaderSpeed < 1)
    else
        driver.isHolding = surplus < FollowSpeed.HOLD_DISTANCE and driver.leaderSpeed < 0.4
    end
end

-- 0 means stop and wait. The direct gap catches a leader that has turned round and stands across the path.
function FollowSpeed.calculate(driver, trail, directGap)
    local wantedGap = TrailMeSettings.values.distance + driver.leaderSpeed * FollowSpeed.GAP_TIME
    local surplus = driver.gap - wantedGap
    FollowSpeed.updateStates(driver, surplus)

    if driver.isBlocked or driver.isHolding or directGap < FollowSpeed.SAFETY_DISTANCE then
        return 0
    end

    local speed = math.min(
        driver.leaderSpeed + surplus * FollowSpeed.GAP_GAIN,
        getBrakingSpeed(driver.gap - FollowSpeed.SAFETY_DISTANCE, driver.leaderSpeed),
        getBrakingSpeed(driver.obstacleDistance - FollowSpeed.OBSTACLE_DISTANCE, 0),
        FollowSpeed.getCurveSpeed(trail),
        TrailMeSettings.values.maxSpeed / 3.6,
        driver.vehicle:getSpeedLimit(true) / 3.6)
    return math.max(speed, FollowSpeed.MIN_SPEED)
end
