-- Bridges: client <-> server (RPC + pushes) and client <-> web page (NUI messages/callbacks).

LCoreClient = LCoreClient or {}

-- Also sends the line to the server window and its log file (F8 can't be copied from).
function LCoreClient.Platform.trace(msg)
    LCoreClient.Platform.log(msg)
    pcall(TriggerServerEvent, 'lcore-core:trace', tostring(msg):sub(1, 300))
end
local RPC, Push, UI = {}, {}, {}
LCoreClient.RPC, LCoreClient.Push, LCoreClient.UI = RPC, Push, UI

local TIMEOUT_MS = 20000
local pending = {}
local nextId = 0

-- RPC ---------------------------------------------------------------------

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

-- Questions from the server (LCore.RPC.ask). Every LCore resource hears each question; only
-- the one that registered the name answers. fn(payload) returns data or an ok/err result
-- and may Wait().
local answers = {}

function RPC.answer(name, fn)
    answers[name] = fn
end

RegisterNetEvent('lcore-core:ask', function(id, name, payload)
    local fn = answers[name]
    if not fn then return end
    CreateThread(function()
        local ok, res = pcall(fn, payload)
        if not ok then
            LCoreClient.reportError('answer ' .. tostring(name), res)
            res = { ok = false, error = 'client_error', message = 'The client failed to answer.' }
        elseif type(res) ~= 'table' or type(res.ok) ~= 'boolean' then
            res = { ok = true, data = res }
        end
        TriggerServerEvent('lcore-core:answer', id, res)
    end)
end)

-- Client script errors go to the server's lcore_core_logs (a few per minute at most).
local sentErrors, errorMinute = 0, 0
function LCoreClient.reportError(where, err)
    local now = GetGameTimer()
    if now - errorMinute > 60000 then errorMinute, sentErrors = now, 0 end
    if sentErrors >= 5 then return end
    sentErrors = sentErrors + 1
    TriggerServerEvent('lcore-core:clientError', LCore.resource, tostring(where):sub(1, 120), tostring(err):sub(1, 1500))
end

-- Pushes ------------------------------------------------------------------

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

-- Web page ----------------------------------------------------------------

UI.focused = false

function UI.send(kind, payload)
    SendNUIMessage({ type = kind, payload = payload })
end

function UI.focus(on)
    UI.focused = on == true
    SetNuiFocus(UI.focused, UI.focused)
end

-- The page talks to the server through one generic callback. The server validates every
-- request, so the client does not need its own allow-list.
RegisterNUICallback('rpc', function(data, cb)
    if type(data) ~= 'table' or type(data.name) ~= 'string' then
        cb({ ok = false, error = 'bad_request', message = 'Bad request.' })
        return
    end
    RPC.call(data.name, data.payload, function(result) cb(result) end)
end)

RegisterNUICallback('uiLog', function(data, cb)
    if type(data) == 'table' and type(data.text) == 'string' then LCoreClient.Platform.trace('page: ' .. data.text:sub(1, 200)) end
    cb({ ok = true })
end)

RegisterNUICallback('close', function(_, cb)
    if LCoreClient.onPanelClosed then LCoreClient.onPanelClosed() end
    cb({ ok = true })
end)

RegisterNUICallback('settings', function(data, cb)
    if LCoreClient.saveSettings then LCoreClient.saveSettings(data) end
    cb({ ok = true })
end)

RegisterNUICallback('rememberUsername', function(data, cb)
    if LCoreClient.rememberUsername then LCoreClient.rememberUsername(data) end
    cb({ ok = true })
end)

RegisterNUICallback('ready', function(_, cb)
    if LCoreClient.onUiReady then LCoreClient.onUiReady() end
    cb({ ok = true })
end)
