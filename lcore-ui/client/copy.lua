-- Copies text to the clipboard from the HUD page (used by /coords in lcore-devtools). When
-- the browser refuses the clipboard, a box opens with the text selected for Ctrl+C.
-- Based on Dashing's dashing_utils (client/coords.lua), used with his permission.
--
--   exports['lcore-ui']:copyText(text)

local cfg = LCoreUI.Config.copy

exports('copyText', function(text)
    SendNUIMessage({ action = 'copy', text = tostring(text or ''):sub(1, 500) })
end)

RegisterNUICallback('copyResult', function(data, cb)
    cb({})
    if data and data.ok then return end
    if cfg.focusFallback and not IsNuiFocused() then
        SetNuiFocus(true, true)
        SendNUIMessage({ action = 'copyManual', text = data and data.text or '' })
    end
end)

RegisterNUICallback('copyClosed', function(_, cb)
    cb({})
    SetNuiFocus(false, false)
end)
