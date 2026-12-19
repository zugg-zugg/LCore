-- Staff tools for lcore-admin: a character's contents (with what is inside bags), the item
-- list, give and clear. Based on Dashing's dashing_inventory (server/admin.lua), used with
-- his permission.

local I = LCore.Inventory
local U = LCore.Util
local ok, err = LCore.ok, LCore.err

local Admin = {}
I.Admin = Admin

local function cfg() return LCore.Config.Inventory end

local function by(actor)
    if not actor or actor == 0 then return 'console' end
    return (LCore.Platform.getName(actor) or '?') .. '#' .. actor
end

local function summary(it)
    local d = I.def(it.name)
    if it.metadata and it.metadata.serial then
        local w = I.Weapons.detail(it)
        return 'Serial ' .. it.metadata.serial .. (w and (' · ' .. w) or '')
    end
    if d.weapon then return I.Weapons.detail(it) end
    if d.container then
        local c = I.find('item', it.id)
        return ('%d/%d slots'):format(c and I.used(c.id) or 0, d.container.slots)
    end
end

local function view(cid, depth)
    local c = I.container(cid)
    local slots, maxW = I.capacity(c)
    local list = {}
    for _, it in ipairs(I.items(cid)) do
        local d = I.def(it.name)
        local e = { slot = it.slot, item = it.name, label = d.label, amount = it.amount, weight = I.itemWeight(it),
            type = I.typeOf(it.name), summary = summary(it) }
        if d.container and depth < 1 then
            local bag = I.find('item', it.id)
            e.contents = bag and view(bag.id, depth + 1)
                or { slots = {}, cash = 0, weight = 0, maxWeight = d.container.weight or 0, slotsUsed = 0, maxSlots = d.container.slots }
        end
        list[#list + 1] = e
    end
    return { slots = list, cash = I.count(cid, cfg().cashItem), weight = I.weight(cid), maxWeight = maxW, slotsUsed = #list, maxSlots = slots }
end

function Admin.contents(characterId)
    local id = U.toInteger(characterId)
    local c = id and I.find('character', id)
    return c and view(c.id, 0) or nil
end

function Admin.itemList()
    local list = {}
    for name, d in pairs(LCore.Config.Items) do list[#list + 1] = { name = name, label = d.label, type = I.typeOf(name) } end
    table.sort(list, function(a, b)
        if a.label == b.label then return a.name < b.name end
        return a.label < b.label
    end)
    return list
end

function Admin.give(characterId, name, amount, actor)
    local id = U.toInteger(characterId)
    if not id or not LCore.Characters.exists(id) then return err('unknown_character', 'Character not found.') end
    local n = I.itemName(name)
    if not n.ok then return n end
    amount = amount == nil and 1 or U.toInteger(amount)
    if not amount or amount < 1 then return err('amount', 'Invalid amount.') end
    local r = I.atomic(function()
        I.addTo(I.pockets(id).id, n.data, amount, nil, 'admin:' .. by(actor))
    end)
    if not r.ok then return r end
    LCore.Logs.add('inventory:giveitem', actor ~= 0 and actor or nil, { character = id, item = n.data, amount = amount })
    LCore.Hooks.emit('inventory:itemGiven', id, n.data, amount, actor)
    local d = LCore.Config.Items[n.data]
    local label = d.stack > 1 and ('%s x%d'):format(d.label, amount) or d.label
    local ch = LCore.Characters.get(id)
    return ok({ message = ('Gave %s to %s.'):format(label, ch and ch.fullName or ('character ' .. id)) })
end

local Kinds = { items = true, weapons = true, cash = true }

local function matches(kind, t)
    if kind == 'cash' then return t == 'cash' end
    if kind == 'weapons' then return t == 'weapon' or t == 'ammo' end
    return t ~= 'cash' and t ~= 'weapon' and t ~= 'ammo'
end

local function record(removed, it, inside)
    removed[#removed + 1] = { item = it.name, amount = it.amount, metadata = it.metadata, inside = inside }
end

local function recordBag(removed, it, depth)
    local bag = I.find('item', it.id)
    if not bag or depth > 8 then return end
    for _, x in ipairs(I.items(bag.id)) do
        record(removed, x, it.name)
        if I.def(x.name).container then recordBag(removed, x, depth + 1) end
    end
end

local function collect(removed, cid, kind, actor, depth, inside)
    for _, it in ipairs(I.items(cid)) do
        local t = I.typeOf(it.name)
        if matches(kind, t) then
            record(removed, it, inside)
            if t == 'bag' then recordBag(removed, it, depth) end
            I.take(it, it.amount, 'cleared by ' .. by(actor))
        elseif t == 'bag' and depth < 8 then
            local bag = I.find('item', it.id)
            if bag then collect(removed, bag.id, kind, actor, depth + 1, it.name) end
        end
    end
end

-- kind: 'items' | 'weapons' | 'cash'
function Admin.clear(characterId, kind, actor)
    local id = U.toInteger(characterId)
    if not id or not LCore.Characters.exists(id) then return err('unknown_character', 'Character not found.') end
    if not Kinds[kind] then return err('invalid_kind', "Clear what? Use 'items', 'weapons' or 'cash'.") end
    local removed = {}
    local r = I.atomic(function()
        local c = I.find('character', id)
        if c then collect(removed, c.id, kind, actor, 0, nil) end
    end)
    if not r.ok then return r end
    if #removed == 0 then return ok({ message = 'Nothing to clear.', removed = {} }) end
    local s = LCore.Sessions.findByCharacter(id)
    if s and I.Gui.open[s.src] then
        I.Gui.open[s.src] = nil
        LCore.RPC.push(s.src, 'inventory:close', {})
    end
    LCore.Logs.add('inventory:clear', actor ~= 0 and actor or nil, { character = id, kind = kind, removed = removed })
    LCore.Hooks.emit('inventory:cleared', id, kind, removed, actor)
    if kind == 'cash' then
        local total = 0
        for _, x in ipairs(removed) do total = total + x.amount end
        return ok({ message = ('Removed %s.'):format(U.formatMoney(total)), removed = removed })
    end
    return ok({ message = ('Removed %d %s.'):format(#removed, #removed == 1 and 'stack' or 'stacks'), removed = removed })
end
