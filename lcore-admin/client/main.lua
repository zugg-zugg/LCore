-- The staff panel window and the staff tools the server asks for. Ported from Dashing's
-- dashing_admin (client/main.lua), used with his permission.

local RPC, Push = LCoreClient.RPC, LCoreClient.Push
local Game = LCoreClient.AdminGame
local cfg = LCore.Config.Admin

local isOpen = false
local toggles = { noclip = false, invisible = false, godmode = false }

local Relay = {
    players = true, player = true, action = true, tickets = true, ticket = true, ticketSubmit = true,
    ticketEdit = true, ticketStaff = true, helpList = true, helpGet = true, helpSave = true, helpEdit = true,
    log = true, identity = true, items = true, giveItem = true, clearInventory = true,
}

local function await(name, args)
    local done, out = false, nil
    RPC.call('admin:' .. name, { args = args or {} }, function(r) done, out = true, r end)
    while not done do Wait(0) end
    if type(out) == 'table' and out.ok then return out.data end
    return { ok = false, msg = type(out) == 'table' and (out.message or out.error) or 'No answer from the server' }
end

local function tip(text, kind)
    TriggerEvent('lcore-ui:notify', 'tip', text, kind or 'info')
end

local function close()
    if not isOpen then return end
    isOpen = false
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'close' })
end

local function open(tab)
    if isOpen then return end
    local ctx = await('open')
    if type(ctx) ~= 'table' or ctx.ok == false then return tip('Staff panel unavailable', 'error') end
    ctx.toggles = toggles
    isOpen = true
    SendNUIMessage({ action = 'open', ctx = ctx, tab = tab })
    SetNuiFocus(true, true)
end

Push.on('admin:open', function(data)
    CreateThread(function() open(type(data) == 'table' and type(data.tab) == 'string' and data.tab or nil) end)
end)

RegisterCommand('lcore_staffpanel', function()
    CreateThread(function() if isOpen then close() else open() end end)
end, false)
RegisterKeyMapping('lcore_staffpanel', 'Staff panel', 'keyboard', cfg.panel.key)

Push.on('admin:refresh', function(data)
    if isOpen and type(data) == 'table' then SendNUIMessage({ action = 'refresh', kind = data.kind }) end
end)

RegisterNUICallback('close', function(_, cb)
    close()
    cb({ ok = true })
end)

RegisterNUICallback('call', function(data, cb)
    local name = type(data) == 'table' and data.name
    if not Relay[name] then return cb({ ok = false, msg = 'Unknown request' }) end
    local args = type(data.args) == 'table' and data.args or {}
    CreateThread(function()
        local result = await(name, { args[1], args[2], args[3], args[4] })
        if result == nil then return cb({ ok = false, msg = 'No answer from the server' }) end
        cb(result)
    end)
end)

local function selfTool(name, data)
    return await('self', { name, data or {} })
end

local function toggle(name, apply, data)
    local on = data.enabled ~= false
    local res = selfTool(name, { enabled = on })
    if type(res) ~= 'table' or not res.ok then return res or { ok = false, msg = 'No answer from the server' } end
    if not apply(on) then return { ok = false, msg = 'That didn\'t work in game. The F8 console has the error.' } end
    toggles[name] = on
    return { ok = true, data = toggles }
end

local Self = {}

Self.noclip = function(data) return toggle('noclip', Game.Noclip, data) end
Self.invisible = function(data) return toggle('invisible', function(on) return Game.Visible(not on) end, data) end
Self.godmode = function(data) return toggle('godmode', Game.Invincible, data) end

Self.selfheal = function()
    local res = selfTool('selfheal')
    if type(res) == 'table' and res.ok then Game.Heal() end
    return res
end

Self.selfrevive = function()
    local res = selfTool('selfrevive')
    if type(res) == 'table' and res.ok then Game.Revive() end
    return res
end

Self.tp_waypoint = function()
    local wp = Game.Waypoint()
    if not wp then return { ok = false, msg = 'Set a waypoint on the map first' } end
    local res = selfTool('tp_waypoint', { from = Game.Position() })
    if type(res) == 'table' and res.ok then Game.Teleport(wp) end
    return res
end

Self.tp_coords = function(data)
    local x, y, z = tonumber(data.x), tonumber(data.y), tonumber(data.z)
    local res = selfTool('tp_coords', { x = x, y = y, z = z, from = Game.Position() })
    if type(res) == 'table' and res.ok then Game.Teleport({ x = x, y = y, z = z }) end
    return res
end

Self.return_self = function()
    local res = selfTool('return_self')
    if type(res) == 'table' and res.ok and type(res.data) == 'table' then Game.Teleport(res.data) end
    return res
end

Self.copy_coords = function()
    local p = Game.Position()
    return { ok = true, data = ('vector4(%.2f, %.2f, %.2f, %.2f)'):format(p.x, p.y, p.z, p.h) }
end

RegisterNUICallback('self', function(data, cb)
    local fn = type(data) == 'table' and Self[data.action]
    if not fn then return cb({ ok = false, msg = 'Unknown action' }) end
    CreateThread(function()
        local res = fn(type(data.data) == 'table' and data.data or {})
        cb(type(res) == 'table' and res or { ok = false, msg = 'No answer from the server' })
    end)
end)

-- The server moves, freezes and heals players directly (no answer needed).
Push.on('admin:teleport', function(pos)
    if type(pos) ~= 'table' or not tonumber(pos.x) then return end
    CreateThread(function() Game.Teleport(pos) end)
end)

Push.on('admin:freeze', function(data) Game.Freeze(type(data) == 'table' and data.on == true) end)
Push.on('admin:revive', function() Game.Revive() end)
Push.on('admin:heal', function() Game.Heal() end)

Push.on('admin:spectate', function(data)
    if type(data) ~= 'table' then return end
    CreateThread(function()
        if data.stop then return Game.Spectate(nil) end
        if type(data.pos) == 'table' then Game.Spectate(tonumber(data.target), data.pos) end
    end)
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if toggles.noclip then Game.Noclip(false) end
    if toggles.invisible then Game.Visible(true) end
    if toggles.godmode then Game.Invincible(false) end
    if Game.IsSpectating() then Game.Spectate(nil) end
    if isOpen then SetNuiFocus(false, false) end
end)
