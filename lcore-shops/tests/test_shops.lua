-- Buying and selling cross three resources (shops, economy, inventory) in one transaction.
LCore.Tests.suite('shops', function(t)
    local S = LCore.Shops
    local E, I = LCore.use('lcore-economy'), LCore.use('lcore-inventory')
    local H = LCore.Tests.helpers

    local alice = H.makeCharacter()
    local bob = H.makeCharacter()
    t.cleanup(function() H.destroy(alice) H.destroy(bob) end)

    local function balance(fixture)
        return E.getBalance(fixture.characterId).data
    end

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
end)
