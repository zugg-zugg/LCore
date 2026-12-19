-- Progress bar for timed actions (LCore.Actions in lcore-core). Based on Dashing's
-- dashing_utils (client/actions.lua), used with his permission. The server decides when an
-- action ends; this only draws it, sends the cancel keys and holds back the game actions those
-- keys also trigger.

local cfg = LCoreUI.Config.actions
local Game = LCoreUI.Game
local current = nil
local blockUntil = 0
local blocking = false

local function holdKeys()
    if blocking then return end
    blocking = true
    CreateThread(function()
        while current or GetGameTimer() < blockUntil do
            if cfg.blockPause then
                pcall(DisableControlAction, 0, 200, true)
                pcall(DisableControlAction, 0, 199, true)
            end
            if cfg.blockWhileBusy and #cfg.blockWhileBusy > 0 then Game.DisableControls(cfg.blockWhileBusy) end
            Wait(0)
        end
        blocking = false
    end)
end

RegisterNetEvent('lcore-ui:action:start', function(id, label, duration, canCancel)
    current = { id = id, canCancel = canCancel == true }
    holdKeys()
    SendNUIMessage({ action = 'actionStart', id = id, label = tostring(label or ''), duration = tonumber(duration) or 0, canCancel = canCancel == true })
end)

RegisterNetEvent('lcore-ui:action:stop', function(id, done)
    if current and current.id == id then
        current = nil
        blockUntil = GetGameTimer() + (cfg.blockAfterMs or 0)
    end
    SendNUIMessage({ action = 'actionStop', id = id, done = done == true })
end)

local function cancel()
    if current and current.canCancel then
        blockUntil = GetGameTimer() + (cfg.blockAfterMs or 0)
        TriggerServerEvent('lcore-core:action:cancel', current.id)
    end
end

local labels = { BACK = 'Backspace', ESCAPE = 'Esc' }
local shown = {}
for i, key in ipairs(cfg.cancelKeys or {}) do
    local name = i == 1 and 'lcore_cancel' or ('lcore_cancel_' .. i)
    RegisterCommand('+' .. name, cancel, false)
    RegisterCommand('-' .. name, function() end, false)
    RegisterKeyMapping('+' .. name, i == 1 and 'Stop what you are doing' or ('Stop what you are doing (%d)'):format(i), 'keyboard', key)
    shown[#shown + 1] = labels[key] or key
end
if #shown > 0 then SendNUIMessage({ action = 'keys', cancel = table.concat(shown, ' / ') }) end

exports('isBusy', function() return current ~= nil end)
