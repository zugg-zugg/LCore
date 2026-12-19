LCore.Tests.suite('appearance', function(t)
    local A, B, DB = LCore.Appearance, LCore.Body, LCore.DB
    local H = LCore.Tests.helpers
    local chars = LCore.Config.Core.characters

    local alice = H.makeCharacter()
    t.cleanup(function() H.destroy(alice) end)

    t.test('height sets the body size within the game limits', function(a)
        a.eq(B.scale(chars.height.default), 1.0)
        a.eq(B.scale(chars.height.max), LCore.Config.Appearance.body.height.maxScale)
        a.eq(B.scale(chars.height.min), LCore.Config.Appearance.body.height.minScale)
    end)

    t.test('weight adds fat, sliders sit on top, unknown controls are dropped', function(a)
        local shape = B.final({ biceps = 0.3, made_up = 0.4 }, chars.height.default, chars.weight.max)
        a.eq(shape.biceps, 0.3)
        a.eq(shape.made_up, nil)
        a.eq(shape.belly_fat, 0.9)
        local thin = B.final({}, chars.height.default, chars.weight.min)
        a.truthy(thin.belly_fat < 0, 'lighter than default takes fat off')
        a.eq(B.clean({ biceps = 3 }).biceps, LCore.Config.Appearance.body.sliderMax)
    end)

    t.test('base outfit: good items kept, bad ones dropped', function(a)
        local base = A.cleanBase(json.encode({ { h = 1001, v = 2 }, { h = 'x' }, { h = -5 }, { h = 2002 } }))
        a.eq(#base, 2)
        a.eq(base[1].h, 1001)
        a.eq(base[1].v, 2)
        a.eq(base[2].v, 0)
        a.eq(A.cleanBase(''), nil)
    end)

    t.test('a saved look keeps its base outfit and body', function(a)
        A.save(alice.characterId, '0x05FE32FB3876D61D', {}, true, { { h = 1001, v = 1 } }, { biceps = 0.25 })
        local look = A.get(alice.characterId)
        a.eq(look.locked, true)
        a.eq(look.base[1].h, 1001)
        a.eq(look.body.biceps, 0.25)
    end)

    t.test('spawn sends the base outfit and shares the body with everyone', function(a)
        local ch = LCore.Characters.get(alice.characterId)
        local spawn = LCore.Hooks.filter('character:spawn', {}, 77, ch)
        a.eq(spawn.appearance.base[1].h, 1001)
        a.eq(spawn.appearance.creator, nil)
        if Harness and Harness.state then
            local bag = Harness.state['77:lcoreBody']
            a.truthy(bag, 'body state bag set')
            a.eq(bag.shape.biceps, 0.25)
        end
    end)

    t.test('looks saved before this update have no base yet', function(a)
        DB.exec("UPDATE lcore_appearance_looks SET base = '' WHERE character_id = ?", { alice.characterId })
        a.eq(A.get(alice.characterId).base, nil)
    end)
end)
