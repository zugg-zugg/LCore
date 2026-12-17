-- Permission and access checks. All run server-side; the client is never asked.

local PL = RPChat.Pipeline
local function at(dx) return { x = 2000 + (dx or 0), y = 2000, z = 10 } end
local function heard(id) return #Mock.messages(id) > 0 end

Test.suite('permissions', function(t)
    local savedRate = RPChat.Config.rateLimit.messages
    RPChat.Config.rateLimit.messages = { max = 1000, per = 1000 }

    t.test('a channel with an ACE permission refuses players without it', function(a)
        Mock.reset()
        Mock.connect(1, 'Plain', { pos = at() })
        Mock.connect(2, 'Granted', { pos = at(1), aces = { ['rpchat.channel.staff'] = true } })
        a.ok(RPChat.API.registerChannel('staff', { kind = 'global', format = '[Staff] {name}: {text}', permission = 'rpchat.channel.staff', commands = { 'staff' } }))
        a.fails(PL.send(1, 'staff', 'let me in'), 'forbidden')
        a.ok(PL.send(2, 'staff', 'staff only'))
        RPChat.API.removeChannel('staff')
    end)

    t.test('department-limited channels', function(a)
        Mock.reset()
        Mock.connect(1, 'Civ', { pos = at() })
        Mock.connect(2, 'Cop', { pos = at(1), aces = { ['rpchat.department.police'] = true } })
        local mp = RPChat.Registry.channel('megaphone')
        mp.departments = { 'police' }
        Mock.connect(3, 'CopInCar', { pos = at(2), aces = { ['rpchat.department.police'] = true } })
        RPChat.Players.get(3).inVehicle = true
        a.fails(PL.send(1, 'megaphone', 'pull over'), 'forbidden')
        a.ok(PL.send(3, 'megaphone', 'pull over'))
        mp.departments = nil
    end)

    t.test('megaphone needs a vehicle or the item', function(a)
        Mock.reset()
        Mock.useFramework({
            [1] = { id = 1, fullName = 'On Foot' },
            [2] = { id = 2, fullName = 'Has Megaphone', items = { megaphone = 1 } },
            [3] = { id = 3, fullName = 'In Car' },
        })
        Mock.connect(1, 'A', { pos = at() })
        Mock.connect(2, 'B', { pos = at(1) })
        Mock.connect(3, 'C', { pos = at(2) })
        Mock.fire('lcore-rpchat:vehicle', 3, true)
        local r = PL.send(1, 'megaphone', 'testing')
        a.fails(r, 'forbidden')
        a.contains(r.message, 'vehicle')
        a.ok(PL.send(2, 'megaphone', 'testing with item'))
        a.ok(PL.send(3, 'megaphone', 'testing from car'))
        Mock.fire('lcore-rpchat:vehicle', 3, 'yes')  -- malformed report ignored
        a.truthy(RPChat.Players.get(3).inVehicle)
    end)

    t.test('megaphone range is wider than shout', function(a)
        Mock.reset()
        Mock.connect(1, 'Cop', { pos = at() })
        Mock.connect(2, 'Far', { pos = at(RPChat.Config.channels.megaphone.radius - 1) })
        RPChat.Players.get(1).inVehicle = true
        Mock.clearEvents()
        a.ok(PL.send(1, 'megaphone', 'step away from the vehicle'))
        a.truthy(heard(2))
    end)

    t.test('staff (rpchat.admin) bypass channel restrictions', function(a)
        Mock.reset()
        Mock.connect(1, 'Admin', { pos = at(), aces = { ['rpchat.admin'] = true } })
        a.ok(PL.send(1, 'megaphone', 'server announcement'))
    end)

    t.test('muted players cannot send; mutes expire', function(a)
        Mock.reset()
        Mock.connect(1, 'Loud', { pos = at() })
        a.ok(PL.mute(1, 1, 'test'))
        local r = PL.send(1, 'local', 'hello?')
        a.fails(r, 'muted')
        a.contains(r.message, 'muted')
        Mock.advance(61000)
        a.ok(PL.send(1, 'local', 'free again'))
    end)

    t.test('mutes follow the license across reconnects and are persisted', function(a)
        Mock.reset()
        Mock.connect(1, 'Evader', { pos = at(), license = 'license:evade1' })
        a.ok(PL.mute(1, 30, 'spam'))
        Mock.disconnect(1)
        Mock.connect(5, 'Evader', { pos = at(), license = 'license:evade1' })
        a.fails(PL.send(5, 'local', 'new id, same me'), 'muted')
        -- Simulate a restart: clear memory, reload from the database.
        RPChat.Players.reset()
        a.eq(RPChat.LogStore.loadMutes() >= 1, true)
        a.fails(PL.send(5, 'local', 'after restart'), 'muted')
        a.truthy(PL.unmuteLicense('license:evade1'))
        a.ok(PL.send(5, 'local', 'unmuted'))
    end)

    t.test('admin commands need their ACE; the console may always use them', function(a)
        Mock.reset()
        Mock.connect(1, 'Plain', { pos = at() })
        Mock.connect(2, 'Mod', { pos = at(1), aces = { ['rpchat.mute'] = true } })
        Mock.connect(3, 'Target', { pos = at(2) })
        a.fails(PL.command(1, 'chatmute', '3 5 being rude', {}, '/chatmute 3 5', false), 'forbidden')
        a.falsy(RPChat.Players.muteOf(3))
        a.ok(PL.command(2, 'chatmute', '3 5 being rude', {}, '/chatmute 3 5', false))
        a.truthy(RPChat.Players.muteOf(3))
        a.ok(PL.command(0, 'chatunmute', '3', {}, '/chatunmute 3', true))
        a.falsy(RPChat.Players.muteOf(3))
        a.fails(PL.command(1, 'chatlog', '', {}, '/chatlog', false), 'forbidden')
    end)

    t.test('typed into the built-in chat, commands go through the same checks', function(a)
        Mock.reset()
        Mock.connect(1, 'Plain', { pos = at() })
        Mock.connect(3, 'Target', { pos = at(2) })
        Mock.command(1, '/chatmute 3 5')
        a.falsy(RPChat.Players.muteOf(3))
        a.contains(Mock.lastText(1), 'permission')
    end)

    t.test('restricted radio frequencies need a department', function(a)
        Mock.reset()
        Mock.connect(1, 'Civ', { pos = at() })
        Mock.connect(2, 'Cop', { pos = at(1), aces = { ['rpchat.department.police'] = true } })
        local r = PL.command(1, 'radio', '911.5', {}, '/radio 911.5', false)
        a.eq(r.ok, false)
        a.eq(RPChat.API.getFrequency(1), nil)
        r = PL.command(2, 'radio', '911.5', {}, '/radio 911.5', false)
        a.eq(r.ok, true)
        a.eq(RPChat.API.getFrequency(2), 911.5)
        a.eq(PL.command(1, 'radio', '1500', {}, '/radio 1500', false).ok, false, 'out of range')
        a.eq(PL.command(1, 'radio', 'abc', {}, '/radio abc', false).ok, false, 'not a number')
        a.eq(PL.command(1, 'radio', '88.04', {}, '/radio 88.04', false).ok, true)
        a.eq(RPChat.API.getFrequency(1), 88.0, 'rounded to 0.1')
        a.eq(PL.command(1, 'radio', 'off', {}, '/radio off', false).ok, true)
        a.eq(RPChat.API.getFrequency(1), nil)
    end)

    t.test('a player who loses a department is dropped from its frequency on next use', function(a)
        Mock.reset()
        Mock.connect(1, 'ExCop', { pos = at(), aces = { ['rpchat.department.police'] = true } })
        PL.command(1, 'radio', '911.0', {}, '/radio 911.0', false)
        Mock.players[1].aces = {}
        RPChat.Integration.clearCache()
        a.fails(PL.send(1, 'radio', 'still here?'), 'invalid')
        a.eq(RPChat.API.getFrequency(1), nil)
    end)

    t.test('radio requires the item when configured', function(a)
        Mock.reset()
        Mock.useFramework({ [1] = { id = 1, fullName = 'No Radio' }, [2] = { id = 2, fullName = 'With Radio', items = { radio = 1 } } })
        Mock.connect(1, 'A', { pos = at() })
        Mock.connect(2, 'B', { pos = at(1) })
        RPChat.Config.radio.requireItem = 'radio'
        a.eq(PL.command(1, 'radio', '100', {}, '/radio 100', false).ok, false)
        a.eq(PL.command(2, 'radio', '100', {}, '/radio 100', false).ok, true)
        RPChat.Config.radio.requireItem = nil
    end)

    t.test('the client cannot pick a non-selectable channel for plain text', function(a)
        Mock.reset()
        Mock.connect(1, 'A', { pos = at() })
        a.fails(PL.submit(1, 'sneaky', { channel = 'megaphone' }), 'unknown_channel')
        a.fails(PL.submit(1, 'sneaky', { channel = 'nope' }), 'unknown_channel')
        a.ok(PL.submit(1, 'normal', { channel = 'whisper' }))
    end)

    RPChat.Config.rateLimit.messages = savedRate
end)
