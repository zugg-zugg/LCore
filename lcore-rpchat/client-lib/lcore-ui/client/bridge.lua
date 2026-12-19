-- Copy of @lcore-ui/client/bridge.lua for the client (VI:MP sends clients only the files inside a resource).
-- Do not edit: change the original and run node tools/client-libs/sync.js.
-- Theme bridge for a resource whose page loads the LCore kit (nui://lcore-ui/kit/lcore.js).
-- Add '@lcore-ui/client/bridge.lua' to that resource's client_scripts. It answers the page's
-- 'lcoreTheme' request with the player's theme and passes later changes to the page.

if GetCurrentResourceName() == 'lcore-ui' then return end

RegisterNUICallback('lcoreTheme', function(data, cb)
    local ok, mode = pcall(function() return exports['lcore-ui']:getTheme(data) end)
    cb({ theme = ok and mode or 'dark' })
end)

AddEventHandler('lcore-ui:themeChanged', function(mode)
    SendNUIMessage({ lcoreTheme = mode })
end)
