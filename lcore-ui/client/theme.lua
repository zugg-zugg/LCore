-- One light/dark switch for every LCore page, kept on the player's machine.
-- Based on Dashing's dashing_utils (client/theme.lua), used with his permission.
--
-- exports['lcore-ui']:getTheme() / setTheme('light'|'dark') / toggleTheme()
-- A change is broadcast as the local event 'lcore-ui:themeChanged' (mode); pages in other
-- resources hear it through '@lcore-ui/client/bridge.lua'.

local KEY = 'lcore:ui:theme'
local modes = { light = true, dark = true }

local current = GetResourceKvpString and GetResourceKvpString(KEY) or nil
if not modes[current] then current = LCoreUI.Config.theme.default end

-- Pages that loaded the kit, for /diag: [resource] = { css, kit, at }.
local pages = {}
LCoreUI.kitPages = pages

local function getTheme(info)
    if type(info) == 'table' then
        local res = GetInvokingResource() or GetCurrentResourceName()
        pages[res] = { css = info.css == true, kit = info.kit, at = GetGameTimer() }
    end
    return current
end
LCoreUI.getTheme = getTheme

local function setTheme(mode)
    if not modes[mode] then return false end
    current = mode
    SetResourceKvp(KEY, mode)
    SendNUIMessage({ lcoreTheme = mode })
    TriggerEvent('lcore-ui:themeChanged', mode)
    return true
end

local function toggleTheme()
    setTheme(current == 'dark' and 'light' or 'dark')
    return current
end

exports('getTheme', getTheme)
exports('setTheme', setTheme)
exports('toggleTheme', toggleTheme)
exports('getKitPages', function() return pages end)

-- This resource's own page (the HUD).
RegisterNUICallback('lcoreTheme', function(data, cb)
    pages[GetCurrentResourceName()] = { css = type(data) == 'table' and data.css == true, kit = type(data) == 'table' and data.kit or nil, at = GetGameTimer() }
    cb({ theme = current })
end)

AddEventHandler('onResourceStop', function(res)
    pages[res] = nil
end)

-- /theme [light|dark] (a server command in lcore-core, since typed commands go to the server).
RegisterNetEvent('lcore-ui:theme', function(mode)
    if mode == 'toggle' then toggleTheme() else setTheme(mode) end
    LCoreUI.tip(('Interface: %s mode'):format(current), 'info')
end)
