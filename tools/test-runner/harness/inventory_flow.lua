-- lcore-inventory with players connected: the window and its actions, chat mode and the
-- commands, giving, dropping and picking up, cash and /pay, the hotbar and weapons (the
-- client's equip answers). Runs in lcore-core, only in the offline harness.

LCore.Tests.suite('inventory flow (harness)', function(t)
    local H = Harness
    local letters = LCore.Tests.helpers.letters
    local I = H.env('lcore-inventory').LCore.Inventory
    local icfg = H.env('lcore-inventory').LCore.Config.Inventory
    local economy = exports['lcore-economy']

    local P1, P2 = 61, 62
    local password = 'Invent1234pass'
    local users = { [P1] = 'if_a' .. letters(6), [P2] = 'if_b' .. letters(6) }
    local chars = {}

    H.connect(P1, 'InvOne', 'license:inv00061')
    H.connect(P2, 'InvTwo', 'license:inv00062')

    t.cleanup(function()
        for _, src in ipairs({ P1, P2 }) do H.disconnect(src) end
        for _, src in ipairs({ P1, P2 }) do
            local acc = LCore.DB.single('SELECT id FROM lcore_core_accounts WHERE username = ?', { users[src] })
            if acc then
                for _, ch in ipairs(LCore.DB.select('SELECT id FROM lcore_core_characters WHERE account_id = ?', { acc.id })) do
                    I.atomic(function()
                        local c = I.find('character', ch.id)
                        if c then I.purgeContainer(c.id) end
                    end)
                    LCore.DB.exec('DELETE FROM lcore_economy_money WHERE character_id = ?', { ch.id })
                    LCore.DB.exec('DELETE FROM lcore_economy_ledger WHERE character_id = ?', { ch.id })
                end
                LCore.DB.exec('DELETE FROM lcore_inventory_settings WHERE account_id = ?', { acc.id })
                LCore.DB.exec('DELETE FROM lcore_core_characters WHERE account_id = ?', { acc.id })
                LCore.DB.exec('DELETE FROM lcore_core_accounts WHERE id = ?', { acc.id })
            end
        end
        I.Drops.purge()
    end)

    local function settle() for _ = 1, 4 do Wait(0) end end
    local function lastChat(src) local l = H.chatLines(src) return l[#l] or '' end
    local function tips(src)
        local out = {}
        for _, e in ipairs(H.eventsFor(src, 'lcore-ui:notify')) do
            if e.args[1] == 'tip' then out[#out + 1] = e.args[2] end
        end
        return out
    end
    local function lastTip(src)
        local l = tips(src)
        local tip = l[#l]
        return type(tip) == 'table' and (tip.text or tip.message) or tostring(tip or '')
    end
    local function at(src, x, y)
        H.positions[src] = { x = x, y = y, z = 10.0 }
        Wait(3000)
        return H.rpc(src, 'characters:position', { x = x, y = y, z = 10.0, heading = 0.0 })
    end
    local function pockets(src) return I.pockets(chars[src]).id end
    local function slot(src, n) return I.atSlot(pockets(src), n) end
    local function find(src, name)
        for _, it in ipairs(I.items(pockets(src))) do if it.name == name then return it end end
    end
    local function act(src, p) return H.rpc(src, 'inventory:action', p) end
    local function answer(src, name, data)
        local asks = H.eventsFor(src, 'lcore-core:ask')
        for i = #asks, 1, -1 do
            if asks[i].args[2] == name then
                H.fire('lcore-core:answer', src, asks[i].args[1], { ok = true, data = data })
                settle()
                return asks[i].args[3]
            end
        end
    end

    t.test('new characters start with the starter items and their cash in the pockets', function(a)
        for _, src in ipairs({ P1, P2 }) do
            a.ok(H.rpc(src, 'session:ready', {}))
            a.ok(H.rpc(src, 'auth:register', { username = users[src], password = password }))
            local r = a.ok(H.rpc(src, 'characters:create', {
                firstName = 'If' .. letters(6), lastName = 'Pockets', age = 30, sex = 'male',
                backstory = 'Carries everything in his jacket and never loses a thing.',
            }))
            chars[src] = r.character.id
            a.ok(H.rpc(src, 'characters:select', { id = chars[src] }))
            settle()
        end
        local cash = find(P1, icfg.cashItem)
        a.truthy(cash, 'cash is a pocket item')
        a.eq(cash.amount, a.ok(economy:getBalance(chars[P1])).cash)
        a.truthy(find(P1, 'phone'), 'starter phone')
        a.eq(#H.pushes(P1, 'inventory:drops'), 1, 'ground piles sent on load')
    end)

    t.test('the window opens with pockets and the ground; moves and splits answer with the view', function(a)
        local v = a.ok(H.rpc(P1, 'inventory:open', {}))
        a.eq(v.left.title, 'Pockets')
        a.eq(v.left.slots, icfg.pockets.slots)
        a.eq(v.right.id, 'ground')
        a.eq(#v.right.items, 0)
        a.ok(I.addItem(chars[P1], 'water', 4, 'test'))
        local water = find(P1, 'water')
        local had = water.amount
        local free = icfg.pockets.slots
        v = a.ok(act(P1, { action = 'split', side = 'l', slot = water.slot }))
        a.eq(slot(P1, water.slot).amount, had - math.floor(had / 2), 'half stays')
        v = a.ok(act(P1, { action = 'move', fromSide = 'l', fromSlot = water.slot, toSide = 'l', toSlot = free }))
        a.eq(slot(P1, free).name, 'water')
        local shown
        for _, it in ipairs(v.left.items) do if it.slot == free then shown = it end end
        a.truthy(shown and shown.detail:find('kg', 1, true), 'the view carries details')
        H.clearEvents()
        act(P1, { action = 'move', fromSide = 'l', fromSlot = 9, toSide = 'l', toSlot = 8 })
        a.truthy(lastTip(P1) ~= '', 'a failed move tips the reason')
        a.fails(H.rpc(P2, 'inventory:action', { action = 'move', fromSide = 'l', fromSlot = 1, toSide = 'l', toSlot = 2 }), 'closed')
    end)

    t.test('dropping makes a pile others can see and take from', function(a)
        at(P1, 300.0, 300.0)
        at(P2, 301.0, 300.0)
        H.clearEvents()
        local water = find(P1, 'water')
        local before = I.countOf(chars[P1], 'water')
        local theirs = I.countOf(chars[P2], 'water')
        a.ok(act(P1, { action = 'drop', side = 'l', slot = water.slot }))
        settle()
        a.eq(I.countOf(chars[P1], 'water'), before - water.amount)
        local list = H.pushes(P2, 'inventory:drops')
        a.truthy(#list >= 1 and #list[#list].list == 1, 'the pile is sent to everyone')
        local v = a.ok(H.rpc(P2, 'inventory:open', {}))
        a.eq(v.right.items[1].name, 'water')
        a.ok(act(P2, { action = 'move', fromSide = 'r', fromSlot = 1, toSide = 'l' }))
        a.eq(I.countOf(chars[P2], 'water'), theirs + water.amount)
        a.eq(I.Drops.count(), 0, 'the empty pile is gone')
    end)

    t.test('giving hands a slot to a nearby player only', function(a)
        a.ok(I.addItem(chars[P1], 'lighter', 1, 'test'))
        local lighter = find(P1, 'lighter')
        H.clearEvents()
        a.ok(act(P1, { action = 'give', slot = lighter.slot, target = P2 }))
        settle()
        a.eq(I.countOf(chars[P2], 'lighter'), 1)
        a.truthy(lastTip(P2):find('gave you', 1, true), 'the other player is told')
        at(P2, 400.0, 400.0)
        a.ok(I.addItem(chars[P1], 'lighter', 1, 'test'))
        H.clearEvents()
        act(P1, { action = 'give', slot = find(P1, 'lighter').slot, target = P2 })
        a.eq(I.countOf(chars[P1], 'lighter'), 1, 'too far: nothing moved')
        a.truthy(lastTip(P1) ~= '')
        at(P2, 301.0, 300.0)
    end)

    t.test('/pay moves the cash item; the HUD hears about it', function(a)
        local c1, c2 = I.getCash(chars[P1]), I.getCash(chars[P2])
        H.clearEvents()
        H.command(P1, 'pay ' .. P2 .. ' 75')
        settle()
        a.eq(I.getCash(chars[P1]), c1 - 75)
        a.eq(I.getCash(chars[P2]), c2 + 75)
        local hud = H.pushes(P2, 'hud:update')
        a.eq(hud[#hud] and hud[#hud].cash, c2 + 75)
        H.command(P1, 'pay ' .. P2 .. ' ' .. (c1 + 1000))
        settle()
        a.eq(I.getCash(chars[P1]), c1 - 75, 'cannot pay more than is carried')
    end)

    t.test('chat mode: /inventory lists in chat, /use and /drop work by slot', function(a)
        H.command(P1, 'invmode chat')
        settle()
        H.clearEvents()
        a.fails(H.rpc(P1, 'inventory:open', {}), 'chat')
        a.truthy(#H.chatLines(P1) >= 2, 'pockets listed in chat')
        Wait(2000)
        H.clearEvents()
        H.command(P1, 'inventory')
        settle()
        a.eq(#H.pushes(P1, 'inventory:openRequest'), 0, 'no window in chat mode')
        a.ok(I.addItem(chars[P1], 'bread', 1, 'test'))
        local bread = find(P1, 'bread')
        Wait(2000)
        H.command(P1, 'use ' .. bread.slot)
        Wait(H.env('lcore-inventory').LCore.Config.Items.bread.useTime + 1500)
        a.eq(I.countOf(chars[P1], 'bread'), 0, 'eaten after the bar')
        H.command(P1, 'invmode gui')
        settle()
        Wait(2000)
        H.clearEvents()
        H.command(P1, 'inventory')
        settle()
        a.eq(#H.pushes(P1, 'inventory:openRequest'), 1)
    end)

    t.test('weapons: equipping asks the game; putting away saves the rounds left', function(a)
        a.ok(I.addItem(chars[P1], 'pistol', 1, 'test'))
        a.ok(I.addItem(chars[P1], 'ammo_pistol', 30, 'test'))
        local gun = find(P1, 'pistol')
        H.clearEvents()
        a.ok(H.rpc(P1, 'inventory:use', { slot = gun.slot }))
        settle()
        local asked = answer(P1, 'inventory:equip', { given = true })
        a.truthy(asked and asked.spec == H.env('lcore-inventory').LCore.Config.Items.pistol.weapon, 'asked to give the pistol')
        a.eq(asked.ammo, 30, 'loaded from the ammo in the pockets')
        a.eq(I.countOf(chars[P1], 'ammo_pistol'), 0)
        a.truthy(I.Weapons.isEquipped(gun.id))
        Wait(1000)
        H.clearEvents()
        a.ok(H.rpc(P1, 'inventory:use', { slot = gun.slot }))
        settle()
        answer(P1, 'inventory:unequip', { rounds = 12 })
        Wait(100)
        a.falsy(I.Weapons.isEquipped(gun.id))
        a.eq(I.item(gun.id).metadata.ammo, 12, 'rounds left saved on the gun')
        -- The game refusing: nothing stays equipped.
        Wait(1000)
        H.clearEvents()
        a.ok(H.rpc(P1, 'inventory:use', { slot = gun.slot }))
        settle()
        answer(P1, 'inventory:equip', { given = false, why = 'no native' })
        a.falsy(I.Weapons.isEquipped(gun.id))
    end)

    t.test('hotbar keys use the first pocket slots', function(a)
        I.atomic(function()
            for _, it in ipairs(I.items(pockets(P2))) do I.take(it, it.amount, 'test') end
        end)
        a.ok(I.addItem(chars[P2], 'bandage', 1, 'test'))
        a.eq(find(P2, 'bandage').slot, 1)
        a.fails(H.rpc(P2, 'inventory:hotbar', { slot = 3 }), 'empty')
        a.fails(H.rpc(P2, 'inventory:hotbar', { slot = icfg.hotbar + 1 }), 'slot')
        Wait(400)
        local r = a.ok(H.rpc(P2, 'inventory:hotbar', { slot = 1 }))
        a.truthy(r.started, 'a timed use')
        Wait(400)
        a.fails(H.rpc(P2, 'inventory:hotbar', { slot = 1 }), 'cantact', 'not while using something')
    end)
end)
