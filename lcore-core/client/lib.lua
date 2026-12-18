-- LCore client bridge for feature resources. Included from their fxmanifest as
-- '@lcore-core/client/lib.lua' after '@lcore-core/client/platform.lua'. lcore-core lists it
-- so clients receive it, but skips it.
--
-- Gives a module's client scripts LCoreClient.RPC and LCoreClient.Push of their own (on
-- lcore-core's channels) and LCoreClient.UI, which draws through lcore-core's page.

if LCore.isCore then return end

LCoreClient = LCoreClient or {}
local RPC, Push, UI = {}, {}, {}
LCoreClient.RPC, LCoreClient.Push, LCoreClient.UI = RPC, Push, UI

local TIMEOUT_MS = 20000
local pending = {}

-- Every resource listens to the same result event, so request ids start from a number of
-- this resource's own (lcore-core counts from 1) and answers for others are ignored.
local nextId = 0
do
    local h = 5381
    for i = 1, #LCore.resource do h = (h * 33 + LCore.resource:byte(i)) % 1000003 end
    nextId = (h + 1) * 1000000000
end

function RPC.call(name, payload, cb)
    nextId = nextId + 1
    local id = nextId
    pending[id] = { cb = cb, deadline = GetGameTimer() + TIMEOUT_MS }
    TriggerServerEvent('lcore-core:rpc', name, id, payload or {})
    return id
end

RegisterNetEvent('lcore-core:rpc:result', function(id, result)
    local p = pending[id]
    if not p then return end
    pending[id] = nil
    if p.cb then
        local ok, e = pcall(p.cb, type(result) == 'table' and result or { ok = false, error = 'bad_response' })
        if not ok then LCoreClient.Platform.log('rpc callback error: ' .. tostring(e)) end
    end
end)

CreateThread(function()
    while true do
        Wait(1000)
        local now = GetGameTimer()
        for id, p in pairs(pending) do
            if now > p.deadline then
                pending[id] = nil
                if p.cb then pcall(p.cb, { ok = false, error = 'timeout', message = 'The server did not respond.' }) end
            end
        end
    end
end)

local handlers = {}

function Push.on(event, fn)
    handlers[event] = handlers[event] or {}
    table.insert(handlers[event], fn)
end

RegisterNetEvent('lcore-core:push', function(event, payload)
    for _, fn in ipairs(handlers[event] or {}) do
        local ok, e = pcall(fn, payload)
        if not ok then LCoreClient.Platform.log(('push %s handler error: %s'):format(tostring(event), tostring(e))) end
    end
end)

local core = exports['lcore-core']

function UI.send(kind, payload) core:uiSend(kind, payload) end
function UI.focus(on) core:uiFocus(on) end
function UI.onNui(name, fn) return core:onNui(name, fn) end
function UI.openPanel(name, data) core:openPanel(name, data) end
