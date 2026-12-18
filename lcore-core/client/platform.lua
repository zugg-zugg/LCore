-- Client-side wrappers around game natives. Each call is looked up by name and run
-- protected: a missing or renamed native logs one warning instead of breaking the flow,
-- and the fix is a one-line change here. No io/require/FFI (blocked by the client sandbox).

LCoreClient = LCoreClient or {}
LCoreClient.Platform = {}
local P = LCoreClient.Platform

local warned = {}

function P.log(msg)
    msg = '[' .. ((LCore and LCore.resource) or 'lcore') .. '] ' .. tostring(msg)
    if Citizen and type(Citizen.Trace) == 'function' then
        Citizen.Trace(msg .. '\n')
    elseif type(print) == 'function' then
        print(msg)
    end
end

local function call(name, ...)
    local fn = _G[name]
    if type(fn) ~= 'function' then
        if not warned[name] then
            warned[name] = true
            P.log('native unavailable: ' .. name)
        end
        return nil
    end
    local ok, a, b, c = pcall(fn, ...)
    if not ok then
        if not warned[name] then
            warned[name] = true
            P.log(('native %s failed: %s'):format(name, tostring(a)))
        end
        return nil
    end
    return a, b, c
end
P.call = call

function P.ped()
    return call('PlayerPedId')
end

-- Returns x, y, z (metres) or nil. Documented: GetEntityCoords(ped, true, false) -> vector3.
function P.coords()
    local ped = P.ped()
    if not ped then return nil end
    local v = call('GetEntityCoords', ped, true, false)
    if v == nil then return nil end
    local ok, x, y, z = pcall(function() return v.x, v.y, v.z end)
    if not ok or type(x) ~= 'number' then return nil end
    return x, y, z
end

-- VERIFY: GetEntityHeading (FiveM name; not listed in the VI:MP client docs).
function P.heading()
    local ped = P.ped()
    return ped and call('GetEntityHeading', ped) or 0.0
end

-- VERIFY: FreezeEntityPosition / SetEntityVisible / SetEntityInvincible (FiveM names).
function P.freeze(on)
    local ped = P.ped()
    if ped then call('FreezeEntityPosition', ped, on) end
end

function P.visible(on)
    local ped = P.ped()
    if ped then call('SetEntityVisible', ped, on, false) end
end

function P.invincible(on)
    local ped = P.ped()
    if ped then call('SetEntityInvincible', ped, on) end
end

-- VERIFY: SetEntityCoords(entity, x, y, z, xAxis, yAxis, zAxis, clearArea) / SetEntityHeading.
function P.teleport(pos)
    local ped = P.ped()
    if not ped or type(pos) ~= 'table' then return end
    call('SetEntityCoords', ped, pos.x + 0.0, pos.y + 0.0, pos.z + 0.0, false, false, false, false)
    if pos.heading then call('SetEntityHeading', ped, pos.heading + 0.0) end
end

-- Documented: SetPlayerModel(player, model) then poll GetPlayerModelChangeState()
-- (0 idle, 1 running, 2 done, -1 failed). Must run inside a thread.
function P.setModel(model)
    if model == nil then return true end
    local started = call('SetPlayerModel', call('PlayerId'), model)
    if not started then return false end
    local deadline = GetGameTimer() + 10000
    while GetGameTimer() < deadline do
        local state = call('GetPlayerModelChangeState')
        if state == 2 then return true end
        if state == -1 or state == nil then return false end
        Wait(50)
    end
    return false
end

-- Text-only server: keep the local voice pipeline off even if a voice resource exists.
function P.disableVoice()
    call('MumbleSetActive', false)
    call('NetworkSetVoiceActive', false)
end

function P.sessionStarted()
    if type(NetworkIsSessionStarted) ~= 'function' then return true end
    local ok, res = pcall(NetworkIsSessionStarted)
    return not ok or res == true or res == 1
end

-- VERIFY: client KVP (GetResourceKvpString / SetResourceKvp) - documented as client KVP
-- storage but the exact client function names are not listed.
function P.kvpGet(key)
    local v = call('GetResourceKvpString', key)
    if type(v) == 'string' and v ~= '' then return v end
    return nil
end

function P.kvpSet(key, value)
    call('SetResourceKvp', key, value)
end
