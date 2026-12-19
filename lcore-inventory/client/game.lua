-- Game calls for the inventory: props for ground piles and the weapon natives. Based on
-- Dashing's dashing_inventory (client/game.lua), used with his permission. Each native is
-- looked up by name and called protected (FiveM names; VERIFY in VI:MP), so a missing one
-- shows in /weaponprobe instead of breaking the script.

Game = {}

local UNARMED = 0xA2719263
local DISABLE_CONTROL = 0xF863094301664992

local function ped() return PlayerPedId() end

local function call(name, ...)
    local f = _G[name]
    if type(f) ~= 'function' then return false, 'missing' end
    return pcall(f, ...)
end

local function int(v)
    v = math.tointeger(tonumber(v))
    return v and (v & 0xFFFFFFFF) or nil
end

function Game.coords()
    local c = GetEntityCoords(ped(), true, false)
    return { x = c.x + 0.0, y = c.y + 0.0, z = c.z + 0.0 }
end

function Game.distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function Game.canSpawnProps() return type(CreateObject) == 'function' end

function Game.spawnProp(model, p)
    if not Game.canSpawnProps() then return nil end
    local good, obj = pcall(CreateObject, model, p.x, p.y, p.z, false, false, false)
    if not good or not obj or obj == 0 then return nil end
    call('PlaceObjectOnGroundProperly', obj, false, false)
    call('FreezeEntityPosition', obj, true)
    return obj
end

function Game.removeProp(obj)
    if obj then call('DeleteEntity', obj) end
end

function Game.hasWeapon(hash)
    local good, r = call('HasPedGotWeapon', ped(), hash, 0, false)
    if not good then return nil end
    return r == true or r == 1
end

function Game.held()
    local good, r = call('GetPedCurrentHeldWeapon', ped())
    return good and int(r) or nil
end

function Game.ammoType(spec)
    local good, t = call('GetPedAmmoTypeFromWeapon', ped(), LCore.joaat(spec))
    if not good or not t or t == 0 then return nil end
    return t
end

function Game.readAmmo(spec)
    local t = Game.ammoType(spec)
    if not t then return nil end
    local good, n = call('GetPedAmmoByType', ped(), t)
    return good and math.tointeger(tonumber(n)) or nil
end

function Game.setAmmo(spec, n)
    local t = Game.ammoType(spec)
    if not t then return false end
    return (call('SetPedAmmoByType', ped(), t, math.max(0, math.floor(n)), 0))
end

function Game.draw(spec)
    return (call('SetCurrentPedWeapon', ped(), LCore.joaat(spec), true, 0, false, false, 0))
end

function Game.putAway()
    call('SetCurrentPedWeapon', ped(), UNARMED, true, 0, false, false, 0)
    call('HidePedWeapons', ped(), 2, true)
end

function Game.giveWeapon(spec, ammo, timeout)
    if type(GiveWeaponToPed) ~= 'function' then return false, 'GiveWeaponToPed missing' end
    local good, given, why = pcall(GiveWeaponToPed, ped(), spec, ammo or 0)
    if not good then return false, tostring(given) end
    if given == false then return false, why or 'refused' end
    local hash = LCore.joaat(spec)
    local deadline = GetGameTimer() + (timeout or 3000)
    while Game.hasWeapon(hash) == false and GetGameTimer() < deadline do Wait(100) end
    if ammo and ammo > 0 then Game.setAmmo(spec, ammo) end
    Game.draw(spec)
    return true
end

function Game.removeWeapon(spec, gun)
    local hash = LCore.joaat(spec)
    call('RemoveWeaponFromPed', ped(), hash, true, 0)
    if gun then
        Game.setAmmo(spec, 0)
        call('RemoveAllPedAmmo', ped())
    end
    Game.putAway()
    return Game.hasWeapon(hash) == false and 'removed' or 'emptied and put away'
end

function Game.blockControls(list)
    if not (Citizen and Citizen.InvokeNative) then return end
    for i = 1, #list do pcall(Citizen.InvokeNative, DISABLE_CONTROL, 0, GetHashKey(list[i]), true) end
end

local probeNames = {
    'GiveWeaponToPed', 'RemoveWeaponFromPed', 'RemoveAllPedWeapons', 'RemoveAllPedAmmo', 'HidePedWeapons',
    'SetCurrentPedWeapon', 'GetPedCurrentHeldWeapon', 'HasPedGotWeapon', 'GetPedAmmoTypeFromWeapon',
    'GetPedAmmoByType', 'SetPedAmmoByType',
}

function Game.probe(mode, spec)
    local out, yes, no = {}, {}, {}
    for _, n in ipairs(probeNames) do
        if type(_G[n]) == 'function' then yes[#yes + 1] = n else no[#no + 1] = n end
    end
    out[#out + 1] = 'have: ' .. table.concat(yes, ', ')
    out[#out + 1] = 'missing: ' .. (#no > 0 and table.concat(no, ', ') or 'none')
    local hash = LCore.joaat(spec)
    out[#out + 1] = ('hash 0x%08X'):format(hash)
    if mode == 'give' then
        local good, why = Game.giveWeapon(spec, 12, 3000)
        out[#out + 1] = 'give 12 rounds: ' .. tostring(good) .. (why and (' (' .. tostring(why) .. ')') or '')
        Wait(500)
    elseif mode == 'away' then
        out[#out + 1] = 'put away: ' .. Game.removeWeapon(spec, true)
        Wait(500)
    end
    out[#out + 1] = 'has it: ' .. tostring(Game.hasWeapon(hash))
    local held = Game.held()
    out[#out + 1] = held and ('in hand: 0x%08X'):format(held) or 'in hand: unknown'
    local t = Game.ammoType(spec)
    out[#out + 1] = ('ammo type: %s, rounds: %s'):format(t and ('0x%08X'):format(int(t)) or 'unknown', tostring(Game.readAmmo(spec)))
    local p = ped()
    local function read(name, ...)
        local good, v = call(name, ...)
        if v == 'missing' and not good then return name .. ': missing' end
        return name .. ': ' .. (good and tostring(v) or 'error')
    end
    out[#out + 1] = table.concat({ read('IsPedArmed', p, 7), read('IsPedCurrentWeaponHolstered', p), read('GetMaxAmmoInClip', p, hash) }, ', ')
    return out
end
