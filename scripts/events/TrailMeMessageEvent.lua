--
-- TrailMeMessageEvent
--
-- Server to client: an answer to a request, or a notice for the player leading a line.
--
-- OGW
--

TrailMeMessageEvent = {}

local TrailMeMessageEvent_mt = Class(TrailMeMessageEvent, Event)
InitEventClass(TrailMeMessageEvent, "TrailMeMessageEvent")

function TrailMeMessageEvent.emptyNew()
    return Event.new(TrailMeMessageEvent_mt)
end

function TrailMeMessageEvent.newReply(id, name)
    local self = TrailMeMessageEvent.emptyNew()
    self.id = id
    self.isForLine = false
    self.name = name or ""
    return self
end

function TrailMeMessageEvent.newForLine(id, head, farmId)
    local self = TrailMeMessageEvent.emptyNew()
    self.id = id
    self.isForLine = true
    self.head = head
    self.farmId = farmId
    return self
end

function TrailMeMessageEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, FollowMessages.INDEX[self.id])
    if streamWriteBool(streamId, self.isForLine) then
        streamWriteUIntN(streamId, self.farmId, FarmManager.FARM_ID_SEND_NUM_BITS)
        if streamWriteBool(streamId, self.head ~= nil) then
            NetworkUtil.writeNodeObject(streamId, self.head)
        end
    else
        streamWriteString(streamId, self.name)
    end
end

function TrailMeMessageEvent:readStream(streamId, connection)
    self.id = FollowMessages.LIST[streamReadUInt8(streamId)]
    self.isForLine = streamReadBool(streamId)
    if self.isForLine then
        self.farmId = streamReadUIntN(streamId, FarmManager.FARM_ID_SEND_NUM_BITS)
        if streamReadBool(streamId) then
            self.head = NetworkUtil.readNodeObject(streamId)
        end
    else
        self.name = streamReadString(streamId)
    end
    self:run(connection)
end

function TrailMeMessageEvent:run(connection)
    if not connection:getIsServer() or self.id == nil then
        return
    end

    if self.isForLine then
        FollowMessages.showForLine(self.id, self.head, self.farmId)
    else
        FollowMessages.show(self.id, self.name)
    end
end
