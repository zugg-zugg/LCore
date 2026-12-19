-- Game helpers for the HUD: controls, screen projection, "is the player busy elsewhere".
-- Based on Dashing's dashing_utils (client/game.lua), used with his permission.
-- Each native is wrapped so a missing or renamed one switches its feature off once, with a
-- console line, instead of erroring every frame.

LCoreUI = LCoreUI or {}
local Game = {}
LCoreUI.Game = Game

local NATIVE_DISABLE_CONTROL = 0xF863094301664992

local hashes = {}
local controlsBroken = false
local projectBroken = false
local projectMisses = 0

local function hash(name)
    local h = hashes[name]
    if h then return h end
    if type(name) == 'number' then
        h = name
    elseif name:sub(1, 2) == '0x' then
        h = tonumber(name:sub(3), 16)
    else
        h = GetHashKey(name)
    end
    hashes[name] = h
    return h
end

function Game.Coords()
    return GetEntityCoords(PlayerPedId())
end

function Game.Heading()
    return GetEntityHeading(PlayerPedId())
end

function Game.Blocked(allowVehicle)
    if IsPauseMenuActive() then return true end
    if IsNuiFocused() then return true end
    if IsPlayerDead(PlayerId()) then return true end
    if not allowVehicle and GetVehiclePedIsIn(PlayerPedId(), false) ~= 0 then return true end
    return false
end

function Game.ControlJustPressed(name)
    if controlsBroken then return false end
    local ok, pressed = pcall(IsControlJustPressed, 0, hash(name))
    if not ok then
        controlsBroken = true
        print(('[lcore-ui] IsControlJustPressed failed (%s); scroll input off, arrow keys still work'):format(pressed))
        return false
    end
    return pressed == true or pressed == 1
end

function Game.DisableControls(list)
    if controlsBroken then return end
    for i = 1, #list do
        local ok, err = pcall(Citizen.InvokeNative, NATIVE_DISABLE_CONTROL, 0, hash(list[i]), true)
        if not ok then
            controlsBroken = true
            print(('[lcore-ui] DisableControlAction failed (%s)'):format(err))
            return
        end
    end
end

function Game.CanProject()
    return not projectBroken
end

function Game.Project(coords)
    if projectBroken then return nil end
    local ok, onScreen, x, y = pcall(GetScreenCoordFromWorldCoord, coords, Citizen.PointerValueFloat(), Citizen.PointerValueFloat())
    if not ok then
        projectBroken = true
        print(('[lcore-ui] GetScreenCoordFromWorldCoord failed (%s); using the fixed anchor'):format(onScreen))
        return nil
    end
    if type(x) ~= 'number' or type(y) ~= 'number' then
        projectMisses = projectMisses + 1
        if projectMisses > 120 then
            projectBroken = true
            print('[lcore-ui] GetScreenCoordFromWorldCoord returns no screen position; using the fixed anchor')
        end
        return nil
    end
    projectMisses = 0
    if onScreen == false or onScreen == 0 or x < 0.0 or x > 1.0 or y < 0.0 or y > 1.0 then
        return false
    end
    return x, y
end
