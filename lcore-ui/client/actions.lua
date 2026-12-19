-- Progress bar for timed actions (LCore.Actions in lcore-core). Based on Dashing's
-- dashing_utils (client/actions.lua), used with his permission. The server decides when an
-- action ends; this only draws it and sends the cancel key.

local cfg = LCoreUI.Config.actions
local current = nil

RegisterNetEvent('lcore-ui:action:start', function(id, label, duration, canCancel)
    current = { id = id, canCancel = canCancel == true }
    SendNUIMessage({ action = 'actionStart', id = id, label = tostring(label or ''), duration = tonumber(duration) or 0, canCancel = canCancel == true })
end)

RegisterNetEvent('lcore-ui:action:stop', function(id, done)
    if current and current.id == id then current = nil end
    SendNUIMessage({ action = 'actionStop', id = id, done = done == true })
end)

RegisterCommand('+lcore_cancel', function()
    if current and current.canCancel then TriggerServerEvent('lcore-core:action:cancel', current.id) end
end, false)
RegisterCommand('-lcore_cancel', function() end, false)
if cfg.cancelKey then
    RegisterKeyMapping('+lcore_cancel', 'Stop what you are doing', 'keyboard', cfg.cancelKey)
    SendNUIMessage({ action = 'keys', cancel = cfg.cancelKey })
end

exports('isBusy', function() return current ~= nil end)
