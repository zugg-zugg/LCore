-- lcore-inventory without players: slots, stacking, weight, moving, bags, serials, cash,
-- starter items, staff tools, container types and expiry.

LCore.Tests.suite('inventory', function(t)
    local I = LCore.Inventory
    local H = LCore.Tests.helpers
    local DB = LCore.DB
    local cfg = LCore.Config.Inventory

    local alice = H.makeCharacter()
    local bob = H.makeCharacter()
    local carol = H.makeCharacter()
    t.cleanup(function() H.destroy(alice) H.destroy(bob) H.destroy(carol) end)

    local function pockets(f) return I.find('character', f.characterId).id end
    local function slots(f)
        local out = {}
        for _, it in ipairs(I.items(pockets(f))) do out[it.slot] = it end
        return out
    end
    local function run(fn, ...) return I.atomic(fn, ...) end
    local function empty(f)
        run(function()
            for _, it in ipairs(I.items(pockets(f))) do I.take(it, it.amount, 'test:empty') end
        end)
    end

    t.test('item names are checked against the registry', function(a)
        a.ok(I.itemName('bread'))
        a.fails(I.itemName('nope'), 'unknown_item')
        a.fails(I.itemName("bread' OR 1=1"), 'invalid_item')
    end)

    t.test('new characters get the starter items and starting cash', function(a)
        for _, e in ipairs(cfg.starter.items) do
            a.eq(I.countOf(alice.characterId, e[1]), e[2], e[1])
        end
        local start = LCore.use('lcore-economy').getBalance(alice.characterId).data.cash
        a.eq(I.getCash(alice.characterId), start, 'economy cash is the cash item')
        a.truthy(start > 0)
    end)

    t.test('adding stacks into slots; removing takes from the last slots', function(a)
        empty(alice)
        local id = alice.characterId
        a.eq(a.ok(I.addItem(id, 'bread', 25, 'test')).count, 25)
        local s = slots(alice)
        a.eq(s[1].amount, 20, 'a full stack')
        a.eq(s[2].amount, 5)
        a.eq(a.ok(I.addItem(id, 'bread', 3, 'test')).count, 28)
        a.eq(slots(alice)[2].amount, 8, 'tops up the open stack first')
        a.eq(a.ok(I.removeItem(id, 'bread', 10, 'test')).count, 18)
        a.eq(slots(alice)[2], nil, 'the last stack went first')
        a.fails(I.removeItem(id, 'bread', 19, 'test'), 'not_enough_items')
        a.eq(I.countOf(id, 'bread'), 18, 'a failed removal changed nothing')
        a.fails(I.addItem(id, 'unicorn', 1, 'test'), 'unknown_item')
        a.fails(I.addItem(id, 'bread', -1, 'test'), 'invalid_count')
        a.fails(I.addItem(999999999, 'bread', 1, 'test'), 'unknown_character')
        a.ok(I.addItem(id, 'phone', 2, 'test'))
        local phones = 0
        for _, it in pairs(slots(alice)) do if it.name == 'phone' then phones = phones + 1 end end
        a.eq(phones, 2, 'unique items never stack')
    end)

    t.test('weight and slot limits', function(a)
        empty(alice)
        local saved = cfg.pockets.weight
        cfg.pockets.weight = 3000
        a.fails(I.addItem(alice.characterId, 'repairkit', 2, 'test'), 'too_heavy')
        cfg.pockets.weight = saved
        a.eq(I.countOf(alice.characterId, 'repairkit'), 0)
        a.ok(I.addItem(alice.characterId, 'phone', cfg.pockets.slots, 'test'))
        a.fails(I.addItem(alice.characterId, 'lighter', 1, 'test'), 'full')
        empty(alice)
    end)

    t.test('moving: to an empty slot, splitting, merging, swapping', function(a)
        empty(alice)
        local cid = pockets(alice)
        I.addItem(alice.characterId, 'water', 6, 'test')
        I.addItem(alice.characterId, 'lighter', 1, 'test')
        a.ok(run(I.move, 0, cid, 1, cid, 5, 2))
        local s = slots(alice)
        a.eq(s[1].amount, 4)
        a.eq(s[5].amount, 2, 'split off two')
        a.ok(run(I.move, 0, cid, 5, cid, 1))
        a.eq(slots(alice)[1].amount, 6, 'merged back')
        a.eq(slots(alice)[5], nil)
        a.ok(run(I.move, 0, cid, 1, cid, 2))
        s = slots(alice)
        a.eq(s[1].name, 'lighter', 'swapped')
        a.eq(s[2].name, 'water')
        a.fails(run(I.move, 0, cid, 2, cid, 1, 3), 'swap')
        a.fails(run(I.move, 0, cid, 2, cid, 2), 'same')
        a.fails(run(I.move, 0, cid, 9, cid, 3), 'empty')
        a.fails(run(I.move, 0, cid, 2, cid, cfg.pockets.slots + 1), 'slot')
    end)

    t.test('bags: hold items, weigh on the pockets, never inside themselves, go with their contents', function(a)
        empty(alice)
        local cid = pockets(alice)
        I.addItem(alice.characterId, 'backpack', 1, 'test')
        I.addItem(alice.characterId, 'water', 4, 'test')
        local bag = slots(alice)[1]
        local inner = run(function() return I.ensure('item', bag.id).id end).data
        a.ok(run(I.move, 0, cid, 2, inner, nil, 3))
        a.eq(I.count(inner, 'water'), 3)
        a.eq(I.countOf(alice.characterId, 'water'), 1, 'pocket count is the pockets only')
        a.eq(I.weight(cid), 800 + 4 * 500, 'the bag and what is in it count')
        a.fails(run(I.move, 0, cid, 1, inner), 'self')
        I.addItem(alice.characterId, 'duffel', 1, 'test')
        local duffel = slots(alice)[3]
        local dcid = run(function() return I.ensure('item', duffel.id).id end).data
        a.ok(run(I.move, 0, cid, 1, dcid))
        a.fails(run(I.move, 0, dcid, 1, inner), 'self', 'a bag inside the bag it holds')
        run(function() I.take(I.item(duffel.id), 1, 'test') end)
        a.eq(I.container(dcid), nil, 'removing a bag removes its container')
        a.eq(I.container(inner), nil, 'and every bag inside it')
    end)

    t.test('serials: weapons get one and keep it when handed over', function(a)
        empty(alice)
        empty(bob)
        I.addItem(alice.characterId, 'pistol', 1, 'test')
        local gun = slots(alice)[1]
        a.truthy(gun.metadata and gun.metadata.serial and #gun.metadata.serial == 6)
        a.ok(I.transferItem(alice.characterId, bob.characterId, 'pistol', 1, 'test'))
        a.eq(slots(bob)[1].metadata.serial, gun.metadata.serial)
        a.eq(I.countOf(alice.characterId, 'pistol'), 0)
    end)

    t.test('cash is an item, counted by lcore-economy, with ledger rows', function(a)
        local E = LCore.use('lcore-economy')
        local id = carol.characterId
        local c0 = I.getCash(id)
        a.ok(E.addMoney(id, 'cash', 250, 'test:cash'))
        a.eq(I.getCash(id), c0 + 250)
        a.eq(E.getBalance(id).data.cash, c0 + 250)
        a.fails(E.removeMoney(id, 'cash', c0 + 251, 'test:cash'), 'insufficient_funds')
        a.ok(E.deposit(id, 100))
        a.eq(I.getCash(id), c0 + 150)
        local row = DB.single("SELECT * FROM lcore_economy_ledger WHERE character_id = ? AND kind = 'money' AND subject = 'cash' ORDER BY id DESC", { id })
        a.eq(tonumber(row.delta), -100)
        a.eq(tonumber(row.balance_after), c0 + 150)
        -- Cash given to another character moves the item.
        a.ok(E.transfer(id, bob.characterId, 50, 'test:pay', 'cash', 'cash'))
        a.eq(I.getCash(id), c0 + 100)
    end)

    t.test('hooks fire after commit, not on rollback', function(a)
        local seen = {}
        local hook = LCore.Hooks.on('item:changed', function(charId, item, delta, now)
            if charId == carol.characterId then seen[#seen + 1] = { item = item, delta = delta, now = now } end
        end)
        local money = {}
        local hook2 = LCore.Hooks.on('money:changed', function(charId, account, delta)
            if charId == carol.characterId then money[#money + 1] = delta end
        end)
        I.addItem(carol.characterId, 'lighter', 2, 'test')
        I.addCash(carol.characterId, 5, 'test')
        DB.atomic(function()
            I.addItem(carol.characterId, 'lighter', 1, 'test')
            DB.abort('nope', 'rolled back')
        end)
        Wait(0)
        LCore.Hooks.off(hook)
        LCore.Hooks.off(hook2)
        a.eq(#seen, 2)
        a.eq(seen[1].item, 'lighter')
        a.eq(seen[1].now, I.countOf(carol.characterId, 'lighter'))
        a.eq(money[1], 5)
    end)

    t.test('staff: contents, give, clear by kind', function(a)
        empty(bob)
        I.addItem(bob.characterId, 'backpack', 1, 'test')
        I.addItem(bob.characterId, 'knife', 1, 'test')
        I.addCash(bob.characterId, 40, 'test')
        local bag = slots(bob)[1]
        local inner = run(function() return I.ensure('item', bag.id).id end).data
        run(I.addTo, inner, 'ammo_pistol', 10)
        local view = I.Admin.contents(bob.characterId)
        a.eq(view.slotsUsed, 3)
        a.eq(view.cash, 40)
        a.eq(view.slots[1].contents.slots[1].item, 'ammo_pistol', 'what is inside bags')
        a.truthy(a.ok(I.Admin.give(bob.characterId, 'water', 2, 0)).message:find('Water bottle x2', 1, true))
        a.fails(I.Admin.give(bob.characterId, 'nope', 1, 0), 'unknown_item')
        local r = a.ok(I.Admin.clear(bob.characterId, 'weapons', 0))
        a.eq(#r.removed, 2, 'the knife and the ammo inside the bag')
        a.eq(I.countOf(bob.characterId, 'knife'), 0)
        a.eq(I.count(inner, 'ammo_pistol'), 0)
        a.eq(I.countOf(bob.characterId, 'water'), 2, 'items stay')
        a.ok(I.Admin.clear(bob.characterId, 'cash', 0))
        a.eq(I.getCash(bob.characterId), 0)
        a.fails(I.Admin.clear(bob.characterId, 'cars', 0), 'invalid_kind')
        a.truthy(#I.Admin.itemList() >= 10)
    end)

    t.test('other resources: container types and usable items', function(a)
        a.truthy(I.registerType('zt_trunk', { slots = 4, weight = 3000 }, 'zt-test'))
        a.falsy(I.registerType('character', { slots = 4 }, 'zt-test'), 'reserved')
        local c = run(function() return I.ensure('zt_trunk', 'ABC123') end).data
        a.eq(select(1, I.capacity(c)), 4)
        a.ok(run(I.addTo, c.id, 'water', 4))
        a.fails(run(I.addTo, c.id, 'water', 3), 'too_heavy')
        local used = 0
        I.registerUsable('lighter', function(src, session, def, it) used = used + 1 return { message = 'Click.' } end, nil, 'zt-test')
        a.truthy(I.usable.lighter)
        I.removeOwner('zt-test')
        a.eq(I.usable.lighter, nil, 'gone with its resource')
        a.eq(I.types.zt_trunk, nil)
        run(function() I.purgeContainer(c.id) end)
    end)

    t.test('2.0 data move: old item counts and economy cash become pocket slots', function(a)
        local dave = H.makeCharacter()
        local id = dave.characterId
        run(function() I.purgeContainer(I.find('character', id).id) end)
        DB.exec([[CREATE TABLE IF NOT EXISTS lcore_inventory_items (
            character_id INTEGER NOT NULL, item TEXT NOT NULL, count INTEGER NOT NULL,
            PRIMARY KEY (character_id, item))]])
        DB.exec('INSERT INTO lcore_inventory_items (character_id, item, count) VALUES (?, ?, ?)', { id, 'bread', 45 })
        DB.exec('INSERT INTO lcore_inventory_items (character_id, item, count) VALUES (?, ?, ?)', { id, 'phone', 1 })
        DB.exec('UPDATE lcore_economy_money SET cash = 900 WHERE character_id = ?', { id })
        local good, e = DB.atomic(function() I._migrateOld(DB) end)
        local exists = DB.tableExists('lcore_inventory_items')
        local cash = DB.single('SELECT cash FROM lcore_economy_money WHERE character_id = ?', { id })
        local s = slots(dave)
        local got = { bread = I.countOf(id, 'bread'), phone = I.countOf(id, 'phone'), cash = I.getCash(id) }
        H.destroy(dave)
        a.truthy(good, tostring(e))
        a.falsy(exists, 'the old table is dropped')
        a.eq(got.bread, 45)
        a.eq(s[1].amount, 20, 'split into stacks')
        a.eq(got.phone, 1)
        a.eq(got.cash, 900)
        a.eq(tonumber(cash.cash), 0, 'economy cash column zeroed')
    end)

    t.test('expired piles on the ground are removed with what is in them', function(a)
        local c = run(function()
            local d = I.ensure('drop', 'zt-pile', { x = 1.0, y = 2.0, z = 3.0, expires = LCore.Util.now() - 5 })
            I.addTo(d.id, 'bread', 2)
            return d
        end).data
        I.Drops.purge()
        a.eq(I.container(c.id), nil)
        a.eq(#I.items(c.id), 0)
    end)
end)
