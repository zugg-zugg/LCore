-- End-to-end flow through the network layer, as a client would drive it, across every
-- lcore-* resource. Runs in lcore-core; reaches the others through their exports, and reads
-- their config through Harness.env. Only runs in the offline harness (simulated players).

LCore.Tests.suite('net flow (harness)', function(t)
    local H, U = Harness, LCore.Util
    local letters = LCore.Tests.helpers.letters
    local function cfgOf(res) return H.env(res).LCore.Config end
    local economy, inventory, jobs = exports['lcore-economy'], exports['lcore-inventory'], exports['lcore-jobs']
    local username = 'flow_' .. letters(8)
    local password = 'Flow1234pass'
    local first, last = 'Flo' .. letters(5), 'Walker'
    local charId

    H.connect(1, 'PlayerOne', 'license:aaaa1111')
    H.connect(2, 'PlayerTwo', 'license:bbbb2222')
    H.connect(3, 'PlayerThree', 'license:cccc3333')

    t.test('new connection starts at the login screen, isolated', function(a)
        local r = a.ok(H.rpc(1, 'session:ready', {}))
        a.eq(r.stage, 'auth')
        a.eq(H.buckets[1], LCore.Config.Server.isolationBucketBase + 1)
    end)

    t.test('requests are gated by stage, name and payload', function(a)
        a.fails(H.rpc(1, 'characters:list', {}), 'wrong_stage')
        a.fails(H.rpc(1, 'economy:balance', {}), 'wrong_stage')
        a.fails(H.rpc(1, 'nope:nothing', {}), 'unknown_rpc')
        a.fails(H.rpc(1, 'auth:register', { username = 123, password = password }), 'invalid_payload')
        a.fails(H.rpc(1, 'auth:register', { username = username }), 'invalid_payload')
        a.fails(H.rpc(1, 'auth:login', { username = username, password = string.rep('x', 500) }), 'invalid_payload')
    end)

    t.test('register logs in and moves to character select', function(a)
        a.ok(H.rpc(1, 'auth:register', { username = username, password = password }))
        local stages = H.pushes(1, 'session:stage')
        a.eq(stages[#stages].stage, 'select')
        local list = a.ok(H.rpc(1, 'characters:list', {}))
        a.eq(#list.characters, 0)
        a.truthy(list.canCreate)
    end)

    t.test('character creation ignores client-sent extra fields', function(a)
        local res = a.ok(H.rpc(1, 'characters:create', {
            firstName = first, lastName = last, age = 31, sex = 'male',
            backstory = 'Came to the city on a night bus with one suitcase and a plan.',
            cash = 99999999, bank = 99999999, accountId = 999, job = 'police',
        }))
        charId = res.character.id
        a.eq(res.character.fullName, first .. ' ' .. last)
        local card = res.screen.characters[1]
        a.eq(card.cash, cfgOf('lcore-economy').Economy.startingCash)
        a.eq(card.job, 'Unemployed')
    end)

    t.test('validation errors come back as structured results', function(a)
        local r = H.rpc(1, 'characters:create', { firstName = 'X', lastName = last, age = 31, sex = 'male', backstory = string.rep('a', 40) })
        a.fails(r, 'invalid_name')
        a.eq(r.details.field, 'firstName')
        a.fails(H.rpc(1, 'characters:create', { firstName = first, lastName = last, age = 31, sex = 'male', backstory = string.rep('a', 40) }), 'name_taken')
    end)

    t.test("cannot select someone else's or a missing character", function(a)
        a.fails(H.rpc(1, 'characters:select', { id = 987654 }), 'not_found')
    end)

    t.test('selecting a character spawns it', function(a)
        H.clearEvents()
        local ch = a.ok(H.rpc(1, 'characters:select', { id = charId }))
        a.eq(ch.id, charId)
        local spawn = H.pushes(1, 'character:spawn')[1]
        a.truthy(spawn and spawn.position, 'spawn push with position')
        a.eq(spawn.position.x, -2283.9, 'new character spawns at vimp_spawn')
        a.eq(H.displayNames[1], first .. ' ' .. last)
        a.eq(H.buckets[1], LCore.Config.Server.spawn.bucket)
        local hud = H.pushes(1, 'hud:update')
        a.truthy(#hud >= 2, 'hud updates pushed')
        local bal = a.ok(H.rpc(1, 'economy:balance', {}))
        a.eq(bal.cash, cfgOf('lcore-economy').Economy.startingCash)
    end)

    t.test('the same account cannot be used twice', function(a)
        a.fails(H.rpc(2, 'auth:login', { username = username, password = password }), 'already_online')
    end)

    t.test('repeated wrong passwords kick the connection', function(a)
        local max = LCore.Config.Server.accounts.maxFailedLoginsPerConnection
        local last
        for _ = 1, max do
            last = H.rpc(3, 'auth:login', { username = username, password = 'wrongpass1' })
            if last.error == 'rate_limited' then break end
            a.fails(last, 'invalid_credentials')
            Wait(7000) -- stay under the login rate limit
        end
        Wait(1000)
        a.truthy(H.dropped[3], 'player 3 was dropped')
        LCore.DB.exec('UPDATE lcore_core_accounts SET failed_attempts = 0 WHERE username_lower = ?', { username })
    end)

    t.test('rate limiting kicks in', function(a)
        local limited = false
        for _ = 1, 15 do
            local r = H.rpc(1, 'economy:balance', {})
            if r.error == 'rate_limited' then limited = true end
        end
        a.truthy(limited)
        Wait(15000)
    end)

    t.test('position reports are range-checked', function(a)
        a.fails(H.rpc(1, 'characters:position', { x = 1e9, y = 0, z = 0 }), 'invalid_position')
        a.fails(H.rpc(1, 'characters:position', { x = 'a', y = 0, z = 0 }), 'invalid_payload')
        a.ok(H.rpc(1, 'characters:position', { x = 10.5, y = 20.25, z = 30.0, heading = 90.0 }))
    end)

    local function moveTo(src, p)
        H.positions[src] = { x = p.x, y = p.y, z = p.z }
        Wait(3000)
        return H.rpc(src, 'characters:position', { x = p.x, y = p.y, z = p.z, heading = 0.0 })
    end

    t.test('shops require being at the shop and charge config prices', function(a)
        local shop = cfgOf('lcore-shops').Shops.list.general
        local savedCoords = shop.coords
        shop.coords = { x = 500.0, y = 500.0, z = 10.0 }
        t.cleanup(function() shop.coords = savedCoords end)
        moveTo(1, { x = 0.0, y = 0.0, z = 0.0 })
        a.fails(H.rpc(1, 'shops:open', { shopId = 'general' }), 'not_near_shop')
        local choose = H.rpc(1, 'shops:open', {})
        a.fails(choose, 'choose_shop')
        a.truthy(choose.message:find('hardware', 1, true), 'lists shops usable from anywhere')
        a.fails(H.rpc(1, 'shops:buy', { shopId = 'general', item = 'bread', count = 1 }), 'not_near_shop')
        moveTo(1, shop.coords)
        local view = a.ok(H.rpc(1, 'shops:open', {}))
        a.eq(view.id, 'general')
        local before = a.ok(H.rpc(1, 'economy:balance', {})).cash
        local r = a.ok(H.rpc(1, 'shops:buy', { shopId = 'general', item = 'bread', count = 2, price = 0, total = 0 }))
        a.eq(r.total, shop.items.bread.buy * 2)
        a.eq(a.ok(H.rpc(1, 'economy:balance', {})).cash, before - shop.items.bread.buy * 2)
        a.fails(H.rpc(1, 'shops:buy', { shopId = 'general', item = 'bread', count = -3 }), 'invalid_count')
        a.fails(H.rpc(1, 'shops:buy', { shopId = 'general', item = 'lockpick', count = 1 }), 'not_sold_here')
    end)

    t.test('typed UI commands run on the server and push panels', function(a)
        H.clearEvents()
        moveTo(1, { x = 0.0, y = 0.0, z = 0.0 })  -- away from any shop the previous test placed
        H.command(1, 'shop')
        Wait(10)
        a.truthy((H.chatLines(1)[1] or ''):find('Use /shop <name>', 1, true), '/shop with no shop nearby explains in chat')
        H.clearEvents()
        H.command(1, 'shop Hardware')
        Wait(10)
        local panel = H.pushes(1, 'ui:panel')[1]
        a.truthy(panel and panel.panel == 'shop' and panel.data.id == 'hardware', '/shop hardware pushes the shop panel')
        H.clearEvents()
        H.command(1, 'inventory'); H.command(1, 'uisettings'); H.command(1, 'hud')
        Wait(10)
        local panels = H.pushes(1, 'ui:panel')
        a.eq(#panels, 1)
        a.eq(panels[1].panel, 'settings')
        a.eq(#H.pushes(1, 'inventory:openRequest'), 1, 'the inventory opens its own window')
        a.eq(#H.pushes(1, 'ui:hudToggle'), 1)
        H.clearEvents()
        H.command(2, 'shop hardware')
        Wait(10)
        a.eq(#H.pushes(2, 'ui:panel'), 0, 'not while not playing')
    end)

    t.test('using a consumable removes it and emotes in chat', function(a)
        H.clearEvents()
        a.truthy(a.ok(H.rpc(1, 'inventory:use', { item = 'bread' })).started, 'a timed use')
        a.eq(inventory:count(charId, 'bread'), 2, 'not eaten until the bar is done')
        Wait(cfgOf('lcore-inventory').Items.bread.useTime + 1500)
        a.eq(inventory:count(charId, 'bread'), 1)
        local lines = H.chatLines(1)
        a.truthy(lines[#lines] and lines[#lines]:find('eats a piece of bread', 1, true), 'emote line')
    end)

    t.test('admin commands need ACE; console is always allowed', function(a)
        local before = a.ok(economy:getBalance(charId)).cash
        local water0 = inventory:count(charId, 'water')
        local okRun, why = H.command(1, 'givemoney 1 cash 100')
        a.falsy(okRun, 'platform refused restricted command')
        a.eq(why, 'denied')
        H.aces[1] = { ['command.givemoney'] = true }
        H.command(1, 'givemoney 1 cash 100')
        Wait(10)
        a.eq(a.ok(economy:getBalance(charId)).cash, before + 100)
        H.command(0, 'givemoney c' .. charId .. ' bank 50')
        H.command(0, 'giveitem 1 water 2')
        H.command(0, 'setjob 1 police 1')
        Wait(10)
        a.eq(inventory:count(charId, 'water'), water0 + 2)
        a.eq(a.ok(jobs:getJob(charId)).job, 'police')
        H.command(0, 'givemoney 1 cash -5')
        Wait(10)
        a.eq(a.ok(economy:getBalance(charId)).cash, before + 100, 'negative amount rejected')
    end)

    t.test('appearance lab records models and outfits, admin only', function(a)
        H.fire('entityModelChanged', '', 77, 0, 3, '0x00000000AABBCCDD', '0x0000000000000000')
        H.fire('entityModelChanged', '', 78, 0, 2, '0x1111111111111111', '0x0000000000000000') -- a car: ignored
        local worn = json.encode({ { hash = 0x1A6F9D53, variant = 2, category = 7 }, { hash = 0x0FB7213C, variant = 0, category = 3 } })
        local report = { kind = 'outfit', model = '0x00000000AABBCCDD', data = worn }
        H.aces[1] = {}
        a.fails(H.rpc(1, 'applab:report', report), 'forbidden')
        H.aces[1] = { ['command.lab'] = true }
        a.ok(H.rpc(1, 'applab:report', report))
        H.clearEvents()
        H.command(1, 'lab status')
        Wait(10)
        local lines = table.concat(H.chatLines(1), '\n')
        a.truthy(lines:find('1 models (1 dumped), 2 distinct items', 1, true), lines)
        H.command(1, 'lab swap 1A6F9D53')
        Wait(10)
        local push = H.pushes(1, 'applab:outfit')[1]
        a.eq(push and push.category, 7)
        H.command(1, 'lab save')
        Wait(10)
        local saved = json.decode(LCore.DB.value('SELECT data FROM lcore_devtools_applab WHERE name = ?', { 'catalogue.json' }, 'data'))
        a.eq(#saved.items, 2)
        a.eq(saved.items[1].hex, '0FB7213C')
    end)

    t.test('appearance: creator opens for a new look, validates, then locks', function(a)
        H.clearEvents()
        -- The lab supplies the options: one person wearing a hair style and a hat.
        local worn = json.encode({
            { hash = 0x11111111, variant = 0, category = 0, slot = 0x864B03AE },
            { hash = 0x22222222, variant = 0, category = 0, slot = 0x9925C067 },
        })
        a.ok(H.rpc(1, 'applab:report', { kind = 'outfit', model = '0x00000000AABBCC01', data = worn }))

        local opened = a.ok(H.rpc(1, 'appearance:open', {}))
        a.eq(H.buckets[1], LCore.Config.Server.isolationBucketBase + 1, 'private while creating')
        local hair
        for _, sec in ipairs(opened.sections) do
            for _, sl in ipairs(sec.slots) do if sl.slot == '864B03AE' then hair = sl end end
        end
        a.truthy(hair, 'hair slot offered')
        local sex = LCore.Characters.get(charId).sex
        a.truthy(#opened.people > 0, 'people offered')
        for _, p in ipairs(opened.people) do
            local entry
            for _, e in ipairs(H.env('lcore-appearance').LCore.People) do if e.key == p.key then entry = e end end
            a.eq(entry.sex, sex, 'only people of the character\'s sex')
        end
        local person = opened.people[2].key
        a.eq(opened.current.model, opened.people[1].key, 'a new look starts as the first person')
        local otherSex
        for _, e in ipairs(H.env('lcore-appearance').LCore.People) do if e.sex ~= sex then otherSex = e.key break end end

        a.fails(H.rpc(1, 'appearance:save', { model = person, choices = json.encode({ ['864B03AE'] = 0x33333333 }) }), 'bad_item')
        a.fails(H.rpc(1, 'appearance:save', { model = person, choices = json.encode({ ['864B03AE'] = 0 }) }), 'required')
        a.fails(H.rpc(1, 'appearance:save', { model = '0x1234567812345678', choices = '{}' }), 'bad_model')
        a.fails(H.rpc(1, 'appearance:save', { model = otherSex, choices = '{}' }), 'bad_model')
        a.fails(H.rpc(1, 'appearance:save', { choices = '{}' }), 'bad_model')
        Wait(10000) -- past the save rate limit (5 a player per 10 s)
        a.ok(H.rpc(1, 'appearance:save', { model = person:lower(),
            choices = json.encode({ ['864B03AE'] = 0x11111111, ['9925C067'] = 0 }) }))
        a.eq(H.buckets[1], LCore.Config.Server.spawn.bucket or 0, 'back in the world')

        local look = exports['lcore-appearance']:getLook(charId)
        a.eq(look.model, person)
        a.eq(look.choices[0x864B03AE], 0x11111111)
        a.eq(look.choices[0x9925C067], 0)
        a.truthy(look.locked)
        a.fails(H.rpc(1, 'appearance:open', {}), 'locked')
        a.fails(H.rpc(1, 'appearance:save', { choices = '{}' }), 'locked')

        H.command(0, 'resetlook 1')
        Wait(10000) -- past the save rate limit
        a.eq(#H.pushes(1, 'appearance:open'), 1, 'staff reopened the creator')
        local again = a.ok(H.rpc(1, 'appearance:open', {}))
        a.eq(again.current.model, person, 'the creator starts from the saved look')
        a.ok(H.rpc(1, 'appearance:save', { model = again.current.model, choices = json.encode({ ['864B03AE'] = 0x11111111 }) }))
        local locked = LCore.Hooks.filter('character:spawn', {}, 1, { id = charId })
        a.eq(locked.model, person, 'spawns as the chosen person')
        a.eq(locked.appearance.choices['864B03AE'], 0x11111111)
        a.falsy(locked.appearance.creator, 'a locked look spawns without the creator')
        local fresh = LCore.Hooks.filter('character:spawn', {}, 1, { id = 999999 })
        a.truthy(fresh.appearance.creator, 'a character without a look gets the creator')
    end)

    t.test('paychecks pay on-duty characters only', function(a)
        local salary = H.env('lcore-jobs').LCore.Jobs.gradeOf('police', 1).salary
        local bank0 = a.ok(economy:getBalance(charId)).bank
        Wait(cfgOf('lcore-jobs').Jobs.paycheckMinutes * 60000 + 1000)
        a.eq(a.ok(economy:getBalance(charId)).bank, bank0, 'off duty: not paid')
        local duty = a.ok(H.rpc(1, 'jobs:toggleDuty', {}))
        a.truthy(duty.onDuty)
        Wait(cfgOf('lcore-jobs').Jobs.paycheckMinutes * 60000 + 1000)
        a.eq(a.ok(economy:getBalance(charId)).bank, bank0 + salary, 'on duty: paid once')
    end)

    t.test('switching character saves and returns to select', function(a)
        moveTo(1, { x = 111.0, y = 222.0, z = 33.0 })
        a.ok(H.rpc(1, 'characters:switch', {}))
        local s = LCore.Sessions.get(1)
        a.eq(s.stage, 'select')
        a.eq(s.character, nil)
        local ch = LCore.Characters.get(charId)
        a.eq(math.floor(ch.position.x), 111)
        a.truthy(ch.lastPlayedAt > 0)
        a.eq(H.buckets[1], LCore.Config.Server.isolationBucketBase + 1)
        a.fails(H.rpc(1, 'economy:balance', {}), 'wrong_stage')
    end)

    t.test('disconnect saves and cleans up the session', function(a)
        a.ok(H.rpc(1, 'characters:select', { id = charId }))
        moveTo(1, { x = 444.0, y = 555.0, z = 66.0 })
        H.disconnect(1, 'Exiting')
        a.eq(LCore.Sessions.get(1), nil)
        a.eq(math.floor(LCore.Characters.get(charId).position.x), 444)
        a.eq(LCore.Sessions.findByCharacter(charId), nil)
    end)

    t.test('after reconnecting the account can log in again', function(a)
        H.connect(1, 'PlayerOne', 'license:aaaa1111')
        Wait(31000)
        a.ok(H.rpc(1, 'auth:login', { username = username, password = password }))
        a.ok(H.rpc(1, 'characters:select', { id = charId }))
        local spawn = H.pushes(1, 'character:spawn')
        a.eq(math.floor(spawn[#spawn].position.x), 444, 'spawns at saved position')
    end)

    t.test('other resources can use the exported API', function(a)
        local core = exports['lcore-core']
        a.eq(core:getCharacterId(1), charId)
        a.eq(core:getCharacter(1).fullName, first .. ' ' .. last)
        a.truthy(economy:addMoney(charId, 'bank', 5, 'external:test').ok)
        -- A resource outside LCore: a hook and a module report, both gone when it stops.
        H.newResource('housing')
        H.loadFile('housing/server.lua', [[
            exports['lcore-core']:on('money:changed', function(id, _, delta) Seen = { id = id, delta = delta } end)
            exports['lcore-core']:reportModule({ name = 'housing_test', state = 'started' })
        ]], 'housing')
        H.startResource('housing')
        a.truthy(LCore.Modules.isStarted('housing_test'))
        economy:addMoney(charId, 'cash', 7, 'external:test')
        a.eq(H.env('housing').Seen and H.env('housing').Seen.delta, 7)
        H.fire('onResourceStop', '', 'housing')
        a.falsy(LCore.Modules.isStarted('housing_test'), 'module removed with its resource')
        H.env('housing').Seen = nil
        economy:addMoney(charId, 'cash', 1, 'external:test')
        a.eq(H.env('housing').Seen, nil, 'hook removed with its resource')
    end)

    t.test('resource stop saves every session', function(a)
        moveTo(1, { x = 777.0, y = 1.0, z = 2.0 })
        H.fire('onResourceStop', '', 'lcore-core')
        a.eq(#LCore.Sessions.all(), 0)
        a.eq(math.floor(LCore.Characters.get(charId).position.x), 777)
    end)
end)
