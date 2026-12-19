-- Inventory core: containers with numbered slots, weight limits, stacking, bags inside bags,
-- moving, adding, removing and using items. Based on Dashing's dashing_inventory
-- (server/core.lua, server/db.lua), used with his permission.
--
-- A container belongs to an owner: 'character' (pockets), 'item' (a bag; owner id is the bag's
-- slot row), 'drop' (a pile on the ground), or a type another resource registers (a car
-- trunk, a stash). Slot rows live in lcore_inventory_slots.
--
-- Everything that changes items runs through I.atomic (one transaction). Inner functions
-- abort with DB.abort(code, message); I.atomic returns ok/err results. Changes to a
-- character's pockets go to lcore-economy's ledger; cash in pockets is the character's cash.
--
-- Hooks emitted after commit:
--   item:changed      (characterId, item, delta, countInPockets, reason)
--   money:changed     (characterId, 'cash', delta, cashInPockets, reason)
--   inventory:changed (containerId, ownerType, ownerId, src)   for the container and each bag around it
-- Filter: inventory:canUse (true, src, item) - return a reason (text) or false to refuse.

local DB, U = LCore.DB, LCore.Util
local ok, err = LCore.ok, LCore.err

local I = {}
LCore.Inventory = I
I.usable = {}
I.types = {}

LCore.Economy = LCore.use('lcore-economy')

local function items() return LCore.Config.Items end
local function cfg() return LCore.Config.Inventory end
I.cfg = cfg

I.Errors = {
    empty = 'That slot is empty.',
    amount = 'Invalid amount.',
    full = 'No room for that.',
    too_heavy = 'That would be too heavy.',
    self = "A bag can't go inside itself.",
    slot = 'Invalid slot.',
    same = "It's already there.",
    stackfull = 'That stack is full.',
    swap = 'Move the whole stack to swap it with another item.',
    item = 'Unknown item.',
    unknown_item = 'Unknown item.',
    container = "That container doesn't exist any more.",
    not_enough_items = "You don't have enough of that.",
    nowhere = "Can't drop anything here.",
    far = "You're too far away from it.",
    notbag = "That isn't a bag.",
    unusable = "You can't use that.",
    blocked = "You can't use that now.",
    cantact = "You can't do that right now.",
    equipped = 'Put the weapon away first.',
    busy = 'One moment.',
    noweapon = 'Equip a weapon that takes it first.',
    gunfull = "The weapon can't take any more.",
    notgun = "That isn't a gun.",
    gunempty = "It's not loaded.",
    pocketsonly = 'Take it out first to use it.',
    gone = "You don't have it any more.",
    stopmoved = 'You moved, so you stopped.',
    stopcancelled = 'Stopped.',
    noplayer = "That player isn't here.",
    toofar = "They're too far away.",
    theycant = "They can't carry that.",
    selfgive = "You can't give things to yourself.",
    nocharacter = "You don't have a character loaded.",
    unknown_character = 'Character not found.',
}

function I.message(code) return I.Errors[code] or tostring(code) end
function I.fail(code, message) DB.abort(code, message or I.message(code)) end
function I.error(code, message) return err(code, message or I.message(code)) end

-- Rows --------------------------------------------------------------------------------------

local function decode(s)
    if s == nil or s == '' then return nil end
    local good, v = pcall(json.decode, s)
    if good and type(v) == 'table' and next(v) ~= nil then return v end
    return nil
end

local function encode(m)
    if type(m) ~= 'table' or next(m) == nil then return nil end
    return json.encode(m)
end
I.encode = encode

local function slotRow(r)
    if not r then return nil end
    return {
        id = U.toInteger(r.id), container_id = U.toInteger(r.container_id), slot = U.toInteger(r.slot),
        name = r.item, amount = U.toInteger(r.amount) or 0, metadata = decode(r.metadata),
    }
end

local function containerRow(c)
    if not c then return nil end
    return {
        id = U.toInteger(c.id), owner_type = c.owner_type, owner_id = tostring(c.owner_id),
        slots = U.toInteger(c.slots) or 0, max_weight = U.toInteger(c.max_weight) or 0,
        x = tonumber(c.x) or 0.0, y = tonumber(c.y) or 0.0, z = tonumber(c.z) or 0.0,
        bucket = U.toInteger(c.bucket) or 0, expires_at = U.toInteger(c.expires_at) or 0,
    }
end
I.containerRow = containerRow

function I.def(name)
    return items()[name] or { name = name, label = name, weight = 0, stack = 1, unknown = true }
end

function I.typeOf(name)
    local d = I.def(name)
    if d.type then return d.type end
    if name == cfg().cashItem then return 'cash' end
    if d.container then return 'bag' end
    return 'item'
end

function I.itemName(value)
    if type(value) ~= 'string' or #value > 32 or not value:match('^[%w_]+$') then
        return err('invalid_item', 'Invalid item.')
    end
    if not items()[value] then return err('unknown_item', ('Unknown item "%s".'):format(value)) end
    return ok(value)
end

function I.container(id)
    return containerRow(DB.single('SELECT * FROM lcore_inventory_containers WHERE id = ?', { U.toInteger(id) }))
end

function I.find(ownerType, ownerId)
    return containerRow(DB.single('SELECT * FROM lcore_inventory_containers WHERE owner_type = ? AND owner_id = ?',
        { ownerType, tostring(ownerId) }))
end

function I.ensure(ownerType, ownerId, opts)
    local c = I.find(ownerType, ownerId)
    if c then return c end
    opts = opts or {}
    DB.insertRow('lcore_inventory_containers', {
        owner_type = ownerType, owner_id = tostring(ownerId), slots = opts.slots or 0, max_weight = opts.weight or 0,
        x = opts.x or 0.0, y = opts.y or 0.0, z = opts.z or 0.0, bucket = opts.bucket or 0,
        expires_at = opts.expires or 0, created_at = U.now(),
    })
    return I.find(ownerType, ownerId)
end

function I.pockets(characterId)
    return I.ensure('character', U.toInteger(characterId))
end

function I.item(id)
    return slotRow(DB.single('SELECT * FROM lcore_inventory_slots WHERE id = ?', { U.toInteger(id) }))
end

function I.atSlot(cid, slot)
    return slotRow(DB.single('SELECT * FROM lcore_inventory_slots WHERE container_id = ? AND slot = ?', { cid, U.toInteger(slot) }))
end

function I.items(cid)
    local out = {}
    for _, r in ipairs(DB.select('SELECT * FROM lcore_inventory_slots WHERE container_id = ? ORDER BY slot', { cid })) do
        out[#out + 1] = slotRow(r)
    end
    return out
end

function I.used(cid)
    return U.toInteger(DB.value('SELECT COUNT(*) AS n FROM lcore_inventory_slots WHERE container_id = ?', { cid }, 'n')) or 0
end

function I.count(cid, name)
    return U.toInteger(DB.value('SELECT SUM(amount) AS n FROM lcore_inventory_slots WHERE container_id = ? AND item = ?', { cid, name }, 'n')) or 0
end

-- Capacity and weight ----------------------------------------------------------------------

function I.registerType(ownerType, opts, owner)
    if type(ownerType) ~= 'string' or not ownerType:match('^[%w_]+$') or #ownerType > 16 then return false, 'type' end
    if ownerType == 'character' or ownerType == 'drop' or ownerType == 'item' then return false, 'reserved' end
    opts = type(opts) == 'table' and opts or {}
    local slots = U.toInteger(opts.slots)
    if not slots or slots < 1 then return false, 'slots' end
    I.types[ownerType] = { slots = slots, weight = math.max(0, math.floor(tonumber(opts.weight) or 0)), label = opts.label, owner = owner }
    return true
end

function I.capacity(c)
    if c.owner_type == 'character' then return cfg().pockets.slots, cfg().pockets.weight end
    if c.owner_type == 'drop' then return cfg().drops.slots, cfg().drops.weight end
    if c.owner_type == 'item' then
        local it = I.item(c.owner_id)
        local d = it and items()[it.name]
        if d and d.container then return d.container.slots, d.container.weight or 0 end
        return 0, 0
    end
    local t = I.types[c.owner_type]
    if t then return t.slots, t.weight end
    return c.slots, c.max_weight
end

function I.itemWeight(it, depth)
    local d = I.def(it.name)
    local w = d.weight * it.amount
    if d.container then
        local c = I.find('item', it.id)
        if c then w = w + I.weight(c.id, (depth or 0) + 1) end
    end
    return w
end

function I.weight(cid, depth)
    depth = depth or 0
    if depth > 8 then return 0 end
    local total = 0
    for _, it in ipairs(I.items(cid)) do total = total + I.itemWeight(it, depth) end
    return total
end

-- The container and every bag it sits in, innermost first.
function I.chain(cid)
    local chain, seen = {}, {}
    local c = I.container(cid)
    while c and not seen[c.id] and #chain < 10 do
        seen[c.id] = true
        chain[#chain + 1] = c
        if c.owner_type ~= 'item' then break end
        local it = I.item(c.owner_id)
        if not it then break end
        c = I.container(it.container_id)
    end
    return chain
end

-- The character whose pockets hold this container (directly or in a bag), or nil.
function I.ownerCharacter(cid)
    local chain = I.chain(cid)
    local top = chain[#chain]
    if top and top.owner_type == 'character' then return U.toInteger(top.owner_id) end
    return nil
end

function I.inside(it, cid)
    if not I.def(it.name).container then return false end
    for _, c in ipairs(I.chain(cid)) do
        if c.owner_type == 'item' and U.toInteger(c.owner_id) == it.id then return true end
    end
    return false
end

-- changes: { { containerId, gramsDelta }, ... }. Checks each container and every bag around it.
function I.fits(changes)
    local net, cons = {}, {}
    for _, ch in ipairs(changes) do
        if ch[2] ~= 0 then
            for _, c in ipairs(I.chain(ch[1])) do
                net[c.id] = (net[c.id] or 0) + ch[2]
                cons[c.id] = c
            end
        end
    end
    for id, d in pairs(net) do
        if d > 0 then
            local _, maxW = I.capacity(cons[id])
            if maxW and maxW > 0 and I.weight(id) + d > maxW then return false end
        end
    end
    return true
end

local function stackable(a, b)
    return a.name == b.name and I.def(a.name).stack > 1 and not a.metadata and not b.metadata
end

function I.autoSlot(cid, it, amount, slots)
    local bySlot = {}
    for _, x in ipairs(I.items(cid)) do
        bySlot[x.slot] = x
        if x.id ~= it.id and stackable(it, x) and I.def(it.name).stack - x.amount >= amount and x.slot <= slots then
            return x.slot
        end
    end
    for s = 1, slots do
        if not bySlot[s] then return s end
    end
    return nil
end

function I.serial()
    local chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
    local s = {}
    for i = 1, 6 do
        local n = math.random(1, #chars)
        s[i] = chars:sub(n, n)
    end
    return table.concat(s)
end

-- Change tracking ---------------------------------------------------------------------------
-- Each I.atomic collects what it touched; after the commit the hooks fire, open inventories
-- refresh and the HUD learns the new cash.

local txn = nil

local function newTxn() return { containers = {}, order = {}, deltas = {} } end

local function touch(cid)
    if not txn or not cid then return end
    if not txn.containers[cid] then
        txn.containers[cid] = true
        txn.order[#txn.order + 1] = cid
    end
end

-- Records a change in container `cid` and, for a character's pockets, writes the ledger row.
local function changed(cid, c, name, delta, reason, related)
    touch(cid)
    if delta == 0 then return end
    c = c or I.container(cid)
    if not c or c.owner_type ~= 'character' then return end
    local charId = U.toInteger(c.owner_id)
    local cash = name == cfg().cashItem
    local after = I.count(cid, name)
    local good, e = pcall(LCore.Economy.log, charId, cash and 'money' or 'item', cash and 'cash' or name, delta, after,
        reason or 'inventory', related)
    if not good then LCore.Log.warn('inventory', 'ledger row not written: %s', tostring(e)) end
    if txn then
        txn.deltas[charId] = txn.deltas[charId] or {}
        local d = txn.deltas[charId][name] or { delta = 0 }
        d.delta = d.delta + delta
        d.reason = reason
        txn.deltas[charId][name] = d
    end
end
I.touch = touch

local function flush(t)
    for charId, list in pairs(t.deltas) do
        local c = I.find('character', charId)
        for name, d in pairs(list) do
            local now = c and I.count(c.id, name) or 0
            LCore.Hooks.emit('item:changed', charId, name, d.delta, now, d.reason)
            if name == cfg().cashItem then
                LCore.Hooks.emit('money:changed', charId, 'cash', d.delta, now, d.reason)
                local s = LCore.Sessions.findByCharacter(charId)
                if s then LCore.RPC.push(s.src, 'hud:update', { cash = now }) end
            end
        end
    end
    local refresh, seen = {}, {}
    for _, cid in ipairs(t.order) do
        for _, c in ipairs(I.chain(cid)) do
            if not seen[c.id] then
                seen[c.id] = true
                local src
                if c.owner_type == 'character' then
                    local s = LCore.Sessions.findByCharacter(U.toInteger(c.owner_id))
                    src = s and s.src
                    if src then refresh[src] = true end
                end
                LCore.Hooks.emit('inventory:changed', c.id, c.owner_type, c.owner_id, src)
            end
        end
    end
    if I.Gui then I.Gui.refreshTouched(seen, refresh) end
end

-- Runs fn in one transaction and reports the changes once it commits. Nests.
function I.atomic(fn, ...)
    local outer = txn == nil
    if outer then txn = newTxn() end
    local r = DB.atomic(fn, ...)
    if outer then
        local t = txn
        txn = nil
        if r.ok then
            DB.afterCommit(function()
                local good, e = pcall(flush, t)
                if not good then LCore.Log.error('inventory', 'change report failed: %s', tostring(e)) end
            end)
        end
    end
    return r
end

-- Changing items (inside I.atomic) ----------------------------------------------------------

function I.purgeContainer(cid)
    for _, it in ipairs(I.items(cid)) do
        if I.def(it.name).container then I.purgeOwned(it.id) end
    end
    DB.exec('DELETE FROM lcore_inventory_slots WHERE container_id = ?', { cid })
    DB.exec('DELETE FROM lcore_inventory_containers WHERE id = ?', { cid })
end

function I.purgeOwned(itemId)
    local c = I.find('item', itemId)
    if c then I.purgeContainer(c.id) end
end

-- Takes n from one slot row. A bag taken whole goes with everything in it.
function I.take(it, n, reason, related)
    if I.Weapons and I.Weapons.isEquipped(it.id) then I.Weapons.itemGone(it.id) end
    n = math.min(n, it.amount)
    if n >= it.amount then
        if I.def(it.name).container then I.purgeOwned(it.id) end
        DB.exec('DELETE FROM lcore_inventory_slots WHERE id = ?', { it.id })
    else
        DB.exec('UPDATE lcore_inventory_slots SET amount = ? WHERE id = ?', { it.amount - n, it.id })
    end
    changed(it.container_id, nil, it.name, -n, reason, related)
    return n
end

-- Puts `amount` of an item into a container: tops up stacks first, then empty slots.
function I.addTo(cid, name, amount, metadata, reason, related)
    local d = items()[name]
    if not d then I.fail('unknown_item') end
    amount = U.toInteger(amount)
    if not amount or amount < 1 then I.fail('amount') end
    local c = I.container(cid)
    if not c then I.fail('container') end
    local slots = I.capacity(c)
    if not I.fits({ { cid, d.weight * amount } }) then I.fail('too_heavy') end
    local meta = type(metadata) == 'table' and next(metadata) ~= nil and metadata or nil
    local bySlot, left = {}, amount
    for _, it in ipairs(I.items(cid)) do bySlot[it.slot] = it end
    if d.stack > 1 and not meta then
        for s = 1, slots do
            local it = bySlot[s]
            if left > 0 and it and it.name == name and not it.metadata and it.amount < d.stack then
                local put = math.min(left, d.stack - it.amount)
                DB.exec('UPDATE lcore_inventory_slots SET amount = ? WHERE id = ?', { it.amount + put, it.id })
                left = left - put
            end
        end
    end
    for s = 1, slots do
        if left < 1 then break end
        if not bySlot[s] then
            local put = math.min(left, d.stack)
            local m = meta and U.deepCopy(meta) or nil
            if d.serial then
                m = m or {}
                m.serial = m.serial or I.serial()
            end
            DB.insertRow('lcore_inventory_slots', { container_id = cid, slot = s, item = name, amount = put, metadata = encode(m) })
            bySlot[s] = true
            left = left - put
        end
    end
    if left > 0 then I.fail('full') end
    changed(cid, c, name, amount, reason, related)
    return amount
end

-- Removes `amount` of an item, from the last slots first.
function I.removeFrom(cid, name, amount, reason, related)
    amount = U.toInteger(amount)
    if not amount or amount < 1 then I.fail('amount') end
    local have = I.count(cid, name)
    if have < amount then
        I.fail('not_enough_items', ('Not enough %s (you have %s).'):format(I.def(name).label,
            name == cfg().cashItem and U.formatMoney(have) or tostring(have)))
    end
    local left = amount
    local rows = DB.select('SELECT * FROM lcore_inventory_slots WHERE container_id = ? AND item = ? ORDER BY slot DESC', { cid, name })
    for _, r in ipairs(rows) do
        if left < 1 then break end
        left = left - I.take(slotRow(r), left, reason, related)
    end
    return amount
end

-- Moves (part of) a slot to another slot or container: into an empty slot, onto a matching
-- stack, or swapping with what is there. toSlot nil = the first that fits.
function I.move(src, fromCid, fromSlot, toCid, toSlot, amount, action, note)
    local it = I.atSlot(fromCid, fromSlot)
    if not it then I.fail('empty') end
    if I.Weapons and I.Weapons.isEquipped(it.id) then I.fail('equipped') end
    amount = U.toInteger(amount) or it.amount
    if amount < 1 or amount > it.amount then I.fail('amount') end
    local target = I.container(toCid)
    if not target then I.fail('container') end
    local slots = I.capacity(target)
    if I.inside(it, toCid) then I.fail('self') end
    if not toSlot then
        toSlot = I.autoSlot(toCid, it, amount, slots)
        if not toSlot then I.fail('full') end
    end
    toSlot = U.toInteger(toSlot) or 0
    if toSlot < 1 or toSlot > slots then I.fail('slot') end
    if fromCid == toCid and fromSlot == toSlot then I.fail('same') end

    local d = I.def(it.name)
    local dst = I.atSlot(toCid, toSlot)
    local w = amount == it.amount and I.itemWeight(it) or d.weight * amount
    local reason = note or action or 'move'
    local fromC = I.container(fromCid)
    local related = target.owner_type == 'character' and U.toInteger(target.owner_id)
        or (fromC and fromC.owner_type == 'character' and U.toInteger(fromC.owner_id)) or nil

    if not dst then
        if not I.fits({ { fromCid, -w }, { toCid, w } }) then I.fail('too_heavy') end
        if amount == it.amount then
            DB.exec('UPDATE lcore_inventory_slots SET container_id = ?, slot = ? WHERE id = ?', { toCid, toSlot, it.id })
        else
            DB.exec('UPDATE lcore_inventory_slots SET amount = ? WHERE id = ?', { it.amount - amount, it.id })
            DB.insertRow('lcore_inventory_slots', { container_id = toCid, slot = toSlot, item = it.name, amount = amount, metadata = encode(it.metadata) })
        end
    elseif stackable(it, dst) then
        local room = d.stack - dst.amount
        if room < 1 then I.fail('stackfull') end
        amount = math.min(amount, room)
        w = d.weight * amount
        if not I.fits({ { fromCid, -w }, { toCid, w } }) then I.fail('too_heavy') end
        DB.exec('UPDATE lcore_inventory_slots SET amount = ? WHERE id = ?', { dst.amount + amount, dst.id })
        if amount == it.amount then
            DB.exec('DELETE FROM lcore_inventory_slots WHERE id = ?', { it.id })
        else
            DB.exec('UPDATE lcore_inventory_slots SET amount = ? WHERE id = ?', { it.amount - amount, it.id })
        end
    else
        if amount ~= it.amount then I.fail('swap') end
        if I.Weapons and I.Weapons.isEquipped(dst.id) then I.fail('equipped') end
        if I.inside(dst, fromCid) then I.fail('self') end
        local wb = I.itemWeight(dst)
        if not I.fits({ { fromCid, wb - w }, { toCid, w - wb } }) then I.fail('too_heavy') end
        -- Slot 0 is a parking place so the unique (container, slot) key never clashes.
        DB.exec('UPDATE lcore_inventory_slots SET container_id = ?, slot = 0 WHERE id = ?', { fromCid, it.id })
        DB.exec('UPDATE lcore_inventory_slots SET container_id = ?, slot = ? WHERE id = ?', { fromCid, fromSlot, dst.id })
        DB.exec('UPDATE lcore_inventory_slots SET container_id = ?, slot = ? WHERE id = ?', { toCid, toSlot, it.id })
        if fromCid ~= toCid then
            changed(toCid, target, dst.name, -dst.amount, reason, related)
            changed(fromCid, fromC, dst.name, dst.amount, reason, related)
        end
    end
    if fromCid ~= toCid then
        changed(fromCid, fromC, it.name, -amount, reason, related)
        changed(toCid, target, it.name, amount, reason, related)
        if action and action ~= 'move' then
            LCore.Logs.add('inventory:' .. action, src ~= 0 and src or nil, {
                item = it.name, amount = amount, from = fromCid, to = toCid, note = note,
                serial = it.metadata and it.metadata.serial or nil,
            })
        end
    else
        touch(fromCid)
    end
    return { name = it.name, amount = amount, slot = toSlot, item = it }
end

-- Using items -------------------------------------------------------------------------------

local Stopped = { moved = 'stopmoved', cancelled = 'stopcancelled' }

local function timing(h, d)
    local o = h and h.opts or {}
    local ms = tonumber(o.duration or d.useTime)
    if not ms or ms <= 0 then return nil end
    local move = o.cancelOnMove
    if move == nil then move = d.useMove end
    if move == nil then move = true end
    return { duration = math.floor(ms), label = o.label or d.useLabel or ('Using ' .. d.label), cancelOnMove = move }
end

local function canUse(src, it)
    local allowed = LCore.Hooks.filter('inventory:canUse', true, src, U.deepCopy(it))
    if allowed ~= true then I.fail(type(allowed) == 'string' and 'blocked' or 'blocked', type(allowed) == 'string' and allowed or nil) end
end

-- Uses the item in that slot row. Runs inside I.atomic. Timed items start a progress bar and
-- are used when it finishes; returns { started = true } then.
function I.use(src, it, timedDone)
    local h = I.usable[it.name]
    local d = I.def(it.name)
    local session = LCore.Sessions.get(src)
    local pockets = session and session.character and I.find('character', session.character.id)
    if not pockets or it.container_id ~= pockets.id then
        if d.container then return { bag = true } end
        I.fail('pocketsonly')
    end
    local builtin
    if h then
        builtin = nil
    elseif d.weapon then
        builtin = function() return I.Weapons.toggle(src, it) end
    elseif d.type == 'ammo' then
        builtin = function() return I.Weapons.load(src, it) end
    elseif d.container then
        return { bag = true }
    elseif d.consume or d.useText then
        builtin = function()
            if d.consume then I.take(it, 1, 'used') end
            if d.useText then LCore.Platform.emote(src, d.useText) end
            return { message = 'Used ' .. d.label .. '.' }
        end
    end
    if not h and not builtin then I.fail('unusable', d.label .. ' cannot be used.') end
    canUse(src, it)
    local t = not timedDone and timing(h, d)
    if t then
        local started, why = LCore.Actions.start(src, {
            name = 'inventory:use', act = 'inventory', label = t.label, duration = t.duration, cancelOnMove = t.cancelOnMove,
        }, function(done, reason)
            if not done then
                if Stopped[reason] then LCore.Notify.tip(src, I.message(Stopped[reason]), 'error') end
                return
            end
            local r = I.atomic(function()
                local now = I.item(it.id)
                if not now or now.container_id ~= it.container_id or now.name ~= it.name then I.fail('gone') end
                return I.use(src, now, true)
            end)
            if not r.ok then LCore.Notify.tip(src, r.message, 'error') end
        end)
        if not started then I.fail(why == 'busy' and 'busy' or 'blocked', why ~= 'busy' and why or nil) end
        return { started = true }
    end
    local res
    if h then
        local good, r = pcall(h.fn, src, session, d, U.deepCopy(it))
        if not good then
            LCore.Log.error('inventory', 'use %s failed: %s', it.name, tostring(r))
            I.fail('blocked', 'Something went wrong. Try again.')
        end
        if LCore.isResult(r) and not r.ok then DB.abort(r.error, r.message) end
        res = LCore.isResult(r) and r.data or r
    else
        res = builtin()
    end
    LCore.Hooks.emit('inventory:itemUsed', src, it.name, it.slot)
    return type(res) == 'table' and res or {}
end

function I.registerUsable(name, fn, opts, owner)
    if type(name) ~= 'string' then return false end
    if fn == nil then
        I.usable[name] = nil
        return true
    end
    I.usable[name] = { fn = fn, owner = owner, opts = type(opts) == 'table' and opts or nil }
    return true
end

function I.removeOwner(owner)
    for name, h in pairs(I.usable) do
        if h.owner == owner then I.usable[name] = nil end
    end
    for name, t in pairs(I.types) do
        if t.owner == owner then I.types[name] = nil end
    end
end
