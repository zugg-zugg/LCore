-- Client engine adapter: the ONLY client file that calls VI:MP natives directly.
-- Each call is looked up by name and protected, so a missing native logs one warning and
-- the feature that needs it switches off instead of breaking the chat.
--
-- Against VI:MP 0.3.4's CLIENT-API.md:
--   documented  SendNUIMessage, RegisterNUICallback, SetNuiFocus, TriggerServerEvent,
--               RegisterNetEvent, AddEventHandler, TriggerEvent, RegisterRawKeymap,
--               RegisterKeyMapping, RegisterCommand, GetResourceKvpString, SetResourceKvp,
--               DeleteResourceKvp, PlayerPedId, GetEntityCoords, GetVehiclePedIsIn,
--               GetGameTimer, CreateThread, Wait, json
--   VERIFY      NetworkIsSessionStarted (FiveM name; treated as started when missing)
--   VERIFY      SetGameKeyboardBlocked (VI:MP; documented in the docs' input section, but not
--               in the scripting-layer list of docs/natives-named.json)
--   VERIFY      Citizen.InvokeNative with GTA VI's DISABLE_CONTROL_ACTION
--               (0xF863094301664992, "verified" in natives-named.json). VI:MP only allows
--               native ids on its allow-list and raises a Lua error for others; that error
--               switches the feature off. Control names are hashed with GetHashKey, as in
--               the docs' example GetHashKey('INPUT_ENTER'); the names themselves are VERIFY.

RPChatClient = RPChatClient or {}
RPChatClient.Engine = {}
local E = RPChatClient.Engine

local warned = {}

function E.log(msg)
    msg = '[lcore-rpchat] ' .. tostring(msg)
    if Citizen and type(Citizen.Trace) == 'function' then
        Citizen.Trace(msg .. '\n')
    elseif type(print) == 'function' then
        print(msg)
    end
end

local function call(name, ...)
    local f = _G[name]
    if type(f) ~= 'function' and not (type(f) == 'table' and getmetatable(f) and getmetatable(f).__call) then
        if not warned[name] then
            warned[name] = true
            E.log('native unavailable: ' .. name)
        end
        return nil
    end
    local ok, a, b, c = pcall(f, ...)
    if not ok then
        if not warned[name] then
            warned[name] = true
            E.log(('native %s failed: %s'):format(name, tostring(a)))
        end
        return nil
    end
    return a, b, c
end
E.call = call

function E.has(name)
    return type(_G[name]) == 'function'
end

function E.timeMs() return GetGameTimer() end
function E.thread(f) CreateThread(f) end
function E.wait(ms) Wait(ms) end

-- NUI ------------------------------------------------------------------------------

function E.nui(kind, payload)
    call('SendNUIMessage', { type = kind, payload = payload })
end

function E.focus(on)
    call('SetNuiFocus', on == true, on == true)
end

function E.onNui(name, fn)
    RegisterNUICallback(name, function(data, cb)
        local ok, res = pcall(fn, type(data) == 'table' and data or {})
        if not ok then
            E.log(('nui %s failed: %s'):format(name, tostring(res)))
            res = { ok = false }
        end
        cb(res or { ok = true })
    end)
end

-- Network -------------------------------------------------------------------------

function E.toServer(event, ...)
    TriggerServerEvent(event, ...)
end

function E.onNet(event, fn)
    RegisterNetEvent(event, fn)
end

function E.on(event, fn)
    AddEventHandler(event, fn)
end

function E.emitLocal(event, ...)
    call('TriggerEvent', event, ...)
end

-- Storage (client KVP, kept in vimp-kvp-<resource>.txt on the player's machine) -------

function E.kvpGet(key)
    local v = call('GetResourceKvpString', key)
    if type(v) == 'string' and v ~= '' then return v end
    return nil
end

function E.kvpSet(key, value)
    call('SetResourceKvp', key, value)
end

function E.kvpDelete(key)
    call('DeleteResourceKvp', key)
end

-- Keys ------------------------------------------------------------------------------

-- Raw key by Windows virtual-key code: preferred, because it can be re-bound at runtime.
function E.rawKeymap(name, onDown, onUp, vk)
    if not E.has('RegisterRawKeymap') then return false end
    return call('RegisterRawKeymap', name, onDown, onUp or function() end, vk) ~= false
end

-- Fallback: a command bound with RegisterKeyMapping (key name such as 'T').
function E.keyMapping(command, description, keyName, fn)
    RegisterCommand(command, fn, false)
    call('RegisterKeyMapping', command, description, 'keyboard', keyName)
end

-- Game state ----------------------------------------------------------------------------

function E.sessionStarted()
    if not E.has('NetworkIsSessionStarted') then return true end
    local ok, res = pcall(NetworkIsSessionStarted)
    return not ok or res == true or res == 1
end

function E.inVehicle()
    local ped = call('PlayerPedId')
    if not ped then return false end
    local veh = call('GetVehiclePedIsIn', ped, false)
    return veh ~= nil and veh ~= 0
end

function E.coords()
    local ped = call('PlayerPedId')
    if not ped then return nil end
    local v = call('GetEntityCoords', ped, true, false)
    if v == nil then return nil end
    local ok, x, y, z = pcall(function() return v.x, v.y, v.z end)
    if not ok or type(x) ~= 'number' then return nil end
    return x, y, z
end

-- Game input while the chat has focus ---------------------------------------------------

-- Stops the game reading the keyboard (VI:MP). Returns false when unavailable.
function E.blockKeyboard(on)
    if not E.has('SetGameKeyboardBlocked') then return false end
    return call('SetGameKeyboardBlocked', on == true) ~= false
end

local DISABLE_CONTROL_ACTION = 0xF863094301664992
local controlsBroken = false

-- Hashes control names once. Numbers are taken as hashes already.
function E.controlHashes(names)
    local out = {}
    if type(names) ~= 'table' then return out end
    for _, n in ipairs(names) do
        if type(n) == 'number' then
            out[#out + 1] = math.tointeger(n)
        elseif type(n) == 'string' and E.has('GetHashKey') then
            local ok, h = pcall(GetHashKey, n)
            if ok and math.tointeger(h) then out[#out + 1] = h end
        end
    end
    return out
end

-- Disables the given controls for this frame. Returns false (and stays off) if VI:MP
-- refuses the native, so the per-frame loop can stop.
function E.disableControls(hashes)
    if controlsBroken then return false end
    if not (Citizen and type(Citizen.InvokeNative) == 'function') then
        controlsBroken = true
        E.log('Citizen.InvokeNative unavailable: the game camera keeps moving while the chat is open')
        return false
    end
    for _, h in ipairs(hashes) do
        local ok, err = pcall(Citizen.InvokeNative, DISABLE_CONTROL_ACTION, 0, h, true)
        if not ok then
            controlsBroken = true
            E.log('cannot disable game controls (' .. tostring(err) .. '): the camera keeps moving while the chat is open')
            return false
        end
    end
    return true
end
