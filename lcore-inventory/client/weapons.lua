-- The game side of inventory weapons: answers the server's equip and put-away questions,
-- reports the rounds left. Based on Dashing's dashing_inventory (client/weapons.lua), used
-- with his permission.

local RPC, Push = LCoreClient.RPC, LCoreClient.Push
local cfg = LCore.Config.Inventory.weapons
local current = nil
local busy = false

-- One weapon change at a time.
local function exclusive(fn)
    while busy do Wait(50) end
    busy = true
    local r = table.pack(pcall(fn))
    busy = false
    if not r[1] then
        LCoreClient.Platform.log('weapon: ' .. tostring(r[2]))
        return nil
    end
    return table.unpack(r, 2, r.n)
end

local function blockLoop()
    if #(cfg.blockControls or {}) == 0 then return end
    CreateThread(function()
        while current do
            Game.blockControls(cfg.blockControls)
            Wait(0)
        end
    end)
end

RPC.answer('inventory:equip', function(p)
    local given, why = exclusive(function()
        local okGive, reason = Game.giveWeapon(p.spec, p.ammo, p.timeout or cfg.drawTimeout)
        if okGive then
            local was = current
            current = { spec = p.spec, gun = p.gun }
            if not was then blockLoop() end
        end
        return okGive, reason
    end)
    return { given = given == true, why = why }
end)

RPC.answer('inventory:unequip', function(p)
    local rounds = exclusive(function()
        local n = p.gun and Game.readAmmo(p.spec) or nil
        Game.removeWeapon(p.spec, p.gun)
        if current and current.spec == p.spec then current = nil end
        return n
    end)
    return { rounds = rounds }
end)

RPC.answer('inventory:probe', function(p)
    return exclusive(function() return Game.probe(p.mode, p.spec) end) or {}
end)

Push.on('inventory:setAmmo', function(p)
    CreateThread(function() exclusive(function() Game.setAmmo(p.spec, p.ammo) end) end)
end)

Push.on('inventory:putAway', function()
    CreateThread(function() exclusive(Game.putAway) end)
end)

CreateThread(function()
    while true do
        Wait((cfg.reportSeconds or 30) * 1000)
        if current and current.gun and not busy then
            local n = Game.readAmmo(current.spec)
            if n then RPC.call('inventory:weaponAmmo', { rounds = n }) end
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() or not current then return end
    pcall(Game.removeWeapon, current.spec, current.gun)
end)
