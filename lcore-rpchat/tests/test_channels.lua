-- Channel radius and recipient logic.

local PL = RPChat.Pipeline
local C = RPChat.Config.channels

local function heard(id) return #Mock.messages(id) > 0 end

-- Positions are offset from the origin: VI:MP reports 0,0,0 for "no position yet".
local OX, OY, OZ = 1000, 1000, 10
local function at(dx, dy, dz) return { x = OX + (dx or 0), y = OY + (dy or 0), z = OZ + (dz or 0) } end

-- Places players along the x axis at the given distances from player 1.
local function lineUp(distances)
    Mock.reset()
    Mock.connect(1, 'Speaker', { pos = at() })
    for i, d in ipairs(distances) do
        Mock.connect(i + 1, 'P' .. (i + 1), { pos = at(d) })
    end
    RPChat.Spatial.rebuild()
    Mock.clearEvents()
end

Test.suite('channel radius', function(t)
    -- Rate limits are tested on their own; here they would only get in the way.
    local savedRate = RPChat.Config.rateLimit.messages
    RPChat.Config.rateLimit.messages = { max = 1000, per = 1000 }
    t.test('each proximity channel reaches exactly its radius', function(a)
        for _, id in ipairs({ 'local', 'whisper', 'low', 'shout', 'melong', 'melow', 'dolong', 'dolow' }) do
            local r = C[id].radius
            lineUp({ r - 0.01, r, r + 0.01 })
            a.ok(PL.send(1, id, 'testing ' .. id))
            a.truthy(heard(1), id .. ': sender sees own line')
            a.truthy(heard(2), id .. ': just inside')
            a.truthy(heard(3), id .. ': exactly at the radius')
            a.falsy(heard(4), id .. ': just outside')
        end
    end)

    t.test('distance is three-dimensional', function(a)
        Mock.reset()
        Mock.connect(1, 'Speaker', { pos = at() })
        Mock.connect(2, 'Above', { pos = at(0, 0, C['local'].radius + 1) })
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', 'hello up there'))
        a.falsy(heard(2))
    end)

    t.test('the grid finds neighbours across cell boundaries and far cells', function(a)
        local size = RPChat.Config.position.gridCellSize
        Mock.reset()
        Mock.connect(1, 'Edge', { pos = { x = size - 0.5, y = size - 0.5, z = 0 } })
        Mock.connect(2, 'Over', { pos = { x = size + 0.5, y = size + 0.5, z = 0 } })
        Mock.connect(3, 'Negative', { pos = { x = -0.5, y = -0.5, z = 0 } })
        Mock.connect(4, 'Far', { pos = { x = size * 5, y = 0, z = 0 } })
        RPChat.Spatial.rebuild()
        local near = RPChat.Spatial.nearPlayer(1, 2)
        local ids = {}
        for _, r in ipairs(near) do ids[#ids + 1] = r.src end
        a.has(ids, 1); a.has(ids, 2); a.hasnt(ids, 3); a.hasnt(ids, 4)
        Mock.clearEvents()
        a.ok(PL.send(3, 'shout', 'over here'))
        a.falsy(heard(4))
    end)

    t.test('players who moved since the last grid rebuild are still checked exactly', function(a)
        lineUp({ 5 })
        Mock.move(2, OX + 100, OY, OZ) -- walked away; grid not rebuilt yet
        a.ok(PL.send(1, 'local', 'still there?'))
        a.falsy(heard(2), 'fresh position is used for the distance check')
    end)

    t.test('routing buckets separate players at the same spot', function(a)
        Mock.reset()
        Mock.connect(1, 'A', { pos = at(), bucket = 0 })
        Mock.connect(2, 'B', { pos = at(1), bucket = 5 })
        Mock.connect(3, 'C', { pos = at(1, 1), bucket = 0 })
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', 'hi'))
        a.falsy(heard(2))
        a.truthy(heard(3))
    end)

    t.test('unknown sender position: echo to sender only (default) or everyone', function(a)
        Mock.reset()
        Mock.connect(1, 'NoPos')
        Mock.connect(2, 'Far', { pos = at(9999) })
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', 'where am I'))
        a.truthy(heard(1))
        a.falsy(heard(2))
        RPChat.Config.position.unknownFallback = 'global'
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', 'where am I now'))
        a.truthy(heard(2))
        RPChat.Config.position.unknownFallback = 'sender'
    end)

    t.test('client-reported positions are used when the server has none, with a speed check', function(a)
        Mock.reset()
        Mock.hasCoords = false
        Mock.connect(1, 'A')
        Mock.connect(2, 'B')
        local P = RPChat.Position
        a.truthy(P.needsReports(1))
        a.truthy(P.report(1, 0, 0, 0))
        a.truthy(P.report(2, 5, 0, 0))
        Mock.advance(1000)
        a.falsy(P.report(2, 5000, 0, 0), 'impossible speed')
        a.falsy(P.report(2, 0 / 0, 0, 0), 'NaN')
        a.falsy(P.report(2, 1e9, 0, 0), 'out of bounds')
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', 'reported'))
        a.truthy(heard(2))
        Mock.advance(16000)
        a.eq(P.of(2), nil, 'stale reports expire')
        a.truthy(P.report(2, 5000, 0, 0), 'large jump accepted after a long gap')
        Mock.hasCoords = true
    end)

    t.test('global OOC reaches everyone regardless of distance or position', function(a)
        lineUp({ 5000 })
        Mock.connect(9, 'NoPosition')
        Mock.clearEvents()
        a.ok(PL.send(1, 'ooc', 'anyone around?'))
        a.truthy(heard(2)); a.truthy(heard(9))
        local _, m = Mock.lastText(2)
        a.eq(m.prefix, '[OOC]')
    end)

    t.test('private messages reach only sender and target, by id or name', function(a)
        lineUp({ 1, 2 })
        a.ok(PL.send(1, 'private', '3 psst'))
        a.truthy(heard(3)); a.falsy(heard(2))
        local text, m = Mock.lastText(3)
        a.contains(text, '(to P3)')
        a.eq(m.to.id, 3)
        Mock.clearEvents()
        a.ok(PL.send(1, 'private', 'p2 hello by name'))
        a.truthy(heard(2)); a.falsy(heard(3))
        a.fails(PL.send(1, 'private', '1 me myself'), 'invalid')
        a.fails(PL.send(1, 'private', '77 nobody'), 'invalid')
        a.fails(PL.send(1, 'private', 'p hello'), 'invalid', 'ambiguous prefix')
    end)

    t.test('radio: everyone on the frequency hears, bystanders overhear, others do not', function(a)
        lineUp({ 1.0, 500, 600 })
        RPChat.API.setFrequency(1, 101.1)
        RPChat.API.setFrequency(3, 101.1)
        RPChat.API.setFrequency(4, 102.5)
        Mock.clearEvents()
        a.ok(PL.send(1, 'radio', 'radio check'))
        local text3 = Mock.lastText(3)
        a.contains(text3, '[101.1 MHz]')
        local text2, m2 = Mock.lastText(2)
        a.contains(text2, 'says (radio): radio check')
        a.eq(m2.ch, 'local')
        a.falsy(heard(4), 'other frequency')
    end)

    t.test('radio needs a tuned frequency', function(a)
        lineUp({})
        a.fails(PL.send(1, 'radio', 'hello?'), 'invalid')
    end)

    t.test('department: members and listening departments receive, others do not', function(a)
        Mock.reset()
        Mock.connect(1, 'Cop1', { aces = { ['rpchat.department.police'] = true } })
        Mock.connect(2, 'Cop2', { aces = { ['rpchat.department.police'] = true } })
        Mock.connect(3, 'Medic', { aces = { ['rpchat.department.ems'] = true } })
        Mock.connect(4, 'Civ')
        Mock.clearEvents()
        a.ok(PL.send(1, 'department', '10-4'))
        a.truthy(heard(2)); a.falsy(heard(3)); a.falsy(heard(4))
        a.contains(Mock.lastText(2), '[Police]')
        RPChat.Config.departments.police.hears = { 'ems' }
        Mock.clearEvents()
        a.ok(PL.send(1, 'department', 'need a medic'))
        a.truthy(heard(3), 'EMS listens to police')
        RPChat.Config.departments.police.hears = {}
        a.fails(PL.send(4, 'department', 'let me in'), 'invalid')
    end)

    t.test('members of two departments choose one with the first word', function(a)
        Mock.reset()
        Mock.connect(1, 'Both', { aces = { ['rpchat.department.police'] = true, ['rpchat.department.ems'] = true } })
        Mock.connect(2, 'Medic', { aces = { ['rpchat.department.ems'] = true } })
        Mock.clearEvents()
        a.ok(PL.send(1, 'department', 'ems on my way'))
        local text = Mock.lastText(2)
        a.contains(text, '[EMS]')
        a.contains(text, 'on my way')
    end)

    t.test('a player without a character neither sends nor receives (framework present)', function(a)
        Mock.reset()
        Mock.useFramework({ [1] = { id = 1, fullName = 'John Smith' } })
        Mock.connect(1, 'P1', { pos = at() })
        Mock.connect(2, 'P2', { pos = at(1) })
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', 'hello'))
        a.falsy(heard(2), 'login screen stays private')
        a.fails(PL.send(2, 'local', 'hi'), 'cannot_chat')
        a.contains(Mock.lastText(1), 'John Smith says: hello')
    end)

    t.test('scene: heard nearby now, revealed once to people who walk up later', function(a)
        lineUp({ 3, 200 })
        a.ok(PL.send(1, 'scene', 'A broken window, glass on the floor'))
        a.truthy(heard(2)); a.falsy(heard(3))
        Mock.move(3, OX + 5, OY, OZ)
        Mock.clearEvents()
        Mock.advance(2500)
        local text, m = Mock.lastText(3)
        a.contains(text, '[Scene] A broken window')
        a.truthy(m.scene)
        a.falsy(heard(2), 'not shown twice')
        Mock.clearEvents()
        Mock.advance(5000)
        a.falsy(heard(3), 'only once')
        a.eq(RPChat.Presence.clearScenes(1), 1)
    end)

    t.test('scene limit per player replaces the oldest', function(a)
        lineUp({})
        local max = RPChat.Config.scenes.maxPerPlayer
        for i = 1, max + 2 do a.ok(PL.send(1, 'scene', 'scene number ' .. i)) end
        a.eq(RPChat.Presence.sceneCount(), max)
    end)

    RPChat.Config.rateLimit.messages = savedRate
end)
