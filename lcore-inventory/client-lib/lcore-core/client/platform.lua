-- Copy of @lcore-core/client/platform.lua for the client (VI:MP sends clients only the files inside a resource).
-- Do not edit: change the original and run node tools/client-libs/sync.js.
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
local function place(pos)
    local ped = P.ped()
    if not ped then return false end
    call('RequestCollisionAtCoord', vector3(pos.x + 0.0, pos.y + 0.0, pos.z + 0.0))
    call('SetEntityCoords', ped, pos.x + 0.0, pos.y + 0.0, pos.z + 0.0, false, false, false, false)
    if pos.heading then call('SetEntityHeading', ped, pos.heading + 0.0) end
    return true
end

-- The game's own teleport, which streams the world in first (VI:MP's freeroam spawn uses it).
local function streamed(pos)
    if type(StartPlayerTeleport) ~= 'function' then return place(pos) end
    local ok = pcall(StartPlayerTeleport, call('PlayerId'), vector3(pos.x + 0.0, pos.y + 0.0, pos.z + 0.0),
        (pos.heading or P.heading() or 0.0) + 0.0, true, true, true, false, false, false)
    if not ok then return place(pos) end
    return true
end

-- The game's teleport fades the screen out; make sure it is never left black.
function P.screenIn()
    local out = call('IsScreenFadedOut')
    local going = call('IsScreenFadingOut')
    if out == true or out == 1 or going == true or going == 1 then call('DoScreenFadeIn', 500) end
end

local function teleportBusy()
    local busy = call('IsPlayerTeleportActive')
    return busy == true or busy == 1
end

local function arrived(pos)
    local x, y = P.coords()
    if not x then return false end
    local dx, dy = x - pos.x, y - pos.y
    return dx * dx + dy * dy <= 25.0
end

-- Moves the player; inside a thread it checks they arrived and retries, alternating with the
-- game's streamed teleport (a far jump can land before the world is there). Returns arrived.
function P.teleport(pos, quick)
    if type(pos) ~= 'table' or not pos.x then return false end
    local ok = place(pos)
    if quick or not coroutine.isyieldable() then return ok end
    Wait(500)
    for i = 1, 3 do
        if arrived(pos) then break end
        if i % 2 == 0 then streamed(pos) else place(pos) end
        Wait(1000)
        local waited = 0
        while teleportBusy() and waited < 3000 do
            Wait(250)
            waited = waited + 250
        end
    end
    P.screenIn()
    return arrived(pos)
end

-- Documented: SetPlayerModel(player, model) then poll GetPlayerModelChangeState()
-- (0 idle, 1 running, 2 done, -1 failed). Must run inside a thread.
local function modelKey(m)
    if math.type(m) == 'integer' then return ('0x%016X'):format(m) end
    if type(m) == 'string' then
        local hex = m:match('^0[xX](%x+)$')
        if hex then return ('0x%016X'):format(math.tointeger(tonumber(hex, 16)) or 0) end
    end
    return tostring(m)
end

-- Already this model: nothing to do (VI:MP ignores a change to the same model, and the
-- change state then never reports done).
function P.setModel(model)
    if model == nil then return true end
    local ped = P.ped()
    local current = ped and call('GetEntityModel', ped)
    if current and current ~= 0 and modelKey(current) == modelKey(model) then return true end
    local started = call('SetPlayerModel', call('PlayerId'), model)
    if not started then return false end
    local deadline = GetGameTimer() + 10000
    local idleSince = nil
    while GetGameTimer() < deadline do
        local state = call('GetPlayerModelChangeState')
        if state == 2 then return true end
        if state == -1 or state == nil then return false end
        if state == 0 then
            idleSince = idleSince or GetGameTimer()
            if GetGameTimer() - idleSince > 1500 then
                local now = P.ped() and call('GetEntityModel', P.ped())
                return now ~= nil and modelKey(now) == modelKey(model)
            end
        else
            idleSince = nil
        end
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
