--
-- Combination
--
-- Questions about a vehicle together with everything that is attached to it.
--
-- OGW
--

Combination = {}

Combination.DEFAULT_LENGTH = 3
Combination.DEFAULT_WIDTH = 3


function Combination.getIsAvailable(vehicle)
    return vehicle ~= nil and not vehicle.isDeleted and not vehicle.isDeleting
        and vehicle.rootNode ~= nil and entityExists(vehicle.rootNode)
end

-- The user at the wheel, no matter which vehicle of the combination the seat belongs to.
function Combination.getDriverId(vehicle)
    for _, child in ipairs(vehicle.rootVehicle.childVehicles) do
        local enterable = child.spec_enterable
        if enterable ~= nil and enterable.isControlled then
            return enterable.controllerUserId
        end
    end
    return nil
end

function Combination.getIsHelperActive(vehicle)
    return vehicle.getIsAIActive ~= nil and vehicle:getIsAIActive()
end

-- From a vehicle to the nearest part of another combination.
function Combination.getDistance(vehicle, other)
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    local nearest = math.huge
    for _, child in ipairs(other.rootVehicle.childVehicles) do
        if Combination.getIsAvailable(child) then
            local childX, _, childZ = getWorldTranslation(child.rootNode)
            nearest = math.min(nearest, MathUtil.vector2Length(childX - x, childZ - z))
        end
    end
    return nearest
end

function Combination.getSteeringNode(vehicle)
    local node = vehicle.getAISteeringNode ~= nil and vehicle:getAISteeringNode() or nil
    if node ~= nil and entityExists(node) then
        return node
    end
    return vehicle.rootNode
end

-- 1 as usual, -1 while the driver sits the other way round.
function Combination.getSeatDirection(vehicle)
    return vehicle.getReverserDirection ~= nil and vehicle:getReverserDirection() or 1
end

-- How far the combination reaches to the front and to the rear of the given node as seen by the driver,
-- and its greatest width.
function Combination.measure(vehicle, node)
    local front, rear, width = 0, 0, 0
    for _, child in ipairs(vehicle.rootVehicle.childVehicles) do
        if Combination.getIsAvailable(child) then
            local size = child.size or {}
            local halfLength = (size.length or Combination.DEFAULT_LENGTH) * 0.5
            local offset = size.lengthOffset or 0
            local _, _, z1 = localToLocal(child.rootNode, node, 0, 0, offset + halfLength)
            local _, _, z2 = localToLocal(child.rootNode, node, 0, 0, offset - halfLength)
            front = math.max(front, z1, z2)
            rear = math.max(rear, -z1, -z2)
            width = math.max(width, size.width or Combination.DEFAULT_WIDTH)
        end
    end

    if Combination.getSeatDirection(vehicle) < 0 then
        front, rear = rear, front
    end
    return front, rear, width
end

-- Level of the emptiest tank between 0 and 1, the same tanks the game looks at before the engine may run.
function Combination.getFuelLevel(vehicle)
    local lowest
    for _, fillUnitIndex in ipairs(vehicle.spec_motorized.propellantFillUnitIndices) do
        local level = vehicle:getFillUnitFillLevelPercentage(fillUnitIndex)
        if level ~= nil and (lowest == nil or level < lowest) then
            lowest = level
        end
    end
    return lowest
end
