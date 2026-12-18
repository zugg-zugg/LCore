Test.suite('engine adapter', function(t)
    local E = RPChat.Engine

    t.test('coords: real position, 0,0,0 means unknown, missing natives mean unknown', function(a)
        Mock.reset()
        Mock.connect(1, 'A', { pos = { x = 10, y = 20, z = 3 } })
        Mock.connect(2, 'B')
        local c = E.coords(1)
        a.eq(c.x, 10); a.eq(c.y, 20); a.eq(c.z, 3)
        a.eq(E.coords(2), nil, 'zero vector is unknown')
        local saved = GetEntityCoords
        GetEntityCoords = nil
        a.eq(E.coords(1), nil, 'missing native')
        GetEntityCoords = function() error('boom') end
        a.eq(E.coords(1), nil, 'failing native')
        GetEntityCoords = function() return { x = 'nope' } end
        a.eq(E.coords(1), nil, 'malformed vector')
        GetEntityCoords = saved
    end)

    t.test('row normalisation accepts keyed and positional rows', function(a)
        local keyed = E.normaliseRows({ { a = 1, b = 'x' } }, { 'a', 'b' })
        a.eq(keyed[1].b, 'x')
        local pos = E.normaliseRows({ { 1, 'x' }, { 2, 'y' } }, { 'a', 'b' })
        a.eq(pos[2].a, 2); a.eq(pos[2].b, 'y')
        local named = E.normaliseRows({ { 5 } }, { { name = 'n' } })
        a.eq(named[1].n, 5)
        a.eq(#E.normaliseRows(nil), 0)
        a.eq(#E.normaliseRows({}, {}), 0)
    end)

    t.test('db returns rows for SELECT and a result for writes, in both row modes', function(a)
        E.db('CREATE TABLE IF NOT EXISTS ad_check (k TEXT, v INTEGER)')
        local w = E.db('INSERT INTO ad_check VALUES (?, ?)', { 'x', 7 })
        a.eq(w.affectedRows, 1)
        local rows = E.db('SELECT k, v FROM ad_check WHERE k = ?', { 'x' })
        a.eq(rows[1].v, 7)
        E.db('DROP TABLE ad_check')
    end)

    t.test('license: by type, prefixed, and from the identifier list', function(a)
        Mock.reset()
        Mock.connect(3, 'C', { license = 'license:abc' })
        a.eq(E.license(3), 'license:abc')
        local saved = GetPlayerIdentifierByType
        GetPlayerIdentifierByType = function() return 'deadbeef' end
        a.eq(E.license(3), 'license:deadbeef', 'prefix added')
        GetPlayerIdentifierByType = nil
        a.eq(E.license(3), 'license:abc', 'identifier list fallback')
        GetPlayerIdentifierByType = saved
        a.eq(E.license(99), nil)
    end)

    t.test('ACE: console always allowed, players by grant, failures deny', function(a)
        Mock.reset()
        Mock.connect(4, 'D', { aces = { ['rpchat.logs'] = true } })
        a.truthy(E.isAceAllowed(0, 'anything'))
        a.truthy(E.isAceAllowed(4, 'rpchat.logs'))
        a.falsy(E.isAceAllowed(4, 'rpchat.mute'))
        local saved = IsPlayerAceAllowed
        IsPlayerAceAllowed = function() error('x') end
        a.falsy(E.isAceAllowed(4, 'rpchat.logs'))
        IsPlayerAceAllowed = saved
    end)

    t.test('routing bucket defaults to 0 when the native is missing', function(a)
        Mock.reset()
        Mock.connect(5, 'E', { bucket = 7 })
        a.eq(E.bucket(5), 7)
        local saved = GetPlayerRoutingBucket
        GetPlayerRoutingBucket = nil
        a.eq(E.bucket(5), 0)
        GetPlayerRoutingBucket = saved
    end)

    t.test('executeCommand strips the slash and reports a missing native', function(a)
        Mock.reset()
        a.truthy(E.executeCommand(6, '/tp 1 2 3'))
        a.eq(Mock.executed[1].line, 'tp 1 2 3')
        local saved = ExecutePlayerCommand
        ExecutePlayerCommand = nil
        a.falsy(E.executeCommand(6, '/tp'))
        ExecutePlayerCommand = saved
    end)

    t.test('registerCommand passes the text after the command name', function(a)
        local got
        E.registerCommand('adaptertest', function(src, rest) got = { src, rest } end)
        Mock.command(9, '/adaptertest   hello   there')
        a.eq(got[1], 9)
        a.eq(got[2], 'hello   there')
    end)

    t.test('files: save and load through resource files', function(a)
        a.truthy(E.saveFile('lcore-rpchat', 'logs/x.log', 'data'))
        a.eq(E.loadFile('lcore-rpchat', 'logs/x.log'), 'data')
        a.eq(E.loadFile('lcore-rpchat', 'nope'), nil)
    end)
end)

Test.suite('framework integration', function(t)
    local I = RPChat.Integration

    t.test('standalone: player names, everyone can chat, ACE departments, no items', function(a)
        Mock.reset()
        Mock.connect(1, 'PlainPlayer', { aces = { ['rpchat.department.police'] = true } })
        a.eq(I.framework(), nil)
        a.eq(I.characterName(1), 'PlainPlayer')
        a.truthy(I.canChat(1))
        a.truthy(I.isInDepartment(1, 'police'))
        a.falsy(I.isInDepartment(1, 'ems'))
        a.falsy(I.hasItem(1, 'radio'))
        a.truthy(I.hasItem(1, nil), 'no item needed')
    end)

    t.test('with lcore-core: character names, no character = no chat, jobs map to departments', function(a)
        Mock.reset()
        Mock.useFramework({
            [1] = { id = 11, fullName = 'John Smith', job = 'police', onDuty = false, items = { radio = 1 } },
        })
        Mock.connect(1, 'PlayerOne')
        Mock.connect(2, 'PlayerTwo')
        a.truthy(I.framework())
        a.eq(I.characterName(1), 'John Smith')
        a.eq(I.characterName(2), nil)
        a.eq(I.displayName(1, 'player'), 'PlayerOne')
        a.eq(I.displayName(2, 'character'), 'PlayerTwo', 'falls back to the player name')
        a.truthy(I.canChat(1))
        a.falsy(I.canChat(2), 'on the login screen')
        a.truthy(I.isInDepartment(1, 'police'))
        a.truthy(I.hasItem(1, 'radio'))
        a.falsy(I.hasItem(1, 'megaphone'))
        a.falsy(I.hasItem(2, 'radio'))
    end)

    t.test('requireOnDuty and the membership cache', function(a)
        Mock.reset()
        Mock.useFramework({ [1] = { id = 11, fullName = 'John Smith', job = 'police', onDuty = false } })
        Mock.connect(1, 'PlayerOne')
        RPChat.Config.departments.police.requireOnDuty = true
        a.falsy(I.isInDepartment(1, 'police'), 'off duty')
        Mock.chars[1].onDuty = true
        a.falsy(I.isInDepartment(1, 'police'), 'still cached')
        Mock.advance(RPChat.Config.departmentCacheSec * 1000 + 1)
        a.truthy(I.isInDepartment(1, 'police'), 'cache expired')
        RPChat.Config.departments.police.requireOnDuty = false
    end)

    t.test('a framework that throws is treated as absent per call, never crashing chat', function(a)
        Mock.reset()
        Mock.useFramework({})
        Mock.framework.getCharacter = function() error('framework broke') end
        Mock.connect(1, 'PlayerOne')
        a.eq(I.characterName(1), nil)
        a.eq(I.displayName(1, 'character'), 'PlayerOne')
    end)

    t.test("mode 'none' ignores a running framework", function(a)
        Mock.reset()
        Mock.useFramework({ [1] = { id = 1, fullName = 'John Smith' } })
        Mock.connect(1, 'PlayerOne')
        RPChat.Config.framework.mode = 'none'
        I.resetProbe()
        a.eq(I.characterName(1), 'PlayerOne')
        RPChat.Config.framework.mode = 'auto'
        I.resetProbe()
    end)
end)
