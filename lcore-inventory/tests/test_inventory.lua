LCore.Tests.suite('inventory', function(t)
    local I = LCore.Inventory
    local H = LCore.Tests.helpers

    local alice = H.makeCharacter()
    local bob = H.makeCharacter()
    t.cleanup(function() H.destroy(alice) H.destroy(bob) end)

    t.test('item names are checked against the registry', function(a)
        a.ok(I.itemName('bread'))
        a.fails(I.itemName('nope'), 'unknown_item')
        a.fails(I.itemName("bread' OR 1=1"), 'invalid_item')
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
end)
