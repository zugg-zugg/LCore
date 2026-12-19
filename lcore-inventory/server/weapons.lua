-- Weapons from the inventory: equip puts the weapon in the player's hand, the rounds live in
-- the gun (slot metadata), ammo items load it, put away or death holsters it. Based on
-- Dashing's dashing_inventory (server/weapons.lua), used with his permission.
-- The client does the game side (client/weapons.lua) and answers through LCore.RPC.ask.

local I = LCore.Inventory
local U = LCore.Util

local W = { eq = {}, byItem = {} }
I.Weapons = W

local UNARMED = { [0] = true, [0xA2719263] = true, [0x5595784F] = true }

local function cfg() return LCore.Config.Inventory.weapons end
local function def(name) return I.def(name) end
local function meta(it) return it.metadata or {} end

local function setAmmo(it, rounds)
    local m = U.deepCopy(meta(it))
    m.ammo = rounds > 0 and rounds or nil
    LCore.DB.exec('UPDATE lcore_inventory_slots SET metadata = ? WHERE id = ?', { I.encode(m), it.id })
    I.touch(it.container_id)
end

local function pocketsOf(src)
    local s = LCore.Sessions.get(src)
    if not s or not s.character then return nil end
    local c = I.find('character', s.character.id)
    return c and c.id or nil
end

-- Asks the client and calls cb with its answer data (nil when it did not answer).
local function ask(src, name, payload, cb)
    LCore.RPC.ask(src, name, payload, function(r)
        local good, e = pcall(cb, type(r) == 'table' and r.ok and r.data or nil, r)
        if not good then LCore.Log.error('inventory', '%s answer failed: %s', name, tostring(e)) end
    end)
end
W.ask = ask

function W.isEquipped(itemId) return itemId ~= nil and W.byItem[itemId] ~= nil end
function W.of(src) return W.eq[src] end

local function forget(src)
    local e = W.eq[src]
    if not e then return nil end
    W.eq[src] = nil
    if W.byItem[e.id] == src then W.byItem[e.id] = nil end
    return e
end

local function log(src, action, e, extra)
    local data = { action = action, item = e.name, id = e.id, serial = e.serial, ammo = e.ammo }
    for k, v in pairs(extra or {}) do data[k] = v end
    LCore.Logs.add('inventory:weapon', src, data)
end

local function settle(e, rounds, reason, src)
    I.atomic(function()
        local n = U.toInteger(rounds)
        if n == nil then n = cfg().unreadAmmo == 'lose' and 0 or e.ammo end
        n = math.max(0, math.min(n, e.ammo))
        local it = I.item(e.id)
        if it and def(e.name).ammo and (meta(it).ammo or 0) ~= n then setAmmo(it, n) end
        e.ammo = n
    end)
    log(src, 'unequip', e, { reason = reason, read = rounds ~= nil })
end

function W.unequip(src, reason, silent)
    local e = forget(src)
    if not e then return false end
    if reason == 'dropped' or not LCore.Platform.exists(src) then
        settle(e, nil, reason, src)
        return true
    end
    ask(src, 'inventory:unequip', { spec = e.spec, gun = def(e.name).ammo ~= nil }, function(data)
        settle(e, type(data) == 'table' and data.rounds or nil, reason, src)
        if not silent then LCore.Notify.tip(src, ('%s put away.'):format(def(e.name).label), 'info') end
    end)
    return true
end

-- The equipped item left the inventory: take the weapon off the player.
function W.itemGone(itemId)
    local src = W.byItem[itemId]
    if not src then return end
    local e = forget(src)
    if e and LCore.Platform.exists(src) then
        ask(src, 'inventory:unequip', { spec = e.spec, gun = def(e.name).ammo ~= nil }, function() end)
        log(src, 'unequip', e, { reason = 'removed' })
    end
end

-- Loads rounds from ammo items in the pockets up to ammoMax. Inside I.atomic.
local function topUp(cid, d, have)
    if not d.ammo or not d.ammoMax then return 0 end
    local want = math.max(0, d.ammoMax - have)
    local take = math.min(want, I.count(cid, d.ammo))
    if take > 0 then I.removeFrom(cid, d.ammo, take, 'load into ' .. d.name) end
    return take
end

function W.equip(src, it)
    local d = def(it.name)
    if not d.weapon then I.fail('unusable') end
    local cid = pocketsOf(src)
    if not cid or it.container_id ~= cid then I.fail('pocketsonly') end
    if W.eq[src] then W.unequip(src, 'switch', true) end
    local rounds = meta(it).ammo or 0
    local added = topUp(cid, d, rounds)
    if added > 0 then
        rounds = rounds + added
        setAmmo(it, rounds)
    end
    local e = { id = it.id, name = it.name, spec = d.weapon, hash = LCore.joaat(d.weapon), serial = meta(it).serial,
        ammo = rounds, pending = true, src = src }
    W.eq[src] = e
    W.byItem[it.id] = src
    LCore.DB.afterCommit(function()
        ask(src, 'inventory:equip', { spec = d.weapon, ammo = d.ammo and rounds or 0, gun = d.ammo ~= nil, timeout = cfg().drawTimeout },
            function(data, r)
                if W.eq[src] ~= e then return end
                if type(data) == 'table' and data.given then
                    e.pending = false
                    log(src, 'equip', e, { loaded = added })
                    LCore.Notify.tip(src, ('%s equipped.'):format(d.label), 'info')
                else
                    forget(src)
                    local why = (type(data) == 'table' and data.why) or (r and r.message) or 'no answer'
                    log(src, 'equipfail', e, { why = why })
                    LCore.Notify.tip(src, ("Couldn't equip it (%s)."):format(tostring(why)), 'error')
                end
                if I.Gui then I.Gui.refresh(src) end
            end)
    end)
    return { message = d.label .. ' equipped.' }
end

function W.toggle(src, it)
    local e = W.eq[src]
    if e and e.id == it.id then
        if e.pending then I.fail('busy') end
        W.unequip(src, 'toggle')
        return { message = def(it.name).label .. ' put away.' }
    end
    return W.equip(src, it)
end

function W.load(src, ammoIt)
    local e = W.eq[src]
    local d = e and def(e.name)
    if not e or not d.ammo or d.ammo ~= ammoIt.name then I.fail('noweapon') end
    if e.pending then I.fail('busy') end
    local it = I.item(e.id)
    if not it then I.fail('noweapon') end
    local added = topUp(ammoIt.container_id, d, e.ammo)
    if added < 1 then I.fail('gunfull') end
    e.ammo = e.ammo + added
    setAmmo(it, e.ammo)
    local spec, ammo = e.spec, e.ammo
    LCore.DB.afterCommit(function() LCore.RPC.push(src, 'inventory:setAmmo', { spec = spec, ammo = ammo }) end)
    log(src, 'load', e, { loaded = added })
    return { message = ('Loaded %d rounds.'):format(added) }
end

-- Takes the rounds out of a gun that is not equipped. Inside I.atomic.
function W.unload(cid, slot)
    local it = I.atSlot(cid, slot)
    if not it then I.fail('empty') end
    local d = def(it.name)
    if not d.weapon or not d.ammo then I.fail('notgun') end
    if W.isEquipped(it.id) then I.fail('equipped') end
    local rounds = meta(it).ammo or 0
    if rounds < 1 then I.fail('gunempty') end
    I.addTo(cid, d.ammo, rounds, nil, 'unload ' .. it.name)
    setAmmo(it, 0)
    return rounds
end

-- The client reports the rounds left now and then; only ever lower.
function W.report(src, rounds)
    local e = W.eq[src]
    local n = U.toInteger(rounds)
    if not e or e.pending or not n or not def(e.name).ammo then return end
    n = math.max(0, math.min(n, e.ammo))
    if n == e.ammo then return end
    e.ammo = n
    I.atomic(function()
        local it = I.item(e.id)
        if it then setAmmo(it, n) end
    end)
end

-- A weapon in hand that the inventory did not give.
function W.held(src, hash)
    local n = tonumber(hash)
    if not n then return end
    local held = math.floor(n) & 0xFFFFFFFF
    if UNARMED[held] then return end
    local e = W.eq[src]
    if e and (e.pending or held == e.hash) then return end
    LCore.Logs.add('inventory:weaponmismatch', src, { held = ('0x%08X'):format(held), expected = e and e.spec or nil })
    if cfg().enforce == 'remove' then LCore.RPC.push(src, 'inventory:putAway', {}) end
end

function W.detail(it)
    local d = def(it.name)
    if not d.weapon then return nil end
    local bits = {}
    if d.ammo then bits[#bits + 1] = ('%d rounds'):format(meta(it).ammo or 0) end
    if W.isEquipped(it.id) then bits[#bits + 1] = 'Equipped' end
    return #bits > 0 and table.concat(bits, ' · ') or nil
end

function W.count()
    local n = 0
    for _ in pairs(W.eq) do n = n + 1 end
    return n
end

function W.start()
    LCore.RPC.register('inventory:weaponAmmo', { stage = 'playing', rate = { max = 6, per = 10000 },
        schema = { rounds = { type = 'integer' } } }, function(src, _, p)
        W.report(src, p.rounds)
        return LCore.ok()
    end)

    LCore.Hooks.on('character:unloading', function(src)
        if W.eq[src] then W.unequip(src, 'unloading', true) end
    end)

    AddEventHandler('playerDropped', function()
        local src = tonumber(source)
        if W.eq[src] then W.unequip(src, 'dropped', true) end
    end)

    AddEventHandler('playerDied', function(id)
        local src = tonumber(id) or tonumber(source)
        if cfg().unequipOnDeath and src and W.eq[src] then W.unequip(src, 'died', true) end
    end)

    AddEventHandler('playerWeaponChanged', function(id, hash)
        W.held(tonumber(id) or tonumber(source), hash)
    end)
end
