--
-- TrailMeSettingsEvent
--
-- Client to server: a request for the values or a single change. Server to client: all values that apply
-- to the whole server.
--
-- OGW
--

TrailMeSettingsEvent = {}

local TrailMeSettingsEvent_mt = Class(TrailMeSettingsEvent, Event)
InitEventClass(TrailMeSettingsEvent, "TrailMeSettingsEvent")

TrailMeSettingsEvent.TYPE_REQUEST = 0
TrailMeSettingsEvent.TYPE_CHANGE = 1
TrailMeSettingsEvent.TYPE_SNAPSHOT = 2

function TrailMeSettingsEvent.emptyNew()
    return Event.new(TrailMeSettingsEvent_mt)
end

function TrailMeSettingsEvent.newRequest()
    local self = TrailMeSettingsEvent.emptyNew()
    self.type = TrailMeSettingsEvent.TYPE_REQUEST
    return self
end

function TrailMeSettingsEvent.newChange(definition, value)
    local self = TrailMeSettingsEvent.emptyNew()
    self.type = TrailMeSettingsEvent.TYPE_CHANGE
    self.definition = definition
    self.value = value
    return self
end

function TrailMeSettingsEvent.newSnapshot()
    local self = TrailMeSettingsEvent.emptyNew()
    self.type = TrailMeSettingsEvent.TYPE_SNAPSHOT
    return self
end

function TrailMeSettingsEvent:writeStream(streamId, connection)
    streamWriteUIntN(streamId, self.type, 2)

    if self.type == TrailMeSettingsEvent.TYPE_CHANGE then
        streamWriteUInt8(streamId, self.definition.index)
        streamWriteFloat32(streamId, self.value)
    elseif self.type == TrailMeSettingsEvent.TYPE_SNAPSHOT then
        for _, definition in ipairs(TrailMeSettings.LIST) do
            if not definition.isLocal then
                streamWriteFloat32(streamId, TrailMeSettings.values[definition.id])
            end
        end
    end
end

function TrailMeSettingsEvent:readStream(streamId, connection)
    self.type = streamReadUIntN(streamId, 2)

    if self.type == TrailMeSettingsEvent.TYPE_CHANGE then
        self.definition = TrailMeSettings.LIST[streamReadUInt8(streamId)]
        self.value = streamReadFloat32(streamId)
    elseif self.type == TrailMeSettingsEvent.TYPE_SNAPSHOT then
        self.values = {}
        for _, definition in ipairs(TrailMeSettings.LIST) do
            if not definition.isLocal then
                self.values[definition.id] = TrailMeSettings.sanitize(definition, streamReadFloat32(streamId))
            end
        end
    end
    self:run(connection)
end

function TrailMeSettingsEvent:run(connection)
    if connection:getIsServer() then
        if self.type == TrailMeSettingsEvent.TYPE_SNAPSHOT then
            for id, value in pairs(self.values) do
                TrailMeSettings.values[id] = value
            end
            SettingsRows.refresh()
        end
        return
    end

    if self.type == TrailMeSettingsEvent.TYPE_CHANGE and self:getIsAllowed(connection) then
        TrailMeSettings.apply(self.definition, TrailMeSettings.sanitize(self.definition, self.value))
        SettingsRows.refresh()
    else
        connection:sendEvent(TrailMeSettingsEvent.newSnapshot())
    end
end

function TrailMeSettingsEvent:getIsAllowed(connection)
    local user = g_currentMission.userManager:getUserByConnection(connection)
    return user ~= nil and user:getIsMasterUser()
        and self.definition ~= nil and not self.definition.isLocal
        and TrailMeSettings.sanitize(self.definition, self.value) ~= nil
end
