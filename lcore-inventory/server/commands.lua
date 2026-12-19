-- Inventory commands, for chat mode and for anyone who prefers typing. Based on Dashing's
-- dashing_inventory (server/commands.lua), used with his permission.

local I = LCore.Inventory
local DB, U = LCore.DB, LCore.Util

local Cmd = {}
I.Commands = Cmd

local function cfg() return LCore.Config.Inventory end

-- 'gui' or 'chat', per account.
function I.mode(session)
    local m = session and session.accountId and DB.value('SELECT mode FROM lcore_inventory_settings WHERE account_id = ?',
        { session.accountId }, 'mode')
    return m or cfg().defaultMode
end

function I.setMode(accountId, mode)
    local n = DB.exec('UPDATE lcore_inventory_settings SET mode = ? WHERE account_id = ?', { mode, accountId }).affectedRows
    if n == 0 then DB.exec('INSERT INTO lcore_inventory_settings (account_id, mode) VALUES (?, ?)', { accountId, mode }) end
end

-- Player chosen with /open: { kind = 'bag'|'drop', cid, item }.
local openWith = {}
Cmd.openWith = openWith

local function pocketsOf(session) return I.pockets(session.character.id).id end

local function bagAt(pockets, slot)
    local it = slot and I.atSlot(pockets, slot)
    if not it then I.fail('empty') end
    if not I.def(it.name).container then I.fail('notbag') end
    return it, I.ensure('item', it.id).id
end

local function opened(src, pockets)
    local o = openWith[src]
    if not o then I.fail('nothing', 'Nothing is open. Use /open <slot> or /open drop.') end
    if o.kind == 'bag' then
        local it = I.item(o.item)
        if not it or it.container_id ~= pockets then
            openWith[src] = nil
            I.fail('gone', "That bag isn't in your pockets any more.")
        end
    else
        local c = I.container(o.cid)
        if not c or not I.Drops.inReach(src, c) then
            openWith[src] = nil
            I.fail('far')
        end
    end
    return o
end

-- Each command runs in one I.atomic; an abort becomes an error tip.
local function command(name, opts, fn)
    opts.console = false
    opts.stage = 'playing'
    LCore.Commands.register(name, opts, function(src, args, raw, session)
        local r = I.atomic(fn, src, args, session)
        if not r.ok then
            LCore.Notify.tip(src, r.message, 'error')
            return
        end
        if type(r.data) == 'table' and r.data.tip then LCore.Notify.tip(src, r.data.tip, r.data.kind or 'info') end
        if r.data ~= nil and r.data ~= true and type(r.data) == 'string' then return r.data end
    end)
end

function Cmd.start()
    local P = cfg().pockets.slots
    local function slot(name, max) return { name = name or 'slot', type = 'integer', min = 1, max = max } end
    local amount = { name = 'amount', type = 'integer', optional = true, min = 1 }

    command('inventory', { help = 'Open your inventory (or press ' .. cfg().key .. ')' }, function(src, _, session)
        if I.mode(session) == 'gui' then
            DB.afterCommit(function() LCore.RPC.push(src, 'inventory:openRequest', {}) end)
            return true
        end
        I.Chat.container(src, pocketsOf(session), 'Pockets')
        return true
    end)

    command('inv', { help = 'List your pockets, or the bag in a slot', args = { { name = 'slot', type = 'integer', optional = true, min = 1, max = P } } },
        function(src, a, session)
            local pockets = pocketsOf(session)
            if a.slot then
                local it, cid = bagAt(pockets, a.slot)
                I.Chat.container(src, cid, I.def(it.name).label)
            else
                I.Chat.container(src, pockets, 'Pockets')
            end
            return true
        end)

    command('invmode', { help = 'Show the inventory as a window or in chat',
        args = { { name = 'mode', type = 'choice', choices = { 'gui', 'chat' }, optional = true } } }, function(src, a, session)
        if not a.mode then
            return { tip = ('Inventory mode: %s. Use /invmode gui or /invmode chat.'):format(I.mode(session)) }
        end
        I.setMode(session.accountId, a.mode)
        return { tip = 'Inventory mode set to ' .. a.mode .. '.' }
    end)

    command('use', { act = 'inventory', throttle = 300, help = 'Use the item in a pocket slot', args = { slot('slot', P) } },
        function(src, a, session)
            local it = I.atSlot(pocketsOf(session), a.slot)
            if not it then I.fail('empty') end
            local res = I.use(src, it)
            if res.bag then I.Chat.container(src, I.ensure('item', it.id).id, I.def(it.name).label) end
            return true
        end)

    command('move', { act = 'inventory', throttle = 300, help = 'Move, split, stack or swap pocket slots',
        args = { slot('from', P), slot('to', P), amount } }, function(src, a, session)
        local pockets = pocketsOf(session)
        local res = I.move(src, pockets, a.from, pockets, a.to, a.amount)
        return { tip = ('Moved %s to slot %d.'):format(I.Chat.moved(res), res.slot) }
    end)

    command('drop', { act = 'inventory', throttle = 300, help = 'Drop a pocket slot on the ground', args = { slot('slot', P), amount } },
        function(src, a, session)
            local res = I.Drops.put(src, pocketsOf(session), a.slot, a.amount)
            DB.afterCommit(function() I.Gui.refreshNear(src) end)
            return { tip = ('You dropped %s.'):format(I.Chat.moved(res)), kind = 'remove' }
        end)

    command('equip', { act = 'inventory', throttle = 500, help = 'Equip a weapon from a slot, or put it away',
        args = { { name = 'slot', type = 'integer', optional = true, min = 1, max = P } } }, function(src, a, session)
        if not a.slot then
            if not I.Weapons.of(src) then I.fail('noweapon', 'You have nothing equipped.') end
            I.Weapons.unequip(src, 'command')
            return true
        end
        local it = I.atSlot(pocketsOf(session), a.slot)
        if not it then I.fail('empty') end
        if not I.def(it.name).weapon then I.fail('notgun', "That isn't a weapon.") end
        I.use(src, it)
        return true
    end)

    command('unload', { act = 'inventory', throttle = 300, help = 'Take the rounds out of a gun', args = { slot('slot', P) } },
        function(src, a, session)
            local n = I.Weapons.unload(pocketsOf(session), a.slot)
            return { tip = ('Unloaded %d rounds.'):format(n), kind = 'add' }
        end)

    command('give', { act = 'inventory', throttle = 300, help = 'Hand a pocket slot to a nearby player',
        args = { { name = 'target', type = 'player' }, slot('slot', P), amount } }, function(src, a, session)
        I.give(src, session, a.target, a.slot, a.amount)
        return true
    end)

    command('open', { act = 'inventory', usage = '/open <slot|drop>', help = 'Open a bag or the pile on the ground',
        args = { { name = 'what', type = 'string', max = 8 } } }, function(src, a, session)
        local pockets = pocketsOf(session)
        if a.what:lower() == 'drop' then
            local drop = I.Drops.nearest(src)
            if not drop then I.fail('nothing', "There's nothing on the ground here.") end
            openWith[src] = { kind = 'drop', cid = drop.id }
            I.Chat.container(src, drop.id, 'Ground')
            return true
        end
        local n = U.toInteger(a.what)
        if not n or n < 1 or n > P then I.fail('usage', 'Use: /open <slot|drop>') end
        local it, cid = bagAt(pockets, n)
        openWith[src] = { kind = 'bag', cid = cid, item = it.id }
        I.Chat.container(src, cid, I.def(it.name).label)
        return true
    end)

    command('put', { act = 'inventory', throttle = 300, help = 'Put a pocket slot into what /open opened', args = { slot('slot', P), amount } },
        function(src, a, session)
            local pockets = pocketsOf(session)
            local o = opened(src, pockets)
            local res = I.move(src, pockets, a.slot, o.cid, nil, a.amount, o.kind == 'drop' and 'drop' or 'move')
            if o.kind == 'drop' then
                I.Drops.touchExpiry(o.cid)
                DB.afterCommit(function() I.Drops.sync() I.Gui.refreshNear(src) end)
            end
            return { tip = ('Put %s away.'):format(I.Chat.moved(res)), kind = o.kind == 'drop' and 'remove' or 'info' }
        end)

    command('take', { act = 'inventory', throttle = 300, help = 'Take a slot out of what /open opened', args = { slot('slot'), amount } },
        function(src, a, session)
            local pockets = pocketsOf(session)
            local o = opened(src, pockets)
            local res = I.move(src, o.cid, a.slot, pockets, nil, a.amount, o.kind == 'drop' and 'pickup' or 'move')
            if o.kind == 'drop' then
                I.Drops.cleanIfEmpty(o.cid)
                DB.afterCommit(function() I.Drops.sync() I.Gui.refreshNear(src) end)
            end
            return { tip = ('Took %s.'):format(I.Chat.moved(res)), kind = 'add' }
        end)

    command('pickup', { act = 'inventory', throttle = 300, help = 'Pick up everything on the ground near you' }, function(src, _, session)
        local pockets = pocketsOf(session)
        local drop = I.Drops.nearest(src)
        if not drop then I.fail('nothing', "There's nothing on the ground here.") end
        local got, left = {}, 0
        for _, it in ipairs(I.items(drop.id)) do
            local r = I.atomic(I.move, src, drop.id, it.slot, pockets, nil, nil, 'pickup')
            if r.ok then got[#got + 1] = I.Chat.moved(r.data) end
            if not r.ok or r.data.amount ~= it.amount then left = left + 1 end
        end
        I.Drops.cleanIfEmpty(drop.id)
        DB.afterCommit(function()
            I.Drops.sync()
            I.Gui.refreshNear(src)
            if left > 0 then
                LCore.Notify.tip(src, ("You couldn't carry %d more item(s). /open drop to see them."):format(left), 'error')
            end
        end)
        if #got == 0 then I.fail('full', "You can't carry any of it.") end
        return { tip = 'You picked up ' .. table.concat(got, ', ') .. '.', kind = 'add' }
    end)

    LCore.Commands.register('weaponprobe', {
        perm = 'dev.tools', console = false, stage = 'playing',
        usage = '/weaponprobe [check|give|away] [WEAPONSPEC_...]',
        help = 'Developer: what the weapon natives do on this client',
        args = {
            { name = 'mode', type = 'choice', optional = true, default = 'check', choices = { 'check', 'give', 'away' } },
            { name = 'spec', type = 'string', optional = true, default = 'WEAPONSPEC_PISTOL_CIVILIAN_DEFAULT', max = 64 },
        },
    }, function(src, a)
        I.Weapons.ask(src, 'inventory:probe', { mode = a.mode, spec = a.spec }, function(data)
            if type(data) ~= 'table' then return LCore.Notify.tip(src, 'The probe did not answer.', 'error') end
            I.Chat.send(src, ('Weapon probe (%s %s):'):format(a.mode, a.spec), cfg().chat.head)
            for _, line in ipairs(data) do I.Chat.send(src, tostring(line)) end
        end)
    end)

    LCore.Hooks.on('character:unloaded', function(src) openWith[src] = nil end)
    AddEventHandler('playerDropped', function() openWith[tonumber(source)] = nil end)
end
