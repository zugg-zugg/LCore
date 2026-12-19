-- The inventory window (web/) and its key. Based on Dashing's dashing_inventory
-- (client/main.lua), used with his permission. The page sends what was dragged where; the
-- server checks it and answers with the new view.

local RPC, Push = LCoreClient.RPC, LCoreClient.Push
local cfg = LCore.Config.Inventory

local open = false

local function layout()
    local s = GetResourceKvpString('layout')
    if not s or s == '' then return nil end
    local good, v = pcall(json.decode, s)
    return good and v or nil
end

local function show(view, action)
    view.action = action
    if action == 'open' then view.layout = layout() end
    SendNUIMessage(view)
end

local function close(tellServer)
    if not open then return end
    open = false
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'close' })
    if tellServer ~= false then RPC.call('inventory:close', {}) end
end

function OpenInventory(tab)
    if open then return end
    RPC.call('inventory:open', { tab = tab }, function(res)
        if not res.ok or type(res.data) ~= 'table' or open then return end
        open = true
        show(res.data, 'open')
        SetNuiFocus(true, true)
    end)
end

-- VI:MP runs client commands from key bindings only; /inventory is the server's command.
RegisterCommand('lcore_inventory', function()
    if open then return close() end
    OpenInventory()
end, false)
RegisterKeyMapping('lcore_inventory', 'Open inventory', 'keyboard', cfg.key or 'I')

for i = 1, math.min(cfg.hotbar, #cfg.hotbarKeys) do
    local name = 'lcore_invslot' .. i
    RegisterCommand(name, function()
        if open then return end
        RPC.call('inventory:hotbar', { slot = i })
    end, false)
    RegisterKeyMapping(name, ('Inventory slot %d'):format(i), 'keyboard', cfg.hotbarKeys[i])
end

Push.on('inventory:openRequest', function(data) OpenInventory(type(data) == 'table' and data.tab or nil) end)
Push.on('inventory:view', function(view) if open and type(view) == 'table' then show(view, 'update') end end)
Push.on('inventory:close', function() close(false) end)
Push.on('character:switching', function() close(false) end)

local relay = { invMove = 'move', invDrop = 'drop', invSplit = 'split', invUse = 'use', invGive = 'give', invTab = 'tab' }

for cb, action in pairs(relay) do
    RegisterNUICallback(cb, function(data, reply)
        local p = type(data) == 'table' and data or {}
        p.action = action
        RPC.call('inventory:action', p, function(res)
            if res.ok and open and type(res.data) == 'table' then show(res.data, 'update') end
        end)
        reply({ ok = true })
    end)
end

RegisterNUICallback('invClose', function(_, reply)
    close()
    reply({ ok = true })
end)

RegisterNUICallback('invLayout', function(data, reply)
    SetResourceKvp('layout', json.encode(data or {}))
    reply({ ok = true })
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and open then SetNuiFocus(false, false) end
end)
