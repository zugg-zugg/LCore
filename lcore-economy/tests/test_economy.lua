LCore.Tests.suite('economy', function(t)
    local E, DB = LCore.Economy, LCore.DB
    local cfg = LCore.Config.Economy
    local H = LCore.Tests.helpers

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
        cfg.maxBalance = balance(bob).bank + 10
        local res = E.addMoney(bob.characterId, 'bank', 11, 'x')
        cfg.maxBalance = saved
        a.fails(res, 'balance_limit')
    end)
end)
