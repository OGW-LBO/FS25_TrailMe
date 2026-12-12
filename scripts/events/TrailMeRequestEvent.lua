--
-- TrailMeRequestEvent
--
-- Client to server: what the player wants. Nothing changes on the client until the server has agreed.
--
-- OGW
--

TrailMeRequestEvent = {}

local TrailMeRequestEvent_mt = Class(TrailMeRequestEvent, Event)
InitEventClass(TrailMeRequestEvent, "TrailMeRequestEvent")

TrailMeRequestEvent.ACTION_START = 0
TrailMeRequestEvent.ACTION_STOP = 1
TrailMeRequestEvent.ACTION_STOP_LINE = 2
TrailMeRequestEvent.ACTION_HAND_OVER = 3
TrailMeRequestEvent.ACTION_STOP_EVERYTHING = 4

function TrailMeRequestEvent.emptyNew()
    return Event.new(TrailMeRequestEvent_mt)
end

function TrailMeRequestEvent.new(action, ownVehicle, other)
    local self = TrailMeRequestEvent.emptyNew()
    self.action = action
    self.ownVehicle = ownVehicle
    self.other = other
    return self
end

local function writeVehicle(streamId, vehicle)
    if streamWriteBool(streamId, vehicle ~= nil) then
        NetworkUtil.writeNodeObject(streamId, vehicle)
    end
end

local function readVehicle(streamId)
    if streamReadBool(streamId) then
        return NetworkUtil.readNodeObject(streamId)
    end
    return nil
end

function TrailMeRequestEvent:writeStream(streamId, connection)
    streamWriteUIntN(streamId, self.action, 3)
    writeVehicle(streamId, self.ownVehicle)
    writeVehicle(streamId, self.other)
end

function TrailMeRequestEvent:readStream(streamId, connection)
    self.action = streamReadUIntN(streamId, 3)
    self.ownVehicle = readVehicle(streamId)
    self.other = readVehicle(streamId)
    self:run(connection)
end

function TrailMeRequestEvent:run(connection)
    if not connection:getIsServer() then
        FollowServer.handleRequest(connection, self.action, self.ownVehicle, self.other)
    end
end

function TrailMeRequestEvent.send(action, ownVehicle, other)
    if g_currentMission:getIsServer() then
        FollowServer.handleRequest(nil, action, ownVehicle, other)
    else
        g_client:getServerConnection():sendEvent(TrailMeRequestEvent.new(action, ownVehicle, other))
    end
end
