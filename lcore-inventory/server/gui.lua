-- The inventory window: pockets on the left; the ground or an open bag on the right. Based on
-- Dashing's dashing_inventory (server/gui.lua), used with his permission. The client only
-- sends what was dragged where; every check happens here.

local I = LCore.Inventory
local DB, U = LCore.DB, LCore.Util
local ok, err = LCore.ok, LCore.err

local Gui = { open = {} }
I.Gui = Gui

local function cfg() return LCore.Config.Inventory end

local function playing(src)
    local s = LCore.Sessions.get(src)
    if not s or not s.character then return nil end
    return s, I.pockets(s.character.id).id
end

local function itemsView(cid)
    local list = {}
    for _, it in ipairs(I.items(cid)) do
        local d = I.def(it.name)
        local cash = it.name == cfg().cashItem
        local bits = {}
        if cash then
            bits[#bits + 1] = I.Chat.money(it.amount)
        elseif d.stack > 1 then
            bits[#bits + 1] = ('%d of %d'):format(it.amount, d.stack)
        end
        bits[#bits + 1] = I.Chat.kg(I.itemWeight(it)) .. ' kg'
        if it.metadata and it.metadata.serial then bits[#bits + 1] = 'Serial ' .. it.metadata.serial end
        local w = I.Weapons.detail(it)
        if w then bits[#bits + 1] = w end
        local equipped = I.Weapons.isEquipped(it.id)
        local usable = I.usable[it.name] ~= nil or d.container ~= nil or d.weapon ~= nil or d.type == 'ammo' or d.consume or d.useText
        list[#list + 1] = {
            slot = it.slot, name = it.name, label = d.label, amount = it.amount,
            display = cash and I.Chat.money(it.amount) or (d.stack > 1 and ('×' .. it.amount) or nil),
            detail = table.concat(bits, ' · '), description = d.description,
            usable = usable and true or nil,
            useLabel = d.weapon and (equipped and 'Put away' or 'Equip') or (d.type == 'ammo' and not I.usable[it.name] and 'Load') or nil,
            equipped = equipped or nil, bag = d.container ~= nil or nil, image = d.image,
        }
    end
    return list
end

local function containerView(cid, title, eyebrow, id)
    local c = I.container(cid)
    local slots, maxW = I.capacity(c)
    local w = I.weight(cid)
    local items = itemsView(cid)
    -- Stacks past the last slot (only from the 2.0 data move) show so they can be moved out.
    for _, it in ipairs(items) do slots = math.max(slots, it.slot) end
    return {
        id = id, title = title, eyebrow = eyebrow, slots = slots, items = items,
        fill = maxW > 0 and U.clamp(w / maxW, 0, 1) or nil,
        weightText = maxW > 0 and ('%s / %s kg'):format(I.Chat.kg(w), I.Chat.kg(maxW)) or (I.Chat.kg(w) .. ' kg'),
    }
end

local function bagsIn(pockets)
    local bags = {}
    for _, it in ipairs(I.items(pockets)) do
        if I.def(it.name).container then bags[#bags + 1] = it end
    end
    return bags
end

-- What the right panel shows: a bag in the pockets, or the nearest pile on the ground.
function Gui.right(src, pockets)
    local g = Gui.open[src]
    local tab = g and g.tab or 'ground'
    local id = U.toInteger(tostring(tab):match('^bag:(%d+)$'))
    if id then
        local it = I.item(id)
        if it and it.container_id == pockets and I.def(it.name).container then
            return { kind = 'bag', cid = I.ensure('item', it.id).id, item = it, tab = tab }
        end
        if g then g.tab = 'ground' end
    end
    local drop = I.Drops.nearest(src)
    return { kind = 'ground', cid = drop and drop.id, tab = 'ground' }
end

function Gui.view(src)
    local s, pockets = playing(src)
    if not s then return nil end
    local r = Gui.right(src, pockets)
    local right
    if r.kind == 'bag' then
        right = containerView(r.cid, I.def(r.item.name).label, 'Slot ' .. r.item.slot, r.tab)
    elseif r.cid then
        right = containerView(r.cid, 'Ground', 'Nearby', 'ground')
    else
        right = { id = 'ground', title = 'Ground', eyebrow = 'Nearby', slots = cfg().drops.slots, weightText = I.Chat.kg(0) .. ' kg', items = {} }
    end
    local others = { { id = 'ground', title = 'Ground' } }
    for _, b in ipairs(bagsIn(pockets)) do others[#others + 1] = { id = 'bag:' .. b.id, title = I.def(b.name).label } end
    local g = Gui.open[src]
    if g then g.rightCid = r.cid end
    return { left = containerView(pockets, 'Pockets', 'Inventory', 'pockets'), right = right, others = others, hotbar = cfg().hotbar }
end

function Gui.refresh(src)
    if not Gui.open[src] then return end
    local v = Gui.view(src)
    if v then LCore.RPC.push(src, 'inventory:view', v) end
end

-- After a commit: refresh the owners of what changed and anyone looking at it.
function Gui.refreshTouched(containers, owners)
    for src in pairs(owners) do Gui.refresh(src) end
    for src, g in pairs(Gui.open) do
        if not owners[src] and g.rightCid and containers[g.rightCid] then Gui.refresh(src) end
    end
end

-- Refreshes open windows near src (a pile changed there).
function Gui.refreshNear(src)
    Gui.refresh(src)
    for _, p in ipairs(LCore.Players.near(src, 15.0)) do Gui.refresh(p.id) end
end

local function resolve(src, pockets, side, create)
    if side == 'l' then return pockets end
    local r = Gui.right(src, pockets)
    if r.cid then return r.cid end
    if create and r.kind == 'ground' then return I.Drops.create(src).id end
end

local function half(n) return math.max(1, math.floor(n / 2)) end

local Actions = {}

function Actions.move(src, s, pockets, d)
    local fromCid = resolve(src, pockets, d.fromSide)
    local toCid = resolve(src, pockets, d.toSide, true)
    if not fromCid or not toCid then I.fail('container') end
    local fromSlot, toSlot = U.toInteger(d.fromSlot), U.toInteger(d.toSlot)
    local it = fromSlot and I.atSlot(fromCid, fromSlot)
    if not it then I.fail('empty') end
    local ground = d.fromSide ~= d.toSide and Gui.right(src, pockets).kind == 'ground'
    local action = ground and (d.toSide == 'r' and 'drop' or 'pickup') or 'move'
    local res = I.move(src, fromCid, fromSlot, toCid, toSlot, d.half and half(it.amount) or nil, action)
    if ground then
        local pile = d.toSide == 'r' and toCid or fromCid
        if action == 'drop' then I.Drops.touchExpiry(pile) end
        I.Drops.cleanIfEmpty(pile)
        DB.afterCommit(function() I.Drops.sync() end)
    end
    return res
end

function Actions.drop(src, s, pockets, d)
    if d.side == 'r' and Gui.right(src, pockets).kind == 'ground' then return true end
    local fromCid = resolve(src, pockets, d.side)
    local it = fromCid and I.atSlot(fromCid, U.toInteger(d.slot) or 0)
    if not it then I.fail('empty') end
    return I.Drops.put(src, fromCid, it.slot, d.half and half(it.amount) or nil)
end

function Actions.split(src, s, pockets, d)
    local cid = resolve(src, pockets, d.side)
    local it = cid and I.atSlot(cid, U.toInteger(d.slot) or 0)
    if not it or it.amount < 2 then I.fail('amount') end
    local slots = I.capacity(I.container(cid))
    local taken = {}
    for _, x in ipairs(I.items(cid)) do taken[x.slot] = true end
    for n = 1, slots do
        if not taken[n] then return I.move(src, cid, it.slot, cid, n, half(it.amount), 'split') end
    end
    I.fail('full')
end

function Actions.use(src, s, pockets, d)
    local cid = resolve(src, pockets, d.side)
    local it = cid and I.atSlot(cid, U.toInteger(d.slot) or 0)
    if not it then I.fail('empty') end
    if I.def(it.name).container and cid == pockets then
        Gui.open[src].tab = 'bag:' .. it.id
        return true
    end
    if cid ~= pockets then I.fail('pocketsonly') end
    return I.use(src, it)
end

function Actions.give(src, s, pockets, d)
    local target = LCore.Platform.resolvePlayer(tostring(d.target or ''))
    local it = I.atSlot(pockets, U.toInteger(d.slot) or 0)
    if not it then I.fail('empty') end
    return I.give(src, s, target, it.slot, U.toInteger(d.amount))
end

function Actions.tab(src, s, pockets, d)
    Gui.open[src].tab = tostring(d.id or 'ground'):sub(1, 32)
    return true
end

-- Hands (part of) a pocket slot to a nearby player. Inside I.atomic.
function I.give(src, s, target, slot, amount)
    if target == src then I.fail('selfgive') end
    local ts = target and LCore.Sessions.get(target)
    if not ts or not ts.character then I.fail('noplayer') end
    if not LCore.Players.inRange(src, target, cfg().giveRadius) then I.fail('toofar') end
    local theirs = I.pockets(ts.character.id).id
    local good, res = pcall(I.move, src, I.pockets(s.character.id).id, slot, theirs, nil, amount, 'give',
        'give to ' .. ts.character.id)
    if not good then
        local a = DB.parseAbort(res)
        if a and (a.code == 'full' or a.code == 'too_heavy') then I.fail('theycant') end
        error(res, 0)
    end
    local cash = res.name == cfg().cashItem
    local what = I.Chat.moved(res)
    DB.afterCommit(function()
        LCore.Notify.tip(src, ('You gave %s to %s.'):format(what, ts.character.fullName), cash and 'pay' or 'remove')
        LCore.Notify.tip(target, ('%s gave you %s.'):format(s.character.fullName, what), cash and 'money' or 'add')
        LCore.Hooks.emit('inventory:given', src, target, res.name, res.amount)
    end)
    return res
end

function Gui.start()
    LCore.RPC.register('inventory:open', { stage = 'playing', rate = { max = 10, per = 10000 },
        schema = { tab = { type = 'string', max = 32, optional = true } } }, function(src, session, p)
        local pockets = I.pockets(session.character.id).id
        if I.mode(session) ~= 'gui' then
            I.Chat.container(src, pockets, 'Pockets')
            return err('chat', 'Your inventory shows in chat (/invmode gui to change).')
        end
        Gui.open[src] = { tab = p.tab or (Gui.open[src] and Gui.open[src].tab) or 'ground' }
        return ok(Gui.view(src))
    end)

    LCore.RPC.register('inventory:close', { stage = 'playing' }, function(src)
        Gui.open[src] = nil
        return ok()
    end)

    LCore.RPC.register('inventory:action', {
        stage = 'playing', rate = { max = 20, per = 5000 },
        schema = {
            action = { type = 'string', max = 12 },
            side = { type = 'string', max = 1, optional = true },
            slot = { type = 'integer', optional = true },
            fromSide = { type = 'string', max = 1, optional = true },
            fromSlot = { type = 'integer', optional = true },
            toSide = { type = 'string', max = 1, optional = true },
            toSlot = { type = 'integer', optional = true },
            half = { type = 'boolean', optional = true },
            target = { type = 'integer', optional = true },
            amount = { type = 'integer', optional = true },
            id = { type = 'string', max = 32, optional = true },
        },
    }, function(src, session, p)
        local fn = Actions[p.action]
        if not fn or not Gui.open[src] then return err('closed', 'The inventory is closed.') end
        if p.action ~= 'tab' then
            local can, why = LCore.canAct(src, 'inventory', { action = p.action })
            if not can then
                LCore.Notify.tip(src, why or I.message('cantact'), 'error')
                return ok(Gui.view(src))
            end
        end
        local pockets = I.pockets(session.character.id).id
        local r = I.atomic(fn, src, session, pockets, p)
        if not r.ok then LCore.Notify.tip(src, r.message, 'error') end
        if r.ok and p.action == 'drop' then
            DB.afterCommit(function() Gui.refreshNear(src) end)
        end
        return ok(Gui.view(src))
    end)

    LCore.Hooks.on('character:unloaded', function(src)
        if Gui.open[src] then
            Gui.open[src] = nil
            LCore.RPC.push(src, 'inventory:close', {})
        end
    end)
    AddEventHandler('playerDropped', function() Gui.open[tonumber(source)] = nil end)
end
