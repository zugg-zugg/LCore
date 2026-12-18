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
--   NEWER       SetGameMouseBlocked (VI:MP, after 0.3.4: the game reads no mouse while set).
--               Called only when it exists; older clients go without it.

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

-- Whether any page holds the NUI focus (documented IsNuiFocused). nil when unavailable.
function E.nuiFocused()
    if not E.has('IsNuiFocused') then return nil end
    local ok, v = pcall(IsNuiFocused)
    if not ok then return nil end
    return v == true or v == 1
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

-- Stops the game reading the mouse: no camera turning, clicks or wheel while the chat has
-- the cursor (VI:MP). Returns false when this VI:MP does not have it yet.
function E.blockMouse(on)
    if not E.has('SetGameMouseBlocked') then return false end
    return call('SetGameMouseBlocked', on == true) ~= false
end
