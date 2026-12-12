--
-- FollowerChain
--
-- Who follows whom. Every vehicle has at most one follower, so a line is a simple chain: the first one
-- follows the player, every other one the vehicle in front of it.
--
-- OGW
--

FollowerChain = {}

FollowerChain.MAX_DEPTH = 32

FollowerChain.followers = {}


function FollowerChain.setIsFollowing(vehicle, isFollowing)
    FollowerChain.followers[vehicle] = isFollowing and true or nil
end

function FollowerChain.getIsFollowing(vehicle)
    return vehicle ~= nil and FollowerChain.followers[vehicle] == true
end

function FollowerChain.getLeader(vehicle)
    if not FollowerChain.getIsFollowing(vehicle) then
        return nil
    end
    return vehicle:fmGetZiel()
end

function FollowerChain.getFollower(leader)
    for vehicle in pairs(FollowerChain.followers) do
        if vehicle:fmGetZiel() == leader then
            return vehicle
        end
    end
    return nil
end

-- All followers behind a vehicle, from front to back.
function FollowerChain.getLine(leader)
    local line = {}
    local vehicle = leader ~= nil and FollowerChain.getFollower(leader) or nil
    while vehicle ~= nil and #line < FollowerChain.MAX_DEPTH do
        table.insert(line, vehicle)
        vehicle = FollowerChain.getFollower(vehicle)
    end
    return line
end

-- The vehicle at the head of the line, usually the one with the player in it.
function FollowerChain.getHead(vehicle)
    for _ = 1, FollowerChain.MAX_DEPTH do
        local leader = FollowerChain.getLeader(vehicle)
        if leader == nil then
            break
        end
        vehicle = leader
    end
    return vehicle
end
