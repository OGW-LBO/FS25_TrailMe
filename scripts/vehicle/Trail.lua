--
-- Trail
--
-- The path a leader has driven, as a ring buffer with one point every 0.5 m. Because the spacing is
-- constant, distances along the path follow from the indices and nothing has to be summed up.
--
-- OGW
--

Trail = {}

local Trail_mt = Class(Trail)

Trail.SPACING = 0.5
Trail.CAPACITY = 4096

-- how many points the follower may move on per call, short enough not to skip a loop or a headland turn
Trail.SEARCH_WINDOW = 12

-- from this distance on the follower counts as not yet on the path
Trail.APPROACH_DISTANCE = 2

local function getSlot(index)
    return (index - 1) % Trail.CAPACITY + 1
end

function Trail.new(x, y, z)
    local self = setmetatable({}, Trail_mt)
    self.x, self.y, self.z = {}, {}, {}
    self.first, self.last, self.cursor = 1, 0, 1
    self.offset = 0
    self:push(x, y, z)
    return self
end

function Trail:getPoint(index)
    local slot = getSlot(index)
    return self.x[slot], self.y[slot], self.z[slot]
end

function Trail:push(x, y, z)
    self.last = self.last + 1
    local slot = getSlot(self.last)
    self.x[slot], self.y[slot], self.z[slot] = x, y, z

    if self.last - self.first >= Trail.CAPACITY then
        self.first = self.first + 1
        self.cursor = math.max(self.cursor, self.first)
    end
    self:smooth(self.last - 1)
end

-- Takes the bumps of the ground out of the line. The distance to the neighbours stays practically the same.
function Trail:smooth(index)
    if index <= self.cursor then
        return
    end

    local before, slot, after = getSlot(index - 1), getSlot(index), getSlot(index + 1)
    self.x[slot] = 0.25 * self.x[before] + 0.5 * self.x[slot] + 0.25 * self.x[after]
    self.y[slot] = 0.25 * self.y[before] + 0.5 * self.y[slot] + 0.25 * self.y[after]
    self.z[slot] = 0.25 * self.z[before] + 0.5 * self.z[slot] + 0.25 * self.z[after]
end

-- Extends the path to the given position in steps of exactly the spacing.
function Trail:extend(x, y, z)
    local lastX, lastY, lastZ = self:getPoint(self.last)
    local distance = MathUtil.vector2Length(x - lastX, z - lastZ)
    local numSteps = math.min(math.floor(distance / Trail.SPACING), Trail.CAPACITY)

    for i = 1, numSteps do
        local alpha = i * Trail.SPACING / distance
        self:push(lastX + (x - lastX) * alpha, lastY + (y - lastY) * alpha, lastZ + (z - lastZ) * alpha)
    end
end

-- Takes back the part of the path the leader has reversed over, never further than the follower.
function Trail:rewind(x, z)
    while self.last > self.cursor do
        local lastX, _, lastZ = self:getPoint(self.last)
        local beforeX, _, beforeZ = self:getPoint(self.last - 1)
        if MathUtil.vector2Length(x - beforeX, z - beforeZ) >= MathUtil.vector2Length(x - lastX, z - lastZ) then
            return
        end
        self.last = self.last - 1
    end
end

-- Continues with the rest of another path, used when a vehicle between two others drops out.
function Trail:append(other)
    for index = other.cursor, other.last do
        self:extend(other:getPoint(index))
    end
end

-- Moves the follower along the path and returns how far it is beside it. The offset is the part of the
-- way between two points, it keeps distance and steering free of half metre steps.
function Trail:advance(x, z)
    local best, bestDistance = self.cursor, math.huge
    for index = self.cursor, math.min(self.cursor + Trail.SEARCH_WINDOW, self.last) do
        local pointX, _, pointZ = self:getPoint(index)
        local distance = MathUtil.vector2Length(x - pointX, z - pointZ)
        if distance < bestDistance then
            best, bestDistance = index, distance
        end
    end
    self.cursor = best
    self.offset = 0

    local from = best < self.last and best or best - 1
    if from < self.first then
        return bestDistance
    end

    local x1, _, z1 = self:getPoint(from)
    local x2, _, z2 = self:getPoint(from + 1)
    local length = MathUtil.vector2Length(x2 - x1, z2 - z1)
    if length < 0.01 then
        return bestDistance
    end

    local pointX, _, pointZ = self:getPoint(best)
    local along = ((x - pointX) * (x2 - x1) + (z - pointZ) * (z2 - z1)) / length
    self.offset = math.min(along, Trail.SPACING)
    return math.sqrt(math.max(bestDistance * bestDistance - along * along, 0))
end

function Trail:getLength()
    return (self.last - self.cursor) * Trail.SPACING - self.offset
end

-- Interpolated point on the path, measured from the follower. Returns nil behind the end of the path.
function Trail:getPointAhead(distance)
    local position = self.cursor + math.max(distance + self.offset, 0) / Trail.SPACING
    local index = math.floor(position)
    if index >= self.last then
        return nil
    end

    local alpha = position - index
    local x1, y1, z1 = self:getPoint(index)
    local x2, y2, z2 = self:getPoint(index + 1)
    return x1 + (x2 - x1) * alpha, y1 + (y2 - y1) * alpha, z1 + (z2 - z1) * alpha
end

-- The same for a follower that has yet to reach the path and drives straight towards it.
function Trail:getPointAheadFrom(x, y, z, distance)
    local pointX, pointY, pointZ = self:getPoint(self.cursor)
    local approach = MathUtil.vector2Length(pointX - x, pointZ - z)
    if approach <= Trail.APPROACH_DISTANCE then
        return self:getPointAhead(distance)
    elseif distance > approach then
        return self:getPointAhead(distance - approach - self.offset)
    end

    local alpha = math.max(distance, 0) / approach
    return x + (pointX - x) * alpha, y + (pointY - y) * alpha, z + (pointZ - z) * alpha
end
