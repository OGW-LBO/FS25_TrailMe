--
-- TrailMeStateEvent
--
-- Server to client: a vehicle starts following, changes its leader or stops. The leader is sent as an id,
-- because a client may not know that vehicle yet.
--
-- OGW
--

TrailMeStateEvent = {}

local TrailMeStateEvent_mt = Class(TrailMeStateEvent, Event)
InitEventClass(TrailMeStateEvent, "TrailMeStateEvent")

function TrailMeStateEvent.emptyNew()
    return Event.new(TrailMeStateEvent_mt)
end

function TrailMeStateEvent.new(vehicle, leaderId)
    local self = TrailMeStateEvent.emptyNew()
    self.vehicle = vehicle
    self.leaderId = leaderId
    return self
end

function TrailMeStateEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.vehicle)
    if streamWriteBool(streamId, self.leaderId ~= nil) then
        NetworkUtil.writeNodeObjectId(streamId, self.leaderId)
    end
end

function TrailMeStateEvent:readStream(streamId, connection)
    self.vehicle = NetworkUtil.readNodeObject(streamId)
    if streamReadBool(streamId) then
        self.leaderId = NetworkUtil.readNodeObjectId(streamId)
    end
    self:run(connection)
end

function TrailMeStateEvent:run(connection)
    if connection:getIsServer() and self.vehicle ~= nil and self.vehicle:getIsSynchronized() then
        TrailMeVehicle.setClientState(self.vehicle, self.leaderId)
    end
end
