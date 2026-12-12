"""Drives the mod on top of a simulated game: path, speed, obstacles, requests, events, menu and HUD.

Usage: py tests/run_tests.py [path to the extracted dataS/scripts]
With the game scripts the real AIVehicleUtil steers, otherwise the driving tests are skipped.
"""
import io
import os
import re
import sys
import xml.etree.ElementTree as ET

from lupa import lua51 as lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
GAME = sys.argv[1] if len(sys.argv) > 1 else None


def read(path):
    with io.open(path, encoding="utf-8-sig") as file:
        return file.read()


DESC = ET.fromstring(read(os.path.join(ROOT, "modDesc.xml")).encode("utf-8"))


def new_game(is_server=True, setup=""):
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("isServerRuntime = %s" % ("true" if is_server else "false"))
    lua.execute(read(os.path.join(HERE, "game_stub.lua")))
    lua.execute("function loadChunk(code, name) local f, e = loadstring(code, name) if f == nil then error(e) end f() end")
    load = lua.globals().loadChunk
    for node in DESC.iter("text"):
        if node.get("name"):
            lua.globals().texts[node.get("name")] = node.find("en").text
    if GAME:
        load(read(os.path.join(GAME, "vehicles/ai/AIVehicleUtil.lua")), "=AIVehicleUtil")
    else:
        lua.execute("AIVehicleUtil = { driveToPoint = function() end }")
    if setup:
        lua.execute(setup)
    names = [n.get("filename") for n in DESC.iter("specialization")] + [n.get("filename") for n in DESC.iter("sourceFile")]
    for name in names:
        load(read(os.path.join(ROOT, name)), "=" + os.path.basename(name))
    lua.execute("""
        g_currentModSettingsDirectory = "modSettings/FS25_YieldFactor/"
        registeredType = { functions = {}, listeners = {} }
        TrailMeVehicle.registerFunctions(registeredType)
        TrailMeVehicle.registerEventListeners(registeredType)
        TypeManager.validateTypes(typeManager)
        TrailMe:loadMap()
        function spec(v) return TrailMeVehicle.getSpec(v) end
        S = TrailMeSettings.values
        -- distance between the paths of the rear axles
        function record(v, list) local x, _, z = getWorldTranslation(v.rootNode) table.insert(list, { x, z }) end
        function deviation(path, v)
            local x, _, z = getWorldTranslation(v.rootNode)
            local best = math.huge
            for _, p in ipairs(path) do best = math.min(best, MathUtil.vector2Length(p[1] - x, p[2] - z)) end
            return best
        end
        function bumperGap(front, rear)
            local x1, _, z1 = getWorldTranslation(front.rootNode)
            local x2, _, z2 = getWorldTranslation(rear.rootNode)
            return MathUtil.vector2Length(x1 - x2, z1 - z2) - 5
        end
        function convoy(n, user)
            local leader = newVehicle("leader", 0, 0, 0)
            enter(leader, user or 1)
            localVehicle = leader
            local f = {}
            for i = 1, n do f[i] = newVehicle("follower" .. i, 0, -14 * i, 0) end
            for i = 1, n do assert(FollowServer.requestStart({ userId = 1, farmId = 1 }, leader, f[i]) ~= nil) end
            return leader, f
        end
        addUser(1, 1, false)
    """)
    return lua


DRIVING = {
    "keeps distance and path at 12, 30 and 50 km/h through bends": """
        for _, kmh in ipairs({ 12, 30, 50 }) do
            S.maxSpeed, S.distance, S.searchRadius = 60, 10, 60
            local leader, f = convoy(3)
            for i = 1, 3 do assert(spec(f[i]).isFollowing, "not following") end
            local path, t = {}, 0
            local bend = math.atan(WHEELBASE / math.max(14, (kmh / 3.6) ^ 2 / 1.6))
            leader.script = function()
                local phase = t % 40
                local steer = (phase > 10 and phase < 16) and bend or ((phase > 22 and phase < 28) and -bend or 0)
                return kmh / 3.6, steer
            end
            local worst, minGap, maxGap, stops = 0, math.huge, 0, 0
            run(90, function(s)
                t = t + s
                record(leader, path)
                if t > 40 and math.floor(t * 60) % 30 == 0 then
                    for i = 1, 3 do
                        worst = math.max(worst, deviation(path, f[i]))
                        local gap = bumperGap(f[i - 1] or leader, f[i])
                        minGap, maxGap = math.min(minGap, gap), math.max(maxGap, gap)
                        if f[i].speed < 1 then stops = stops + 1 end
                    end
                end
            end)
            note(string.format("%d km/h: beside %.2f m, gap %.1f - %.1f m", kmh, worst, minGap, maxGap))
            assert(worst < 0.5, "leaves the path: " .. worst)
            assert(minGap > 4.5, "too close: " .. minGap)
            assert(maxGap < 26, "falls behind: " .. maxGap)
            assert(stops == 0, "stops while driving")
            for _, v in ipairs({ leader, f[1], f[2], f[3] }) do v.script = nil end
            FollowServer.stopLine(leader)
            while #g_currentMission.vehicleSystem.vehicles > 0 do deleteVehicle(g_currentMission.vehicleSystem.vehicles[1]) end
        end
        return true""",
    "does not sway at 50 km/h with slow steering": """
        S.searchRadius, steeringSpeed = 60, 0.0003
        local leader, f = convoy(2)
        local path, t, worst, swing = {}, 0, 0, 0
        leader.script = function() return 14, (t > 20 and t < 23) and 0.03 or 0 end
        run(60, function(s) t = t + s record(leader, path)
            if t > 20 then worst = math.max(worst, deviation(path, f[2])) end
            if t > 45 then swing = math.max(swing, math.abs(f[2].rotatedTime)) end end)
        note(string.format("beside %.2f m, steering afterwards %.4f rad", worst, swing))
        return worst < 0.6 and swing < 0.005""",
    "follows a headland turn without cutting it": """
        S.searchRadius = 60
        local leader, f = convoy(1)
        local path, t = {}, 0
        local full = math.atan(WHEELBASE / 6)
        leader.script = function()
            if t < 12 then return 3 end
            if t < 12 + math.pi * 6 / 3 then return 3, full end
            return 3
        end
        local worst = 0
        run(45, function(s) t = t + s record(leader, path) if t > 8 then worst = math.max(worst, deviation(path, f[1])) end end)
        note(string.format("beside %.2f m, gap %.1f m", worst, bumperGap(leader, f[1])))
        return worst < 0.8 and math.abs(bumperGap(leader, f[1]) - 10.7) < 1.5""",
    "stops smoothly behind an emergency stop from 50 km/h": """
        S.searchRadius = 60
        local leader, f = convoy(2)
        local speed = 14
        leader.script = function() return speed end
        run(40)
        speed = 0
        local minGap = math.huge
        run(15, function() minGap = math.min(minGap, bumperGap(leader, f[1]), bumperGap(f[1], f[2])) end)
        note(string.format("closest %.1f m, then %.1f m", minGap, bumperGap(leader, f[1])))
        return minGap > 3 and f[1].speed == 0 and f[2].speed == 0""",
    "does not start and stop all the time behind a crawling leader": """
        S.searchRadius = 60
        local leader, f = convoy(1)
        leader.script = function() return 0.8 end
        run(30)
        local starts, was = 0, true
        run(60, function() local moving = f[1].speed > 0.05 if moving and not was then starts = starts + 1 end was = moving end)
        note(starts .. " starts in a minute")
        return starts <= 2""",
    "shunting: drops the path the leader has reversed over": """
        S.searchRadius = 60
        local leader, f = convoy(1)
        local t = 0
        leader.script = function()
            if t < 15 then return 3 end
            if t < 21 then return -2.5 end
            if t < 23 then return 0 end
            return 3, t < 25 and 0.3 or 0
        end
        local path, worst, maxYawStep = {}, 0, 0
        run(20.5, function(s) t = t + s end)
        local length = spec(f[1]).trail:getLength()
        run(30, function(s)
            t = t + s
            if t > 23 then record(leader, path) end
        end)
        local x, _, z = getWorldTranslation(f[1].rootNode)
        worst = deviation(path, f[1])
        note(string.format("path left after reversing %.1f m, beside %.2f m", length, worst))
        return length < 22 and worst < 0.7""",
    "a leader that drives in reverse seat leaves a path as well": """
        S.searchRadius = 60
        local leader, f = convoy(1)
        nodes[leader.rootNode].yaw = math.pi
        leader.seat = -1
        leader.script = function() return -3 end
        run(20)
        note(string.format("gap %.1f m", bumperGap(leader, f[1])))
        return f[1].speed > 2 and bumperGap(leader, f[1]) < 15""",
    "a follower with reversed seat drives its path too": """
        S.searchRadius = 60
        local leader, f = convoy(1)
        nodes[f[1].rootNode].yaw = math.pi
        f[1].seat = -1
        local t, path = 0, {}
        leader.script = function() return 3, (t > 10 and t < 14) and 0.2 or 0 end
        run(30, function(s) t = t + s record(leader, path) end)
        note(string.format("beside %.2f m, speed %.1f", deviation(path, f[1]), f[1].speed))
        return deviation(path, f[1]) < 0.8 and f[1].speed < -2""",
    "turns round if the leader stands behind it": """
        S.searchRadius = 60
        local leader = newVehicle("leader", 3, -15, math.pi) enter(leader, 1) localVehicle = leader
        local f = newVehicle("follower", 0, 0, 0)
        FollowServer.requestStart({ userId = 1, farmId = 1 }, leader, f)
        leader.script = function() return 2 end
        run(60)
        note(string.format("gap %.1f m", bumperGap(leader, f)))
        return spec(f).isFollowing and bumperGap(leader, f) < 14""",
    "brakes in time for a player on foot and carries on": """
        S.searchRadius = 60
        local leader, f = convoy(1)
        S.distance, S.range = 40, 400
        leader.script = function() return 12 end
        run(25)
        local _, _, z = getWorldTranslation(f[1].rootNode)
        local player = addPlayer(0.5, z + 42)
        local closest = math.huge
        leader.script = function() return 6 end
        run(12, function() local _, _, z2 = getWorldTranslation(f[1].rootNode)
            closest = math.min(closest, z + 42 - z2 - 3.5) end)
        local stopped = f[1].speed
        nodes[player.rootNode].x = 10
        run(5)
        note(string.format("stopped %.1f m in front of the player, goes on with %.1f m/s", closest, f[1].speed))
        return stopped == 0 and closest > 1 and closest < 6 and f[1].speed > 2 and spec(f[1]).isFollowing""",
    "brakes for a vehicle in the way, not for one beside it or for its leader": """
        S.searchRadius = 60
        local leader, f = convoy(1)
        local beside = newVehicle("parked", 3.4, 60, 0, 2)
        leader.script = function() return 8 end
        run(20)
        assert(f[1].speed > 5, "brakes for a vehicle beside the path")
        local _, _, z = getWorldTranslation(f[1].rootNode)
        S.distance = 40
        leader.script = function() return 8 end
        run(12)
        _, _, z = getWorldTranslation(f[1].rootNode)
        local parked = newVehicle("crossing", 0, z + 38, 1.5, 2)
        run(18)
        local _, _, z2 = getWorldTranslation(f[1].rootNode)
        local rest = z + 38 - z2 - 3.5
        local warned = false
        for _, e in ipairs(outbox) do warned = warned or e.name == "TrailMeMessageEvent" end
        note(string.format("stopped %.1f m in front", rest))
        return f[1].speed == 0 and rest > 1.5 and rest < 8 and warned""",
    "obstacle braking can be turned off": """
        S.searchRadius, S.brakeForObstacles = 60, 0
        local leader, f = convoy(1)
        addPlayer(0, 30)
        leader.script = function() return 5 end
        run(20)
        return numOverlaps == 0 and f[1].speed > 3""",
    "respects working speed and top speed": """
        S.searchRadius, S.maxSpeed = 60, 30
        local leader, f = convoy(1)
        f[1].workSpeed = 15
        leader.script = function() return 7 end
        run(15)
        local working = f[1].speed * 3.6
        f[1].workSpeed = nil
        leader.script = function() return 10 end
        run(10)
        note(string.format("%.1f and %.1f km/h", working, f[1].speed * 3.6))
        return working < 15.6 and f[1].speed * 3.6 < 30.6 and f[1].speed * 3.6 > 28""",
    "a stuck follower warns, lights its beacon and is given up": """
        S.searchRadius = 60
        local leader, f = convoy(2)
        f[1].stuck = true
        leader.script = function() return 2 end
        run(14)
        local beacon = f[1].beacon
        run(40)
        return beacon and not f[1].beacon and not spec(f[1]).isFollowing and spec(f[2]).leader == leader""",
    "a vehicle without updates of its own is driven as well": """
        S.searchRadius = 60
        local leader, f = convoy(1)
        f[1].asleep = true
        leader.script = function() return 3 end
        run(20)
        return f[1].speed > 2""",
}

LOGIC = {
    "only real vehicles get the specialization": """
        local key = "FS25_TrailMe.trailMe"
        return vehicleTypes.tractor.specializationsByName[key] and not vehicleTypes.train.specializationsByName[key]
            and not vehicleTypes.trailer.specializationsByName[key]""",
    "settings go into the own folder and take over old names": """
        assert(files["modSettings/FS25_TrailMe/settings.xml"] ~= nil, "not written")
        assert(files["modSettings/FS25_YieldFactor/settings.xml"] == nil)
        files["modSettings/FS25_TrailMe/settings.xml"] = { ["folgeMir.abstand"] = 25, ["folgeMir.maxTempo"] = 9999, ["folgeMir.licht"] = 2 }
        TrailMeSettings.loadFromFile()
        return S.distance == 25 and S.maxSpeed == 90 and S.lights == 2 and S.maxFollowers == 4""",
    "the vehicle is handed back as it was": """
        local leader = newVehicle("leader", 0, 0, 0) enter(leader, 1) localVehicle = leader
        local f = newVehicle("f", 0, -10, 0)
        f.mask, f.beacon = 1, true
        leader.script = function() return 2 end
        FollowControls.toggle()
        assert(spec(f).isFollowing and f.forceIsActive and f.spec_motorized.motor.shift == 1)
        run(5)
        assert(f.motorOn and f.mask == 0 and not f.beacon)
        leader.mask = 1 run(1) assert(f.mask == 3) leader.mask = 0 run(1)
        FollowControls.stopLine()
        return not spec(f).isFollowing and f.forceIsActive == false and f.mask == 1 and f.beacon and not f.motorOn
            and f.spec_drivable.cruiseControl.speed == 12 and f.spec_drivable.cruiseControl.state == 0
            and f.spec_motorized.stopMotorOnLeave and f.spec_motorized.motor.shift == 3
            and f.spec_motorized.motor.direction == 2 and f.numCruiseEvents == 2""",
    "lights already on stay untouched if the leader has them on": """
        local leader = newVehicle("leader", 0, 0, 0) enter(leader, 1) localVehicle = leader leader.mask = 1
        local f = newVehicle("f", 0, -10, 0) f.mask = 1
        FollowControls.toggle() run(3) FollowControls.stopLine()
        return f.lightSwitches == 0 and f.mask == 1""",
    "getting in ends following with the cruise control off": """
        local leader = newVehicle("leader", 0, 0, 0) enter(leader, 1) localVehicle = leader
        leader.script = function() return 4 end
        local f = newVehicle("f", 0, -10, 0)
        FollowControls.toggle() run(6)
        enter(f, 1) leave(leader) localVehicle = f run(0.1)
        return not spec(f).isFollowing and f.spec_drivable.cruiseControl.state == 0 and f.motorOn and f.parkBrake == nil""",
    "a helper takes over without being braked": """
        local leader = newVehicle("leader", 0, 0, 0) enter(leader, 1) localVehicle = leader
        local f = newVehicle("f", 0, -10, 0)
        f.helper = true FollowControls.toggle() assert(not spec(f).isFollowing)
        f.helper = false FollowControls.toggle() assert(spec(f).isFollowing)
        f.helper = true run(0.1)
        return not spec(f).isFollowing and f.parkBrake == nil and f.spec_motorized.motor.shift == 1""",
    "selling a vehicle closes the line": """
        S.searchRadius = 60
        local leader, f = convoy(3)
        leader.script = function() return 3 end run(10)
        deleteVehicle(f[1])
        assert(spec(f[2]).leader == leader and spec(f[3]).leader == f[2])
        run(20)
        assert(spec(f[2]).isFollowing and spec(f[3]).isFollowing)
        deleteVehicle(leader)
        return not spec(f[2]).isFollowing and not spec(f[3]).isFollowing and table.size(FollowerChain.followers) == 0""",
    "the line waits for a driver who got out and ends once he is gone": """
        S.searchRadius, S.abandonTime = 60, 10
        local leader, f = convoy(2) run(1)
        leave(leader) run(60) assert(spec(f[1]).isFollowing)
        users[1] = nil run(9) assert(spec(f[1]).isFollowing)
        run(2) return not spec(f[1]).isFollowing and not spec(f[2]).isFollowing""",
    "a line that gets too far behind ends": """
        S.searchRadius, S.range, S.maxSpeed = 60, 60, 5
        local leader, f = convoy(2)
        leader.script = function() return 10 end
        run(20) return not spec(f[1]).isFollowing and not spec(f[2]).isFollowing""",
    "handing over appends to the line of the other player or is refused": """
        S.searchRadius, S.maxFollowers = 60, 3
        addUser(2, 2)
        local leader, f = convoy(2)
        local other = newVehicle("other", 4, 0, 0, 2) enter(other, 2)
        local o = newVehicle("o1", 4, -10, 0, 2)
        FollowServer.requestStart({ userId = 2, farmId = 2 }, other, o)
        assert(FollowServer.requestHandover(leader, other) == "handedOver")
        local line = FollowerChain.getLine(other)
        assert(#line == 3 and line[1] == o and line[2] == f[1] and line[3] == f[2] and #FollowerChain.getLine(leader) == 0)
        local extra = newVehicle("extra", 0, -12, 0)
        FollowServer.requestStart({ userId = 1, farmId = 1 }, leader, extra)
        assert(FollowServer.requestHandover(leader, other) == "handoverFull")
        return spec(extra).leader == leader and #FollowerChain.getLine(other) == 3""",
    "the server refuses everything a client must not do": """
        addUser(2, 2) addUser(3, 1, true)
        local leader = newVehicle("leader", 0, 0, 0) enter(leader, 1)
        local own, foreign = newVehicle("own", 0, -10, 0, 1), newVehicle("foreign", 3, -10, 0, 2)
        local far, taken = newVehicle("far", 0, -200, 0, 1), newVehicle("taken", 6, -10, 0, 1)
        enter(taken, 2)
        local R = TrailMeRequestEvent
        local function ask(user, action, a, b)
            outbox = {}
            FollowServer.handleRequest(users[user] and users[user].connection or { userId = user }, action, a, b)
            local e = outbox[#outbox]
            return e ~= nil and e.name == "TrailMeMessageEvent" and FollowMessages.LIST[e.data[1]] or nil
        end
        assert(ask(99, R.ACTION_START, leader, own) == nil and not spec(own).isFollowing)
        assert(ask(2, R.ACTION_START, leader, own) == nil and not spec(own).isFollowing, "foreign driver")
        assert(ask(1, R.ACTION_START, leader, foreign) == "notAllowed")
        assert(ask(1, R.ACTION_START, leader, far) == "tooFar")
        assert(ask(1, R.ACTION_START, leader, taken) == "notAvailable")
        assert(ask(1, R.ACTION_START, leader, leader) == "notAvailable")
        assert(ask(1, R.ACTION_START, leader, nil) == "notAvailable")
        assert(ask(1, R.ACTION_START, leader, own) == "started" and spec(own).isFollowing)
        assert(ask(1, R.ACTION_START, leader, own) == "notAvailable")
        assert(ask(2, R.ACTION_STOP, taken, own) == "notAllowed" and spec(own).isFollowing)
        ask(1, R.ACTION_STOP_EVERYTHING) assert(spec(own).isFollowing)
        ask(3, R.ACTION_STOP_EVERYTHING)
        return not spec(own).isFollowing""",
    "only administrators change server settings": """
        addUser(3, 1, true)
        local d = TrailMeSettings.find("distance")
        receive("TrailMeSettingsEvent", { 1, d.index, 25 }, users[1].connection) assert(S.distance == 10)
        receive("TrailMeSettingsEvent", { 1, TrailMeSettings.find("hudMode").index, 0 }, users[3].connection) assert(S.hudMode == 1)
        receive("TrailMeSettingsEvent", { 1, 200, 25 }, users[3].connection)
        receive("TrailMeSettingsEvent", { 1, d.index, 0/0 }, users[3].connection) assert(S.distance == 10)
        receive("TrailMeSettingsEvent", { 1, d.index, 25 }, users[3].connection)
        return S.distance == 25 and outbox[#outbox].to == "all" """,
    "console commands answer": """
        S.searchRadius = 60
        local leader, f = convoy(1) run(1)
        for _, name in ipairs({ "fmInfo", "fmDebug", "fmFolge" }) do assert(type(commands[name]()) == "string") end
        assert(commands.fmSet("abstand", "15") == "distance = 15" and S.distance == 15)
        assert(string.find(commands.fmSet("x", "1"), "Usage") and string.find(commands.fmSet("distance", "abc"), "number"))
        TrailMe:deleteMap()
        return next(commands) == nil""",
    "menu: rows, colours, focus and values": """
        TrailMe:update(16)
        assert(#SettingsRows.rows == 12, #SettingsRows.rows)
        local first, second = SettingsRows.rows[1], SettingsRows.rows[2]
        assert(first.box.color == 1 and second.box.color == 2 and first.option.texts[first.option.state] == "10 m")
        first.option.onClickCallback(first.option.target, 1) assert(S.distance == 3)
        FocusManager.setGui()
        assert(FocusManager.currentFocusData.idToElementMapping[first.box.focusId] ~= nil)
        InGameMenuSettingsFrame.onFrameOpen()
        return first.option.state == 1 and first.option.canChange and SettingsRows.header.text == "Trail Me" """,
    "menu: the host is never locked out": """
        for _ = 1, 10 do TrailMe:update(16) end
        for _, line in ipairs(logLines) do assert(not string.find(line, "locked"), line) end
        return SettingsRows.rows[1].option.canChange""",
    "HUD line stays below notifications and progress bars": """
        local d = { notificationQueue = { {} }, progressBars = { { isVisible = true, title = "Pipe", text = "wheat", progress = 0.5 } },
            bgRight = { width = 1, height = 25 }, notificationOffsetY = 6, textOffsetY = 6, textSize = 16, barHeight = 20,
            progressBarTextSize = 12, textMaxWidth = 330, progressBarSectionOffsetY = 5, isSaving = true,
            getPosition = function() return 1000, 900 end, scalePixelToScreenHeight = function(_, v) return v end,
            scalePixelValuesToScreenVector = function(_, x, y) return x, y end }
        g_currentMission.hud.sideNotification = d
        S.searchRadius, S.showTrail = 60, 1
        local leader = convoy(2) leader.script = function() return 3 end run(5)
        SideNotification.draw(d) FollowHud.draw()
        local low = rendered[#rendered]
        assert(low.y == 900 - (6 + 12 + 12 + 20) - 5 - 3 * 31 + 6, low.y)
        assert(low.text == texts.trailMe_hud_several .. " 2")
        g_updateLoopIndex = g_updateLoopIndex + 10 FollowHud.draw()
        assert(rendered[#rendered].y == 900 - 3 * 31 + 6)
        S.hudMode = 2 FollowHud.draw()
        return rendered[#rendered].x == S.hudX and numLines > 0""",
    "keys are registered while sitting in the vehicle": """
        local leader = newVehicle("leader", 0, 0, 0) localVehicle = leader
        TrailMeVehicle.onRegisterActionEvents(leader, true, true)
        local n = table.size(spec(leader).actionEvents)
        TrailMeVehicle.onRegisterActionEvents(leader, false, false)
        return n == 3 and table.size(spec(leader).actionEvents) == 0""",
    "dedicated server never touches the local player": """
        g_dedicatedServer, g_localPlayer, g_gui = {}, nil, nil
        addUser(2, 1)
        local leader = newVehicle("leader", 0, 0, 0) enter(leader, 2)
        local f = newVehicle("f", 0, -10, 0)
        FollowServer.handleRequest(users[2].connection, TrailMeRequestEvent.ACTION_START, leader, f)
        leader.script = function() return 5 end run(20)
        f.stuck = true run(40)
        TrailMe:draw() commands.fmInfo() commands.fmFolge() commands.fmSet("distance", "12")
        return not spec(f).isFollowing and #notifications == 0""",
    "every message and setting has its text": """
        for _, id in ipairs(FollowMessages.LIST) do FollowMessages.show(id, "x") end
        TrailMe:update(16)
        for key in pairs(missingTexts) do error("missing " .. key) end
        return true""",
    "a ring buffer that is full keeps going": """
        local trail = Trail.new(0, 0, 0)
        for i = 1, 6000 do trail:extend(0, 0, i * 0.5) end
        assert(trail.last - trail.first < Trail.CAPACITY and trail.cursor >= trail.first)
        trail:advance(0, (trail.cursor + 2) * 0.5)
        local _, _, z = trail:getPointAhead(10)
        return z ~= nil and trail:getLength() > 2000""",
}


def network_test():
    """Late join with the leader arriving after the follower, refusal, start and stop, seen by a client."""
    server, client = new_game(True), new_game(False)
    server.execute("""addUser(2, 1) leader = newVehicle("leader", 0, 0, 0) enter(leader, 2)
        f = newVehicle("f", 0, -10, 0) S.searchRadius = 33
        FollowServer.handleRequest(users[2].connection, TrailMeRequestEvent.ACTION_START, leader, f)""")

    def copy(source, target):
        return target.table_from([source[i] for i in range(1, len(source) + 1)])

    def deliver(source, target, connection):
        box = source.globals().outbox
        for i in range(1, len(box) + 1):
            target.globals().receive(box[i].name, copy(box[i].data, target), target.eval(connection))
        source.execute("outbox = {}")

    client.execute("""leader = newVehicle("leader", 0, 0, 0) f = newVehicle("f", 0, -10, 0)
        enter(leader, 2) g_localPlayer.userId = 2 localVehicle = leader objects[leader.id] = nil""")
    server.execute("outbox = {} streams[900] = {} TrailMeVehicle.onWriteStream(f, 900, nil)")
    client.globals().joinData = copy(server.eval("streams[900]"), client)
    client.execute("""streams[900] = joinData TrailMeVehicle.onReadStream(f, 900, nil)
        assert(f:fmFolgtGerade() and f:fmGetZiel() == nil)
        objects[leader.id] = leader assert(f:fmGetZiel() == leader and #FollowerChain.getLine(leader) == 1)
        missionLoaded()""")
    deliver(client, server, "users[2].connection")
    deliver(server, client, "serverConnection")
    assert client.eval("S.searchRadius") == 33
    assert client.eval('files["modSettings/FS25_TrailMe/settings.xml"]["trailMe.searchRadius"]') == 20

    client.execute("FollowControls.stopLine() assert(f:fmFolgtGerade())")
    deliver(client, server, "users[2].connection")
    deliver(server, client, "serverConnection")
    assert client.eval("f:fmFolgtGerade()") is False and client.eval("#notifications") == 1

    client.execute("FollowControls.toggle()")
    deliver(client, server, "users[2].connection")
    server.execute("f.stuck = true leader.script = function() return 3 end run(25)")
    deliver(server, client, "serverConnection")
    client.execute("assert(f:fmFolgtGerade() and f:fmGetZiel() == leader)")
    assert client.eval("#notifications") == 3, client.eval("table.concat(notifications, '|')")
    client.execute('TrailMe:update(16) assert(SettingsRows.rows[1].option.disabled and SettingsRows.rows[11].option.canChange)')


def login_test():
    """Logging in and out switches the rows at once, without opening the page again."""
    client = new_game(False)
    client.execute("""
        local function check(canEdit)
            for _, row in ipairs(SettingsRows.rows) do
                local expected = canEdit or row.definition.isLocal == true
                assert(row.option.canChange == expected and row.option.disabled == not expected, row.definition.id)
            end
            assert((SettingsRows.header.text == "Trail Me") == canEdit, SettingsRows.header.text)
        end
        TrailMe:update(16) check(false)
        logLines = {}
        g_currentMission.isMasterUser = true
        TrailMe:update(16) check(true)
        for _ = 1, 5 do TrailMe:update(16) end
        assert(#logLines == 1, "lines in the log: " .. #logLines)
        SettingsRows.rows[1].option.onClickCallback(nil, 1)
        assert(outbox[#outbox].name == "TrailMeSettingsEvent", "change not sent")
        g_currentMission.isMasterUser = false
        TrailMe:update(16) check(false)
        assert(#logLines == 2)
    """)


def main():
    failed = total = 0
    groups = [LOGIC] + ([DRIVING] if GAME else [])
    for group in groups:
        for title, code in group.items():
            total += 1
            lua = new_game()
            lua.execute("notes = {} function note(t) table.insert(notes, t) end")
            try:
                ok, reason = bool(lua.execute(code)), ""
            except lupa.LuaError as error:
                ok, reason = False, str(error).splitlines()[0]
            failed += not ok
            notes = "; ".join(lua.eval("notes").values())
            print("%s %s%s%s" % ("ok   " if ok else "FAIL ", title, " [%s]" % notes if notes else "", " - " + reason if reason else ""))
    for title, test in (("client and server agree: late join, settings, request, warning", network_test),
                        ("menu: rows follow an admin login while the section exists", login_test)):
        total += 1
        try:
            test()
            print("ok    " + title)
        except (AssertionError, lupa.LuaError) as error:
            failed += 1
            print("FAIL  %s - %s" % (title, (str(error).splitlines() or [""])[0]))
    print("%d of %d passed" % (total - failed, total))
    return failed


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
