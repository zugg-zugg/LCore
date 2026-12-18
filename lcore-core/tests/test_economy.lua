LCore.Tests.suite('economy', function(t)
    local E, I, S, DB = LCore.Economy, LCore.Inventory, LCore.Shops, LCore.DB
    local H = LCore.Tests.helpers
    local cfg = LCore.Config.Server.economy

    local alice = H.makeCharacter()
    local bob = H.makeCharacter()
    t.cleanup(function() H.destroy(alice) H.destroy(bob) end)

    local events = {}
    local hookId = LCore.Hooks.on('money:changed', function(characterId, account, delta, balance, reason)
        if characterId == alice.characterId or characterId == bob.characterId then
            events[#events + 1] = { id = characterId, account = account, delta = delta, balance = balance, reason = reason }
        end
    end)
    t.cleanup(function() LCore.Hooks.off(hookId) end)

    local function balance(fixture)
        return E.getBalance(fixture.characterId).data
    end

    local function ledgerCount(fixture)
        return LCore.Util.toInteger(DB.value('SELECT COUNT(*) AS n FROM lcore_economy_ledger WHERE character_id = ?', { fixture.characterId }, 'n'))
    end

    t.test('new characters start with the configured balances', function(a)
        local b = balance(alice)
        a.eq(b.cash, cfg.startingCash)
        a.eq(b.bank, cfg.startingBank)
    end)

    t.test('addMoney updates balance, logs and emits money:changed', function(a)
        local before, logs = balance(alice).cash, ledgerCount(alice)
        events = {}
        local r = a.ok(E.addMoney(alice.characterId, 'cash', 250, 'test:add'))
        a.eq(r.balance, before + 250)
        a.eq(balance(alice).cash, before + 250)
        a.eq(ledgerCount(alice), logs + 1)
        a.eq(#events, 1)
        a.eq(events[1].delta, 250)
        a.eq(events[1].balance, before + 250)
        a.eq(events[1].reason, 'test:add')
    end)

    t.test('invalid amounts and accounts are rejected without changes', function(a)
        local before, logs = balance(alice), ledgerCount(alice)
        a.fails(E.addMoney(alice.characterId, 'cash', -5, 'x'), 'invalid_amount')
        a.fails(E.addMoney(alice.characterId, 'cash', 0, 'x'), 'invalid_amount')
        a.fails(E.addMoney(alice.characterId, 'cash', 1.5, 'x'), 'invalid_amount')
        a.fails(E.addMoney(alice.characterId, 'cash', 'lots', 'x'), 'invalid_amount')
        a.fails(E.addMoney(alice.characterId, 'gold', 5, 'x'), 'invalid_account')
        a.fails(E.addMoney(alice.characterId, 'cash = 999999 --', 5, 'x'), 'invalid_account')
        a.fails(E.addMoney(999999999, 'cash', 5, 'x'), 'unknown_character')
        a.fails(E.addMoney(alice.characterId, 'cash', cfg.maxTransaction + 1, 'x'), 'invalid_amount')
        a.eq(balance(alice).cash, before.cash)
        a.eq(ledgerCount(alice), logs)
    end)

    t.test('removeMoney refuses overdrafts', function(a)
        local before, logs = balance(alice).cash, ledgerCount(alice)
        a.fails(E.removeMoney(alice.characterId, 'cash', before + 1, 'x'), 'insufficient_funds')
        a.eq(balance(alice).cash, before)
        a.eq(ledgerCount(alice), logs)
        local r = a.ok(E.removeMoney(alice.characterId, 'cash', before, 'test:empty'))
        a.eq(r.balance, 0)
        a.fails(E.removeMoney(alice.characterId, 'cash', 1, 'x'), 'insufficient_funds')
    end)

    t.test('transfer moves money atomically between characters', function(a)
        local a0, b0 = balance(alice).bank, balance(bob).bank
        local r = a.ok(E.transfer(alice.characterId, bob.characterId, 300, 'test:transfer'))
        a.eq(r.fromBalance, a0 - 300)
        a.eq(r.toBalance, b0 + 300)
        a.eq(balance(alice).bank + balance(bob).bank, a0 + b0, 'money is conserved')
        local row = DB.single('SELECT related_character_id FROM lcore_economy_ledger WHERE character_id = ? ORDER BY id DESC LIMIT 1', { bob.characterId })
        a.eq(LCore.Util.toInteger(row.related_character_id), alice.characterId)
    end)

    t.test('failed transfer changes nothing on either side', function(a)
        local a0, b0 = balance(alice), balance(bob)
        local la, lb = ledgerCount(alice), ledgerCount(bob)
        a.fails(E.transfer(alice.characterId, bob.characterId, a0.bank + 1, 'x'), 'insufficient_funds')
        a.fails(E.transfer(alice.characterId, 999999999, 1, 'x'), 'unknown_character')
        a.fails(E.transfer(alice.characterId, alice.characterId, 1, 'x', 'bank', 'bank'), 'invalid_target')
        a.eq(balance(alice).bank, a0.bank)
        a.eq(balance(bob).bank, b0.bank)
        a.eq(ledgerCount(alice), la)
        a.eq(ledgerCount(bob), lb)
    end)

    t.test('deposit and withdraw move between own accounts', function(a)
        E.addMoney(alice.characterId, 'cash', 100, 'test:setup')
        local b0 = balance(alice)
        a.ok(E.deposit(alice.characterId, 60))
        a.eq(balance(alice).cash, b0.cash - 60)
        a.eq(balance(alice).bank, b0.bank + 60)
        a.ok(E.withdraw(alice.characterId, 60))
        a.eq(balance(alice).cash, b0.cash)
    end)

    t.test('balance cap is enforced', function(a)
        local saved = cfg.maxBalance
        cfg.maxBalance = balance(bob).cash + 10
        local res = E.addMoney(bob.characterId, 'cash', 11, 'x')
        cfg.maxBalance = saved
        a.fails(res, 'balance_limit')
    end)

    t.test('items: add, count, remove, limits', function(a)
        local id = alice.characterId
        a.eq(I.count(id, 'bread'), 0)
        a.eq(a.ok(I.addItem(id, 'bread', 3, 'test')).count, 3)
        a.eq(a.ok(I.addItem(id, 'bread', 2, 'test')).count, 5)
        a.eq(I.count(id, 'bread'), 5)
        a.fails(I.removeItem(id, 'bread', 6, 'test'), 'not_enough_items')
        a.eq(I.count(id, 'bread'), 5, 'failed removal changed nothing')
        a.eq(a.ok(I.removeItem(id, 'bread', 5, 'test')).count, 0)
        a.eq(I.count(id, 'bread'), 0)
        a.fails(I.addItem(id, 'unicorn', 1, 'test'), 'unknown_item')
        a.fails(I.addItem(id, 'bread', -1, 'test'), 'invalid_count')
        a.fails(I.addItem(id, 'phone', 2, 'test'), 'stack_limit')
        a.fails(I.addItem(999999999, 'bread', 1, 'test'), 'unknown_character')
    end)

    t.test('items: weight limit', function(a)
        local inv = LCore.Config.Inventory
        local saved = inv.maxWeight
        inv.maxWeight = I.weightOf(alice.characterId) + 2000
        local res = I.addItem(alice.characterId, 'repairkit', 2, 'test')
        inv.maxWeight = saved
        a.fails(res, 'too_heavy')
    end)

    t.test('items: inventory listing', function(a)
        I.addItem(bob.characterId, 'water', 2, 'test')
        local inv = a.ok(I.getInventory(bob.characterId))
        a.eq(#inv.items, 1)
        a.eq(inv.items[1].name, 'water')
        a.eq(inv.items[1].count, 2)
        a.eq(inv.weight, 1000)
    end)

    t.test('shop buy charges config price and grants the item', function(a)
        E.addMoney(alice.characterId, 'cash', 100, 'test:setup')
        local cash0 = balance(alice).cash
        local price = LCore.Config.Shops.list.general.items.bread.buy
        local r = a.ok(S.buy(alice.characterId, 'general', 'bread', 2))
        a.eq(r.total, price * 2)
        a.eq(balance(alice).cash, cash0 - price * 2)
        a.eq(I.count(alice.characterId, 'bread'), 2)
    end)

    t.test('shop buy with insufficient funds grants nothing', function(a)
        local cash = balance(bob).cash
        if cash > 0 then E.removeMoney(bob.characterId, 'cash', cash, 'test:empty') end
        a.fails(S.buy(bob.characterId, 'general', 'bread', 1), 'insufficient_funds')
        a.eq(I.count(bob.characterId, 'bread'), 0)
        a.eq(balance(bob).cash, 0)
    end)

    t.test('shop buy that cannot be carried refunds nothing because nothing was charged', function(a)
        E.addMoney(bob.characterId, 'cash', 5000, 'test:setup')
        local cash0 = balance(bob).cash
        I.addItem(bob.characterId, 'phone', 1, 'test')
        a.fails(S.buy(bob.characterId, 'hardware', 'phone', 1), 'stack_limit')
        a.eq(balance(bob).cash, cash0, 'money untouched when the item step fails')
    end)

    t.test('shop sell pays config price and removes the item', function(a)
        local cash0 = balance(alice).cash
        local price = LCore.Config.Shops.list.general.items.bread.sell
        local r = a.ok(S.sell(alice.characterId, 'general', 'bread', 2))
        a.eq(r.total, price * 2)
        a.eq(balance(alice).cash, cash0 + price * 2)
        a.eq(I.count(alice.characterId, 'bread'), 0)
        a.fails(S.sell(alice.characterId, 'general', 'bread', 1), 'not_enough_items')
        a.fails(S.sell(alice.characterId, 'general', 'coffee', 1), 'not_bought_here')
        a.fails(S.buy(alice.characterId, 'general', 'lockpick', 1), 'not_sold_here')
        a.fails(S.buy(alice.characterId, 'nowhere', 'bread', 1), 'unknown_shop')
    end)

    t.test('jobs: set and get', function(a)
        local J = LCore.Jobs
        local info = a.ok(J.getJob(alice.characterId))
        a.eq(info.job, LCore.Config.Jobs.defaultJob)
        a.ok(J.setJob(alice.characterId, 'police', 1, 'test'))
        info = a.ok(J.getJob(alice.characterId))
        a.eq(info.job, 'police')
        a.eq(info.gradeLabel, 'Officer')
        a.fails(J.setJob(alice.characterId, 'pirate', 0, 'test'), 'unknown_job')
        a.fails(J.setJob(alice.characterId, 'police', 99, 'test'), 'unknown_grade')
        a.eq(a.ok(J.getJob(alice.characterId)).job, 'police', 'failed setJob left the job alone')
    end)
end)
