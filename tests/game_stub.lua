-- Stand-in for the parts of the game the mod touches: flat ground, vehicles with a simple steering
-- model, users, events and a menu. Distances in m, yaw 0 looks along +z, +x is on the left.

isServerRuntime = isServerRuntime ~= false

g_currentModName = "FS25_TrailMe"
g_currentModDirectory = "mod/"
g_currentModSettingsDirectory = "modSettings/FS25_TrailMe/"
g_updateLoopIndex = 0

unpack = unpack or table.unpack
function table.size(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
function math.clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
function math.sign(v) return v > 0 and 1 or (v < 0 and -1 or 0) end
bit32 = { band = function(a, b)
    local r, p = 0, 1
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then r = r + p end
        a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2
    end
    return r
end }

logLines, warnings = {}, {}
local function log(text, ...) table.insert(logLines, string.format(text, ...)) end
Logging = { info = log, error = log, warning = function(text, ...) table.insert(warnings, string.format(text, ...)) end }

function Class(class, base)
    setmetatable(class, { __index = base })
    class.superClass = function() return base end
    return { __index = class }
end
Utils = {
    appendedFunction = function(old, new) return function(...) old(...) new(...) end end,
    prependedFunction = function(old, new) return function(...) new(...) return old(...) end end,
}
MathUtil = {
    vector2Length = function(x, z) return math.sqrt(x * x + z * z) end,
    getYRotationFromDirection = function(x, z) return math.atan2(x, z) end,
    getLineLineIntersection2D = function(x1, z1, dx1, dz1, x2, z2, dx2, dz2)
        local det = dx1 * dz2 - dz1 * dx2
        if math.abs(det) < 1e-9 then return false end
        local x, z = x2 - x1, z2 - z1
        return true, (x * dz2 - z * dx2) / det, (x * dz1 - z * dx1) / det
    end,
}

-- nodes -----------------------------------------------------------------------------------------------
nodes = {}
function newNode(x, z, yaw) table.insert(nodes, { x = x, y = 0, z = z, yaw = yaw or 0 }) return #nodes end
function entityExists(n) return nodes[n] ~= nil end
function getWorldTranslation(n) local p = nodes[n] return p.x, p.y, p.z end
function getParent() return 0 end
function getHasTrigger(n) return nodes[n].isTrigger == true end
function worldToLocal(n, x, y, z)
    local p = nodes[n]
    local dx, dz, s, c = x - p.x, z - p.z, math.sin(p.yaw), math.cos(p.yaw)
    return dx * c - dz * s, y - p.y, dx * s + dz * c
end
function localToWorld(n, x, y, z)
    local p = nodes[n]
    local s, c = math.sin(p.yaw), math.cos(p.yaw)
    return p.x + x * c + z * s, p.y + y, p.z - x * s + z * c
end
function localToLocal(a, b, x, y, z) return worldToLocal(b, localToWorld(a, x, y, z)) end

CollisionFlag = { VEHICLE = 1, TRAFFIC_VEHICLE = 2, PLAYER = 4 }
function CollisionFlag.getHasGroupFlagSet(n, flag) return nodes[n].flag == flag end

-- async overlap: answers arrive with the next frame
pendingOverlaps, numOverlaps = {}, 0
function overlapBoxAsync(x, y, z, rx, ry, rz, ex, ey, ez, name, target, mask)
    assert(type(target[name]) == "function", "callback " .. name)
    assert(ex > 0 and ey > 0 and ez > 0 and x == x and ry == ry, "box")
    numOverlaps = numOverlaps + 1
    table.insert(pendingOverlaps, function()
        local hit = false
        for n, p in pairs(nodes) do
            if p.flag ~= nil and (mask == 3) then
                local s, c = math.sin(ry), math.cos(ry)
                local r = p.radius or 1
                local dx, dz = p.x - x, p.z - z
                if math.abs(dx * c - dz * s) < ex + r and math.abs(dx * s + dz * c) < ez + r then
                    hit = true
                    target[name](target, n)
                end
            end
        end
        if not hit then target[name](target, 0) end
    end)
end

-- streams and events ------------------------------------------------------------------------------------
streams = {}
local function put(s, v) table.insert(streams[s], v) end
local function take(s)
    assert(#streams[s] > 0, "stream read past its end")
    return table.remove(streams[s], 1)
end
function streamWriteBool(s, v) assert(type(v) == "boolean", "bool expected") put(s, v) return v end
function streamReadBool(s) local v = take(s) assert(type(v) == "boolean", "bool expected") return v end
local function number(write)
    return write and function(s, v) assert(type(v) == "number", "number expected") put(s, v) end
        or function(s) local v = take(s) assert(type(v) == "number", "number expected") return v end
end
streamWriteFloat32, streamReadFloat32 = number(true), number(false)
streamWriteUInt8, streamReadUInt8 = number(true), number(false)
function streamWriteUIntN(s, v, bits) assert(v >= 0 and v < 2 ^ bits, "range") put(s, v) end
streamReadUIntN = number(false)
function streamWriteString(s, v) assert(type(v) == "string") put(s, v) end
function streamReadString(s) return take(s) end

objects = {}
NetworkUtil = {
    getObject = function(id) return objects[id] end,
    getObjectId = function(o) return o.id end,
    writeNodeObject = function(s, o) put(s, o.id) end,
    readNodeObject = function(s) return objects[take(s)] end,
    writeNodeObjectId = function(s, id) assert(type(id) == "number") put(s, id) end,
    readNodeObjectId = function(s) return take(s) end,
}
Event = { new = function(mt) return setmetatable({}, mt) end }
eventClasses = {}
function InitEventClass(class, name) class.className = name eventClasses[name] = class end

outbox = {}
local function post(to, event)
    local id = #streams + 1
    streams[id] = {}
    event:writeStream(id, nil)
    table.insert(outbox, { to = to, name = event.className, data = streams[id] })
end
function newConnection(userId, isServer)
    return { userId = userId, getIsServer = function() return isServer end,
        sendEvent = function(_, event) post(userId or "server", event) end }
end
function receive(name, data, connection)
    local id = #streams + 1
    streams[id] = data
    local event = eventClasses[name].emptyNew()
    event:readStream(id, connection)
    assert(#streams[id] == 0, name .. ": stream not read to its end")
end
serverConnection = newConnection(nil, true)
if isServerRuntime then
    g_server = { broadcastEvent = function(_, event, sendLocal) assert(sendLocal ~= true) post("all", event) end }
else
    g_client = { getServerConnection = function() return serverConnection end }
end

-- users, mission ------------------------------------------------------------------------------------------
users = {}
function addUser(id, farmId, isAdmin)
    users[id] = { id = id, farmId = farmId, connection = newConnection(id, false),
        getId = function() return id end, getIsMasterUser = function() return isAdmin == true end,
        getNickname = function() return "user" .. id end }
end
FarmManager = { SPECTATOR_FARM_ID = 0, FARM_ID_SEND_NUM_BITS = 4 }
g_farmManager = { getFarmByUserId = function(_, id) return users[id] and { farmId = users[id].farmId } end }
FSBaseMission = { INGAME_NOTIFICATION_INFO = {} }
notifications = {}
localFarmId = 1
g_currentMission = {
    vehicleSystem = { vehicles = {} }, playerSystem = { players = {} }, environment = { isSunOn = true },
    isMasterUser = false,
    getIsServer = function() return isServerRuntime end,
    getFarmId = function() return localFarmId end,
    accessHandler = { canFarmAccess = function(_, farmId, object) return farmId == object.farmId end },
    userManager = {
        getUserByConnection = function(_, c) return users[c.userId] end,
        getUserByUserId = function(_, id) return users[id] end,
    },
    addIngameNotification = function(_, _, text) table.insert(notifications, text) end,
    getNodeObject = function(_, n) return nodes[n].object end,
    hud = { sideNotification = nil },
}
g_localPlayer = { userId = 1, getCurrentVehicle = function() return localVehicle end }
function addPlayer(x, z)
    local player = { rootNode = newNode(x, z), getIsInVehicle = function(p) return p.inVehicle == true end }
    table.insert(g_currentMission.playerSystem.players, player)
    return player
end

-- specializations -------------------------------------------------------------------------------------------
AIJobVehicle, Motorized, Enterable, Wheels, Locomotive, Rideable = {}, {}, {}, {}, {}, {}
Drivable = { CRUISECONTROL_STATE_OFF = 0, CRUISECONTROL_STATE_ACTIVE = 1 }
VehicleMotor = { SHIFT_MODE_AUTOMATIC = 1, DIRECTION_CHANGE_MODE_AUTOMATIC = 1 }
SpecializationUtil = {
    hasSpecialization = function(spec, list) for _, s in pairs(list) do if s == spec then return true end end return false end,
    registerFunction = function(t, name, fn) assert(fn ~= nil, name) t.functions[name] = fn end,
    registerEventListener = function(t, name, class) assert(class[name] ~= nil, name) t.listeners[name] = class end,
}
vehicleTypes = {
    tractor = { specializations = { AIJobVehicle, Motorized, Enterable, Wheels }, specializationsByName = {} },
    train = { specializations = { AIJobVehicle, Motorized, Enterable, Wheels, Locomotive }, specializationsByName = {} },
    trailer = { specializations = { Wheels }, specializationsByName = {} },
}
TypeManager = { validateTypes = function() end }
typeManager = { typeName = "vehicle", getTypes = function() return vehicleTypes end,
    addSpecialization = function(_, name, spec) vehicleTypes[name].specializationsByName[spec] = true return true end }

-- vehicles ---------------------------------------------------------------------------------------------------
WHEELBASE = 2.8
MAX_STEER = math.rad(38)
WheelsUtil = { updateWheelsPhysics = function(self, dt, _, acceleration, handbrake)
    self.command = { acceleration = acceleration * self.seat, handbrake = handbrake }
end }

local vehicleMethods = {}
function vehicleMethods:raiseActive() self.asleep = false end
function vehicleMethods:getOwnerFarmId() return self.farmId end
function vehicleMethods:getName() return self.name end
function vehicleMethods:getIsAIActive() return self.helper == true end
function vehicleMethods:getAISteeringNode() return self.rootNode end
function vehicleMethods:getAISteeringSpeed() return steeringSpeed or 0.001 end
function vehicleMethods:getReverserDirection() return self.seat end
function vehicleMethods:getSteeringRotTimeByCurvature(c) return math.atan(WHEELBASE * c) end
function vehicleMethods:getMotor() return self.spec_motorized.motor end
function vehicleMethods:getIsMotorStarted() return self.motorOn end
function vehicleMethods:startMotor() self.motorOn = true end
function vehicleMethods:stopMotor() self.motorOn = false end
function vehicleMethods:getCanMotorRun() return self.fuel > 0 end
function vehicleMethods:getFillUnitFillLevelPercentage() return self.fuel end
function vehicleMethods:getSpeedLimit() return self.workSpeed or math.huge, false end
function vehicleMethods:getLastSpeed() return self.lastSpeedReal * 3600 end
function vehicleMethods:brake(f) self.parkBrake = f end
function vehicleMethods:getCruiseControlSpeed() return self.spec_drivable.cruiseControl.speed end
function vehicleMethods:getCruiseControlState() return self.spec_drivable.cruiseControl.state end
function vehicleMethods:setCruiseControlState(s) self.spec_drivable.cruiseControl.state = s end
function vehicleMethods:setCruiseControlMaxSpeed(s)
    self.numCruiseEvents = (self.numCruiseEvents or 0) + 1
    self.spec_drivable.cruiseControl.speed = s
end
function vehicleMethods:getLightsTypesMask() return self.mask end
function vehicleMethods:setLightsTypesMask(m) self.mask = m end
function vehicleMethods:updateAutomaticLights(on) self.mask = on and 3 or 0 self.lightSwitches = self.lightSwitches + 1 end
function vehicleMethods:getBeaconLightsVisibility() return self.beacon end
function vehicleMethods:setBeaconLightsVisibility(b) self.beacon = b end
function vehicleMethods:getIsSynchronized() return true end
function vehicleMethods:getIsEntered() return self == localVehicle end
function vehicleMethods:clearActionEventsTable(t) for k in pairs(t) do t[k] = nil end end
function vehicleMethods:addActionEvent(t, action, target, callback)
    assert(action ~= nil and callback ~= nil)
    t[action] = callback
    return true, action
end

function newVehicle(name, x, z, yaw, farmId, length)
    local v = { name = name, farmId = farmId or 1, rootNode = newNode(x, z, yaw), seat = 1, isServer = isServerRuntime,
        isClient = true, fuel = 1, motorOn = false, mask = 0, beacon = false, lightSwitches = 0, speed = 0,
        lastSpeedReal = 0, movingDirection = 0, finishedFirstUpdate = true, rotatedTime = 0, maxRotTime = MAX_STEER,
        minRotTime = -MAX_STEER, forceIsActive = false, size = { length = length or 5, width = 2.6, lengthOffset = 1 } }
    for k, f in pairs(vehicleMethods) do v[k] = f end
    for k, f in pairs(registeredType.functions) do v[k] = f end
    v.id = #objects + 1
    objects[v.id] = v
    v.rootVehicle, v.childVehicles = v, { v }
    nodes[v.rootNode].object, nodes[v.rootNode].flag, nodes[v.rootNode].radius = v, CollisionFlag.VEHICLE, 1.3
    v.spec_enterable = { isControlled = false, controllerUserId = 0 }
    v.spec_lights = { maxLightStateMask = 15 }
    v.spec_drivable = { cruiseControl = { speed = 12, state = 0 } }
    v.spec_motorized = { stopMotorOnLeave = true, gearShiftMode = 3, directionChangeMode = 2, propellantFillUnitIndices = { 1 },
        motor = { limit = 0, shift = 3, direction = 2, setSpeedLimit = function(m, l) m.limit = l end,
            setGearShiftMode = function(m, s) m.shift = s end, setDirectionChangeMode = function(m, s) m.direction = s end } }
    v["spec_" .. TrailMe.SPECIALIZATION_NAME] = {}
    TrailMeVehicle.onLoad(v)
    table.insert(g_currentMission.vehicleSystem.vehicles, v)
    return v
end

function enter(v, userId) v.spec_enterable.isControlled, v.spec_enterable.controllerUserId = true, userId end
function leave(v) v.spec_enterable.isControlled, v.spec_enterable.controllerUserId = false, 0 end
function deleteVehicle(v)
    v.isDeleting = true
    TrailMeVehicle.onDelete(v)
    nodes[v.rootNode], objects[v.id] = nil, nil
    v.rootNode, v.isDeleting, v.isDeleted = nil, false, true
    for i, other in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if other == v then table.remove(g_currentMission.vehicleSystem.vehicles, i) break end
    end
end

local function approach(value, target, step)
    if value < target then return math.min(value + step, target) end
    return math.max(value - step, target)
end

-- The mod commands followers through driveToPoint, the leader is moved by the script of the test.
local function move(v, dt)
    local s = dt * 0.001
    if v.script ~= nil then
        local speed, steer = v.script(v)
        v.speed = approach(v.speed, speed, (speed == 0 and 4 or 2) * s)
        v.steer = steer or 0
    elseif v.command ~= nil then
        local limit = math.min(v.spec_motorized.motor.limit / 3.6, 25)
        local direction = math.sign(v.command.acceleration)
        if v.command.handbrake then
            v.speed = approach(v.speed, 0, 6 * s)
        elseif direction ~= 0 and not v.stuck then
            local over = (math.abs(v.speed) - limit) * 3.6
            if over > 0 then
                v.speed = approach(v.speed, 0, math.min((over * 0.5) ^ 2, 1) * 6 * s)
            else
                v.speed = approach(v.speed, direction * limit, 1.4 * s)
            end
        end
        v.steer = v.rotatedTime
        v.command = nil
    else
        v.speed = approach(v.speed, 0, 5 * s)
    end
    if v.stuck then v.speed = 0 end
    v.maxBrake = math.max(v.maxBrake or 0, ((v.lastSpeed or 0) - math.abs(v.speed)) / s)
    v.lastSpeed = math.abs(v.speed)

    local p = nodes[v.rootNode]
    p.yaw = p.yaw + v.speed * math.tan(v.steer or 0) / WHEELBASE * s
    p.x, p.z = p.x + math.sin(p.yaw) * v.speed * s, p.z + math.cos(p.yaw) * v.speed * s
    v.lastSpeedReal = math.abs(v.speed) / 1000
    if math.abs(v.speed) > 0.01 then v.movingDirection = math.sign(v.speed) end
end

function step(dt)
    g_updateLoopIndex = g_updateLoopIndex + 1
    local overlaps = pendingOverlaps
    pendingOverlaps = {}
    for _, f in ipairs(overlaps) do f() end
    for _, v in ipairs({ unpack(g_currentMission.vehicleSystem.vehicles) }) do
        if not v.asleep then TrailMeVehicle.onUpdate(v, dt) end
    end
    TrailMe:update(dt)
    for _, v in ipairs(g_currentMission.vehicleSystem.vehicles) do move(v, dt) end
end
function run(seconds, each, dt)
    dt = dt or 16.6
    for _ = 1, math.floor(seconds * 1000 / dt) do
        step(dt)
        if each ~= nil then each(dt * 0.001) end
    end
end

-- everything around ----------------------------------------------------------------------------------------------
texts, missingTexts = {}, {}
g_i18n = { getText = function(_, key)
    if texts[key] == nil then missingTexts[key] = true end
    return texts[key] or "?"
end }
MessageType = { CURRENT_MISSION_LOADED = 1 }
g_messageCenter = { subscribeOneshot = function(_, _, fn, target) missionLoaded = function() fn(target) end end,
    unsubscribeAll = function() end }
commands = {}
function addConsoleCommand(name, _, method, target) assert(target[method] ~= nil) commands[name] = function(...) return target[method](target, ...) end end
function removeConsoleCommand(name) commands[name] = nil end
function addModEventListener() end
InputAction = { FOLGEMIR_TOGGLE = "FOLGEMIR_TOGGLE", FOLGEMIR_UEBERGABE = "FOLGEMIR_UEBERGABE", FOLGEMIR_STOPP = "FOLGEMIR_STOPP" }
GS_PRIO_LOW = 1
local nothing = function() end
g_inputBinding = { setActionEventText = nothing, setActionEventTextPriority = nothing, setActionEventTextVisibility = nothing }

files = {}
function createFolder(path) createdFolder = path end
local function xmlHandle(path, data)
    return { getFloat = function(_, k) return data[k] end, setFloat = function(_, k, v) assert(type(v) == "number", k) data[k] = v end,
        save = function() files[path] = data end, delete = nothing }
end
XMLFile = {
    loadIfExists = function(_, path) return files[path] and xmlHandle(path, files[path]) end,
    create = function(_, path) return xmlHandle(path, {}) end,
}

-- menu and HUD
local elementMethods = {}
function elementMethods:clone(parent)
    local copy = newElement(self.name)
    for _, child in ipairs(self.elements) do table.insert(copy.elements, child:clone(nil)) end
    if parent ~= nil then table.insert(parent.elements, copy) end
    return copy
end
function elementMethods:setText(t) self.text = t end
function elementMethods:setTexts(t) self.texts = t end
function elementMethods:setState(s) self.state = s end
function elementMethods:setDisabled(d) self.disabled = d end
function elementMethods:setCanChangeState(c) self.canChange = c end
function elementMethods:setImageColor(_, r) assert(r ~= nil) self.color = r end
function elementMethods:invalidateLayout() end
function newElement(name, children)
    return setmetatable({ name = name, elements = children or {} }, { __index = elementMethods })
end
InGameMenu = {}
InGameMenuSettingsFrame = { COLOR_ALTERNATING = { [true] = { 1, 1, 1, 1 }, [false] = { 2, 2, 2, 1 } }, onFrameOpen = nothing }
local nextFocus = 0
FocusManager = { currentFocusData = { idToElementMapping = {} }, setGui = nothing,
    serveAutoFocusId = function() nextFocus = nextFocus + 1 return "f" .. nextFocus end,
    loadElementFromCustomValues = function(_, e) FocusManager.currentFocusData.idToElementMapping[e.focusId] = e end }
settingsLayout = newElement("layout", { newElement("sectionHeader") })
g_gui = { screenControllers = { [InGameMenu] = { pageSettings = { name = "pageSettings", controlsList = {},
    generalSettingsLayout = settingsLayout,
    multiVolumeVoiceBox = newElement("box", { newElement("option", { newElement("tooltip") }), newElement("title") }) } } } }

HUD = { COLOR = { BACKGROUND = { 0, 0, 0, 1 }, ACTIVE = { 0, 1, 0, 1 } } }
RenderText = { ALIGN_LEFT = 0, ALIGN_RIGHT = 1 }
SideNotification = { MAX_NOTIFICATIONS = 5, draw = function(self) for _, bar in ipairs(self.progressBars) do bar.isVisible = false end end }
g_overlayManager = { createOverlay = function()
    return { setColor = nothing, setDimension = nothing, setPosition = nothing, render = nothing, delete = nothing } end }
rendered = {}
function setTextBold() end
function setTextAlignment() end
function setTextColor(r, g, b, a) assert(a ~= nil) end
function setTextWrapWidth() end
function utf8ToUpper(t) return string.upper(t) end
function getTextWidth(size, t) return #t * size * 0.5 end
function getTextHeight(size) return size end
function renderText(x, y, size, t) table.insert(rendered, { x = x, y = y, text = t }) end
function drawDebugLine() numLines = (numLines or 0) + 1 end
