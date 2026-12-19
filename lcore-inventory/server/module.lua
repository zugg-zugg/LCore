-- lcore-inventory: slots, weight, bags, ground piles, weapons, cash as an item, a window or
-- chat mode. Based on Dashing's dashing_inventory, used with his permission; the other files
-- in server/ hold the parts (core, weapons, drops, gui, chat, commands, admin).
--
-- Owns lcore_inventory_containers, lcore_inventory_slots and lcore_inventory_settings.
-- The simple API other resources used before (addItem/removeItem/count by character id)
-- still works and acts on the character's pockets.

local I = LCore.Inventory
local DB, U, V = LCore.DB, LCore.Util, LCore.Validate
local ok, err = LCore.ok, LCore.err

local function cfg() return LCore.Config.Inventory end
local CASH_MAX = 10000000

local function resolveCharacter(characterId)
    local id = U.toInteger(characterId)
    if not id or not LCore.Characters.exists(id) then return err('unknown_character', 'Character not found.') end
    return ok(id)
end

local function amountFor(name, n)
    if name == cfg().cashItem then return V.amount(n, CASH_MAX) end
    return V.count(n, cfg().maxPerOperation)
end

-- Character API (pockets) -------------------------------------------------------------------

function I.addItem(characterId, item, count, reason, metadata)
    return I.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local name = DB.must(I.itemName(item))
        local n = DB.must(amountFor(name, count))
        local cid = I.pockets(id).id
        I.addTo(cid, name, n, metadata, reason)
        return ok({ item = name, count = I.count(cid, name) })
    end)
end

function I.removeItem(characterId, item, count, reason)
    return I.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local name = DB.must(I.itemName(item))
        local n = DB.must(amountFor(name, count))
        local cid = I.pockets(id).id
        I.removeFrom(cid, name, n, reason)
        return ok({ item = name, count = I.count(cid, name) })
    end)
end

-- Moves `count` of an item from one character's pockets to another's (keeps serials).
function I.transferItem(fromId, toId, item, count, reason)
    return I.atomic(function()
        local from = DB.must(resolveCharacter(fromId))
        local to = DB.must(resolveCharacter(toId))
        if from == to then I.fail('invalid_target', 'Cannot give items to yourself.') end
        local name = DB.must(I.itemName(item))
        local n = DB.must(amountFor(name, count))
        local a, b = I.pockets(from).id, I.pockets(to).id
        if I.count(a, name) < n then I.fail('not_enough_items', ('Not enough %s.'):format(I.def(name).label)) end
        local left = n
        for _, r in ipairs(DB.select('SELECT slot FROM lcore_inventory_slots WHERE container_id = ? AND item = ? ORDER BY slot DESC', { a, name })) do
            if left < 1 then break end
            local it = I.atSlot(a, U.toInteger(r.slot))
            local moved = I.move(0, a, it.slot, b, nil, math.min(left, it.amount), 'give', reason)
            left = left - moved.amount
        end
        if left > 0 then I.fail('full') end
        return ok({ item = name, count = n })
    end)
end

I.getCount = LCore.guard('inventory', function(characterId, item)
    local r = resolveCharacter(characterId)
    if not r.ok then return r end
    local name = I.itemName(item)
    if not name.ok then return name end
    local c = I.find('character', r.data)
    return ok({ item = name.data, count = c and I.count(c.id, name.data) or 0 })
end)

-- Plain number, 0 on any problem.
function I.countOf(characterId, item)
    local r = I.getCount(characterId, item)
    return r.ok and r.data.count or 0
end

-- Totals by item, for summaries (the window uses the slots).
I.getInventory = LCore.guard('inventory', function(characterId)
    local r = resolveCharacter(characterId)
    if not r.ok then return r end
    local cid = I.pockets(r.data).id
    local totals, order = {}, {}
    for _, it in ipairs(I.items(cid)) do
        if not totals[it.name] then
            local d = I.def(it.name)
            totals[it.name] = { name = it.name, label = d.label, count = 0, weight = d.weight, description = d.description or '',
                usable = (d.consume or d.useText or d.weapon or d.type == 'ammo' or I.usable[it.name]) and true or false }
            order[#order + 1] = it.name
        end
        totals[it.name].count = totals[it.name].count + it.amount
    end
    local list = {}
    for _, name in ipairs(order) do list[#list + 1] = totals[name] end
    local _, maxW = I.capacity(I.container(cid))
    return ok({ items = list, weight = I.weight(cid), maxWeight = maxW, slots = I.items(cid) })
end)

-- Cash (lcore-economy's cash is the cash item in pockets) ---------------------------------

function I.getCash(characterId)
    local c = I.find('character', U.toInteger(characterId))
    return c and I.count(c.id, cfg().cashItem) or 0
end

function I.addCash(characterId, amount, reason, related)
    return I.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local n = DB.must(V.amount(amount, CASH_MAX))
        local cid = I.pockets(id).id
        local good, e = pcall(I.addTo, cid, cfg().cashItem, n, nil, reason, related)
        if not good then
            local a = DB.parseAbort(e)
            if a and (a.code == 'full' or a.code == 'too_heavy') then I.fail('full', 'No room in the pockets for the cash.') end
            error(e, 0)
        end
        return ok({ account = 'cash', balance = I.count(cid, cfg().cashItem) })
    end)
end

function I.removeCash(characterId, amount, reason, related)
    return I.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local n = DB.must(V.amount(amount, CASH_MAX))
        local cid = I.pockets(id).id
        if I.count(cid, cfg().cashItem) < n then I.fail('insufficient_funds', 'Not enough cash.') end
        I.removeFrom(cid, cfg().cashItem, n, reason, related)
        return ok({ account = 'cash', balance = I.count(cid, cfg().cashItem) })
    end)
end

-- Starter items ---------------------------------------------------------------------------

local function giveStarter(character)
    local st = cfg().starter
    if not st or not st.enabled then return end
    local list = {}
    for _, e in ipairs(st.items or {}) do
        list[#list + 1] = { name = e.name or e[1], amount = U.toInteger(e.amount or e[2]) or 1, metadata = e.metadata }
    end
    list = LCore.Hooks.filter('inventory:starterItems', list, character.id) or list
    local cid = I.pockets(character.id).id
    local given, failed = {}, {}
    for _, e in ipairs(list) do
        local r = I.atomic(I.addTo, cid, e.name, e.amount, e.metadata, 'starter')
        if r.ok then given[#given + 1] = ('%s x%d'):format(e.name, e.amount)
        else failed[#failed + 1] = ('%s: %s'):format(tostring(e.name), r.message) end
    end
    if #failed > 0 then LCore.Log.warn('inventory', 'starter items for #%d not all given: %s', character.id, table.concat(failed, ', ')) end
end

-- Data from the old count inventory and lcore-economy's cash column -----------------------

local function migrateOld(db)
    local stacks = {}
    local function place(charId, name, amount)
        local c = db.single("SELECT id FROM lcore_inventory_containers WHERE owner_type = 'character' AND owner_id = ?", { tostring(charId) })
        local cid = c and U.toInteger(c.id) or db.insertRow('lcore_inventory_containers',
            { owner_type = 'character', owner_id = tostring(charId), created_at = U.now() })
        local d = LCore.Config.Items[name]
        local stack = d and d.stack or amount
        local used = {}
        for _, r in ipairs(db.select('SELECT slot FROM lcore_inventory_slots WHERE container_id = ?', { cid })) do used[U.toInteger(r.slot)] = true end
        local slot = 1
        while amount > 0 do
            while used[slot] do slot = slot + 1 end
            local put = math.min(amount, stack)
            db.insertRow('lcore_inventory_slots', { container_id = cid, slot = slot, item = name, amount = put })
            used[slot] = true
            amount = amount - put
            stacks[#stacks + 1] = slot
        end
    end
    if db.tableExists('lcore_inventory_items') then
        for _, r in ipairs(db.select('SELECT character_id, item, count FROM lcore_inventory_items ORDER BY character_id, item')) do
            place(U.toInteger(r.character_id), r.item, U.toInteger(r.count) or 0)
        end
        db.exec('DROP TABLE lcore_inventory_items')
    end
    if db.tableExists('lcore_economy_money') then
        local cash = LCore.Config.Inventory.cashItem
        for _, r in ipairs(db.select('SELECT character_id, cash FROM lcore_economy_money WHERE cash > 0')) do
            place(U.toInteger(r.character_id), cash, U.toInteger(r.cash))
        end
        db.exec('UPDATE lcore_economy_money SET cash = 0')
    end
    local over = 0
    for _, s in ipairs(stacks) do if s > cfg().pockets.slots then over = over + 1 end end
    if over > 0 then
        LCore.Log.warn('inventory', '%d stacks went past the pocket slots; they show as extra slots until moved out', over)
    end
end
I._migrateOld = migrateOld   -- for the tests

LCore.Modules.register({
    name = 'inventory',
    dependsOn = { 'economy' },
    migrations = {
        {
            version = 1,
            name = 'create_inventory',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_inventory_items (
                    character_id INTEGER NOT NULL,
                    item TEXT NOT NULL,
                    count INTEGER NOT NULL CHECK (count > 0),
                    PRIMARY KEY (character_id, item)
                )]],
            },
        },
        {
            version = 2,
            name = 'slots_containers_cash',
            up = function(db)
                db.exec([[CREATE TABLE IF NOT EXISTS lcore_inventory_containers (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    owner_type VARCHAR(16) NOT NULL,
                    owner_id VARCHAR(64) NOT NULL,
                    slots INTEGER NOT NULL DEFAULT 0,
                    max_weight INTEGER NOT NULL DEFAULT 0,
                    x REAL NOT NULL DEFAULT 0,
                    y REAL NOT NULL DEFAULT 0,
                    z REAL NOT NULL DEFAULT 0,
                    bucket INTEGER NOT NULL DEFAULT 0,
                    expires_at INTEGER NOT NULL DEFAULT 0,
                    created_at INTEGER NOT NULL DEFAULT 0,
                    UNIQUE (owner_type, owner_id)
                )]])
                db.exec([[CREATE TABLE IF NOT EXISTS lcore_inventory_slots (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    container_id INTEGER NOT NULL,
                    slot INTEGER NOT NULL,
                    item VARCHAR(32) NOT NULL,
                    amount INTEGER NOT NULL CHECK (amount > 0),
                    metadata TEXT NULL,
                    UNIQUE (container_id, slot)
                )]])
                db.exec('CREATE INDEX idx_lcore_inventory_slots_item ON lcore_inventory_slots (container_id, item)')
                db.exec([[CREATE TABLE IF NOT EXISTS lcore_inventory_settings (
                    account_id INTEGER PRIMARY KEY,
                    mode VARCHAR(8) NOT NULL
                )]])
                migrateOld(db)
            end,
        },
    },

    onStart = function()
        math.randomseed(os.time())

        LCore.Hooks.on('character:creating', function(character) giveStarter(character) end)

        LCore.Hooks.on('character:deleting', function(character)
            local c = I.find('character', character.id)
            if c then I.purgeContainer(c.id) end
        end)

        LCore.Hooks.on('character:loaded', function(src, character)
            I.atomic(function() I.pockets(character.id) end)
            I.Drops.sync(src)
        end)

        -- Other resources: their usable items and container types go when they stop.
        AddEventHandler('onResourceStop', function(res) I.removeOwner(res) end)

        LCore.RPC.register('inventory:get', { stage = 'playing' }, function(_, session)
            return I.getInventory(session.character.id)
        end)

        -- Use by pocket slot, or by item name (the first slot holding it).
        LCore.RPC.register('inventory:use', {
            stage = 'playing', rate = { max = 6, per = 5000 },
            schema = { slot = { type = 'integer', optional = true }, item = { type = 'string', max = 32, optional = true } },
        }, function(src, session, p)
            local can, why = LCore.canAct(src, 'inventory', { action = 'use' })
            if not can then return err('cantact', why or I.message('cantact')) end
            return I.atomic(function()
                local cid = I.pockets(session.character.id).id
                local it
                if p.slot then
                    it = I.atSlot(cid, p.slot)
                elseif p.item then
                    local r = DB.single('SELECT slot FROM lcore_inventory_slots WHERE container_id = ? AND item = ? ORDER BY slot', { cid, p.item })
                    it = r and I.atSlot(cid, U.toInteger(r.slot))
                end
                if not it then I.fail('empty') end
                return ok(I.use(src, it))
            end)
        end)

        -- Keys 1..hotbar use pocket slots 1..hotbar.
        local lastHotbar = {}
        LCore.RPC.register('inventory:hotbar', { stage = 'playing', schema = { slot = { type = 'integer' } } }, function(src, session, p)
            if p.slot < 1 or p.slot > cfg().hotbar then return err('slot', I.message('slot')) end
            local now = LCore.Platform.timer()
            if lastHotbar[src] and now - lastHotbar[src] < 300 then return err('busy', I.message('busy')) end
            lastHotbar[src] = now
            local can, why = LCore.canAct(src, 'inventory', { action = 'hotbar', slot = p.slot })
            if not can then
                LCore.Notify.tip(src, why or I.message('cantact'), 'error')
                return err('cantact', why)
            end
            local r = I.atomic(function()
                local it = I.atSlot(I.pockets(session.character.id).id, p.slot)
                if not it then I.fail('empty') end
                return ok(I.use(src, it))
            end)
            if not r.ok then LCore.Notify.tip(src, r.message, 'error') end
            return r
        end)
        AddEventHandler('playerDropped', function() lastHotbar[tonumber(source)] = nil end)

        I.Gui.start()
        I.Weapons.start()
        I.Commands.start()

        I._purge = LCore.Timers.interval(cfg().drops.purgeEverySeconds * 1000, function()
            local good, e = pcall(I.Drops.purge)
            if not good then LCore.Log.error('inventory', 'drop purge failed: %s', tostring(e)) end
        end)

        LCore.Hooks.on('devtools:diag', function(lines)
            local usable, types = 0, 0
            for _ in pairs(I.usable) do usable = usable + 1 end
            for _ in pairs(I.types) do types = types + 1 end
            lines[#lines + 1] = ('Inventory: %d ground piles, %d armed, %d usable items, %d container types'):format(
                I.Drops.count(), I.Weapons.count(), usable, types)
            return lines
        end)
    end,

    onStop = function()
        if I._purge then LCore.Timers.clear(I._purge) I._purge = nil end
    end,
})
