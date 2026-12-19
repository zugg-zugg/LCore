-- Developer commands, client side (see server/tools.lua). Based on Dashing's dashing_utils
-- (client/coords.lua, client/diag.lua, the interaction demo), used with his permission.

local P, RPC, Push = LCoreClient.Platform, LCoreClient.RPC, LCoreClient.Push
local U = LCore.Util

local ui = exports['lcore-ui']

-- /coords: the server asks, this answers with the position and copies the text.
Push.on('devtools:coords', function(data)
    local x, y, z = P.coords()
    if not x then return end
    local h = P.heading() or 0.0
    local fmt = type(data) == 'table' and U.isCoordFormat(data.fmt) and data.fmt or 'v4'
    pcall(function() ui:copyText(U.formatCoords(fmt, x, y, z, h, 2)) end)
    RPC.call('devtools:coords', { x = x + 0.0, y = y + 0.0, z = z + 0.0, heading = h + 0.0 })
end)

-- /interactdemo: two points next to the player; the server checks the permission on use.
local demoIds = nil
local demoExtra = false

local function removeDemo()
    for _, id in ipairs(demoIds or {}) do pcall(function() ui:removePoint(id) end) end
    demoIds = nil
end

Push.on('devtools:interactDemo', function(data)
    removeDemo()
    if not (type(data) == 'table' and data.on) then return end
    local x, y, z = P.coords()
    if not x then return end
    demoIds = {
        ui:addPoint({
            id = 'lcore_devtools_demo_a',
            label = 'Demo point A',
            coords = { x = x, y = y, z = z },
            options = {
                { label = 'Say hello', serverEvent = 'lcore-devtools:demoPicked', args = 'Say hello' },
                { label = 'Toggle the extra option', onSelect = function() demoExtra = not demoExtra end },
                { label = 'Extra option', serverEvent = 'lcore-devtools:demoPicked', args = 'Extra option',
                    canInteract = function() return demoExtra end },
            },
        }),
        ui:addPoint({
            id = 'lcore_devtools_demo_b',
            label = 'Demo point B',
            coords = { x = x + 1.0, y = y, z = z },
            options = { { label = 'Check point B', serverEvent = 'lcore-devtools:demoPicked', args = 'Check point B' } },
        }),
    }
end)

-- /diag client section: natives the LCore resources rely on, the theme and pages with the kit.
local checks = { 'GiveWeaponToPed', 'SetCurrentPedWeapon', 'HidePedWeapons', 'GetPedAmmoByType', 'SetPlayerOutfit',
    'SetPlayerModel', 'CreateObject', 'GetScreenCoordFromWorldCoord', 'UiPromptRegisterBegin', 'SetResourceKvp',
    'SetPedBodyShape', 'DrawVimpText', 'TakeVimpScreenshot', 'StartPlayerTeleport', 'SetPlayerHealthRechargeMultiplier',
    'GetGamepadButtons', 'IsControlJustPressed', 'RegisterKeyMapping' }

RPC.answer('devtools:diag', function()
    local missing = {}
    for _, name in ipairs(checks) do
        if type(_G[name]) ~= 'function' then missing[#missing + 1] = name end
    end
    local x, y, z = P.coords()
    local okT, theme = pcall(function() return ui:getTheme() end)
    local okP, pages = pcall(function() return ui:getKitPages() end)
    return {
        coords = x and { x = x + 0.0, y = y + 0.0, z = z + 0.0 } or nil,
        theme = okT and theme or 'lcore-ui not running',
        pages = okP and pages or {},
        missing = missing,
    }
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then removeDemo() end
end)
