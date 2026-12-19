-- The parts ported from Dashing's dashing_characters: identity details, descriptions and
-- marks, staff approval, /examine, /changechar, per-character data (meta), character session
-- ids, the staff identity API, and downed/dead/respawn with saved health (life module).
-- Runs in lcore-core, only in the offline harness.

LCore.Tests.suite('characters flow (harness)', function(t)
    local H, C, Life = Harness, LCore.Characters, LCore.Life
    local letters = LCore.Tests.helpers.letters
    local cc, lc = LCore.Config.Core.characters, LCore.Config.Core.life

    local P1, P2, STAFF = 51, 52, 53
    local password = 'Chars1234pass'
    local users = { [P1] = 'cf_a' .. letters(6), [P2] = 'cf_b' .. letters(6), [STAFF] = 'cf_s' .. letters(6) }
    local ids = {}

    H.connect(P1, 'CharsOne', 'license:chars0051')
    H.connect(P2, 'CharsTwo', 'license:chars0052')
    H.connect(STAFF, 'CharsStaff', 'license:chars0053')
    H.aces[STAFF] = { ['lcore.staff.admin'] = true }

    local savedApproval, savedGiveUp = cc.approval, lc.giveUpSeconds
    t.cleanup(function()
        cc.approval, lc.giveUpSeconds = savedApproval, savedGiveUp
        for _, src in ipairs({ P1, P2, STAFF }) do H.disconnect(src) end
        for _, src in ipairs({ P1, P2, STAFF }) do
            local acc = LCore.DB.single('SELECT id FROM lcore_core_accounts WHERE username = ?', { users[src] })
            if acc then
                for _, ch in ipairs(LCore.DB.select('SELECT id FROM lcore_core_characters WHERE account_id = ?', { acc.id })) do
                    LCore.DB.exec('DELETE FROM lcore_core_character_attributes WHERE character_id = ?', { ch.id })
                    LCore.DB.exec('DELETE FROM lcore_core_character_life WHERE character_id = ?', { ch.id })
                end
                LCore.DB.exec('DELETE FROM lcore_core_characters WHERE account_id = ?', { acc.id })
                LCore.DB.exec('DELETE FROM lcore_core_accounts WHERE id = ?', { acc.id })
            end
        end
    end)

    local function settle() for _ = 1, 4 do Wait(0) end end
    local function lastChat(src) local l = H.chatLines(src) return l[#l] or '' end
    local function notifies(src, kind)
        local out = {}
        for _, e in ipairs(H.eventsFor(src, 'lcore-ui:notify')) do
            if e.args[1] == kind then out[#out + 1] = e.args end
        end
        return out
    end
    local function at(src, x, y)
        H.positions[src] = { x = x, y = y, z = 10.0 }
        Wait(3000)
        return H.rpc(src, 'characters:position', { x = x, y = y, z = 10.0, heading = 0.0 })
    end
    local function play(src, id)
        local r = H.rpc(src, 'characters:select', { id = id })
        settle()
        return r
    end

    local function create(src, extra)
        local input = {
            firstName = 'Cf' .. letters(6), lastName = 'Flow', age = 34, sex = 'female',
            backstory = 'Moved down from the north after the plant closed and never looked back.',
        }
        for k, v in pairs(extra or {}) do input[k] = v end
        return H.rpc(src, 'characters:create', input)
    end

    t.test('players log in to the select screen', function(a)
        for _, src in ipairs({ P1, P2, STAFF }) do
            a.ok(H.rpc(src, 'session:ready', {}))
            a.ok(H.rpc(src, 'auth:register', { username = users[src], password = password }))
            a.eq(LCore.Sessions.get(src).stage, 'select')
        end
    end)

    t.test('identity details, descriptions and marks are validated and stored', function(a)
        a.fails(create(P1, { height = 400 }), 'invalid_height')
        a.fails(create(P1, { nationality = 'Atlantean' }), 'invalid_nationality')
        a.fails(create(P1, { shortDescription = string.rep('x', cc.shortDescription.max + 1) }), 'invalid_text')
        a.fails(create(P1, { attributes = { { kind = 'Wings', text = 'Big ones' } } }), 'invalid_attributes')
        local res = a.ok(create(P1, {
            nationality = 'Cuban', height = 168, weight = 61,
            shortDescription = 'Short dark hair,\nalways in sunglasses',
            longDescription = 'Moves quickly.\r\n\r\n\r\n\r\nTalks quicker.',
            attributes = {
                { kind = 'Scar', location = 'Left hand', text = 'A thin white line across the knuckles' },
                { kind = 'Tattoo', location = 'Back', text = 'A koi fish', visible = false },
                { kind = 'Other', text = '   ' },
            },
        }))
        ids.p1 = res.character.id
        local ch = C.get(ids.p1)
        a.eq(ch.nationality, 'Cuban')
        a.eq(ch.height, 168)
        a.eq(ch.weight, 61)
        a.eq(ch.status, 'active')
        a.eq(ch.shortDescription, 'Short dark hair, always in sunglasses', 'one line')
        a.eq(ch.longDescription, 'Moves quickly.\n\nTalks quicker.', 'blank lines squeezed')
        a.eq(#C.attributes(ids.p1), 2, 'the empty mark is dropped')
        a.eq(#C.attributes(ids.p1, true), 1, 'one visible')
        -- Left out entirely: height and weight take the configured default.
        local plain = a.ok(create(P2))
        ids.p2 = plain.character.id
        a.eq(C.get(ids.p2).height, cc.height.default)
    end)

    t.test('/examine reads a nearby character, not a distant one', function(a)
        a.ok(play(P1, ids.p1))
        a.ok(play(P2, ids.p2))
        at(P1, 100.0, 100.0)
        at(P2, 102.0, 100.0)
        H.clearEvents()
        H.command(P2, 'examine ' .. P1)
        settle()
        local feed = notifies(P2, 'feed')[1]
        a.truthy(feed, 'a feed card')
        local text = feed and feed[2] or ''
        a.truthy(text:find('Looks about 35, female, 168 cm, 61 kg', 1, true), text)
        a.truthy(text:find('Scar (Left hand): A thin white line', 1, true), 'visible mark')
        a.falsy(text:find('koi', 1, true), 'hidden mark stays hidden')
        a.eq(feed and feed[3], C.get(ids.p1).fullName)
        at(P2, 300.0, 100.0)
        H.clearEvents()
        H.command(P2, 'examine ' .. P1)
        settle()
        a.eq(#notifies(P2, 'feed'), 0)
        a.truthy(lastChat(P2):find('too far', 1, true), lastChat(P2))
    end)

    t.test('per-character data: registered defaults, client copies, limits, saved', function(a)
        a.truthy(C.registerMeta('zt.mood', { default = 'calm', client = true }))
        a.truthy(C.registerMeta('zt.secret', { default = 0 }))
        a.eq(C.getMeta(P1, 'zt.mood'), 'calm', 'default')
        H.clearEvents()
        a.truthy(C.setMeta(P1, 'zt.mood', 'angry'))
        a.truthy(C.setMeta(P1, 'zt.secret', 7))
        local pushed = H.pushes(P1, 'character:meta')
        a.eq(#pushed, 1, 'only client keys are sent')
        a.eq(pushed[1].value, 'angry')
        local okBad, why = C.setMeta(P1, 'nodot', 1)
        a.falsy(okBad)
        a.eq(why, 'invalid_key')
        local okBig, whyBig = C.setMeta(P1, 'zt.big', string.rep('x', LCore.Config.Server.characterMeta.maxValueBytes + 10))
        a.falsy(okBig)
        a.eq(whyBig, 'too_large')
        -- Through the exports, as another resource would.
        local core = exports['lcore-core']
        a.eq(core:getCharacterMeta(P1, 'zt.secret'), 7)
        Wait(LCore.Config.Server.characterMeta.flushMs + 500)
        local stored = json.decode(LCore.DB.value('SELECT meta FROM lcore_core_characters WHERE id = ?', { ids.p1 }, 'meta'))
        a.eq(stored['zt.mood'], 'angry', 'flushed after the debounce')
        -- Offline characters too.
        a.truthy(C.setMetaByCharacter(ids.p2, 'zt.secret', 3))
        a.eq(C.getMeta(P2, 'zt.secret'), 3, 'online one goes through the session')
    end)

    t.test('/changechar saves and returns to select; the session id ends', function(a)
        local sid = C.sessionOf(P1)
        a.truthy(sid)
        a.truthy(exports['lcore-core']:isSessionActive(P1, sid))
        at(P1, 120.0, 130.0)
        H.clearEvents()
        H.command(P1, 'changechar')
        settle()
        local s = LCore.Sessions.get(P1)
        a.eq(s.stage, 'select')
        a.eq(s.character, nil)
        a.falsy(C.isSessionActive(P1, sid))
        a.eq(#H.pushes(P1, 'character:switching'), 1)
        local stages = H.pushes(P1, 'session:stage')
        a.eq(stages[#stages].stage, 'select')
        a.eq(math.floor(C.get(ids.p1).position.x), 120)
        -- Meta came back with the character.
        a.ok(play(P1, ids.p1))
        a.eq(C.getMeta(P1, 'zt.mood'), 'angry')
        local spawn = H.pushes(P1, 'character:spawn')
        a.eq(spawn[#spawn].meta['zt.mood'], 'angry', 'client keys in the spawn')
        a.eq(spawn[#spawn].meta['zt.secret'], nil, 'server-only keys are not')
        a.truthy(C.sessionOf(P1) ~= sid, 'a new session id')
        -- Cooldown.
        Wait(cc.changeCooldownSeconds * 1000 + 500)
        H.command(P1, 'changechar')
        settle()
        H.command(P1, 'changechar')
        settle()
        a.eq(LCore.Sessions.get(P1).stage, 'select')
        a.ok(play(P1, ids.p1))
        H.command(P1, 'changechar')
        settle()
        a.eq(LCore.Sessions.get(P1).stage, 'playing', 'cooldown holds the second one')
    end)

    t.test('staff approval: pending characters wait, approve and deny', function(a)
        cc.approval = true
        local pend = a.ok(create(STAFF))
        a.eq(pend.character.status, 'pending')
        a.eq(pend.screen.characters[1].status, 'pending', 'the card shows it')
        a.fails(H.rpc(STAFF, 'characters:select', { id = pend.character.id }), 'pending')
        H.clearEvents()
        H.command(P2, 'charpending')
        settle()
        a.truthy(lastChat(P2):find("can't use", 1, true), 'players cannot review')
        H.command(STAFF, 'charpending')
        settle()
        a.truthy(lastChat(STAFF):find('#' .. pend.character.id, 1, true), lastChat(STAFF))
        H.clearEvents()
        H.command(STAFF, 'charapprove ' .. pend.character.id)
        settle()
        a.eq(C.get(pend.character.id).status, 'active')
        a.eq(#H.pushes(STAFF, 'characters:refresh'), 1, 'the select screen is refreshed')
        a.truthy(#notifies(STAFF, 'tip') >= 1)
        ids.staff = pend.character.id
        local second = a.ok(create(STAFF))
        H.command(STAFF, 'chardeny ' .. second.character.id .. ' Name breaks the rules')
        settle()
        local denied = C.get(second.character.id)
        a.eq(denied.status, 'denied')
        a.eq(denied.reviewNote, 'Name breaks the rules')
        a.fails(H.rpc(STAFF, 'characters:select', { id = second.character.id }), 'not_playable')
        H.command(STAFF, 'charapprove ' .. second.character.id)
        settle()
        a.eq(C.get(second.character.id).status, 'denied', 'only pending ones can be reviewed')
        cc.approval = false
        a.eq(#LCore.Logs.recent({ category = 'characters:approve' }) >= 1, true)
    end)

    t.test('staff identity API: fields, edits, name checks', function(a)
        local fields = C.identityFields()
        local keys = {}
        for _, f in ipairs(fields) do keys[f.key] = f end
        a.truthy(keys.nationality and keys.height and keys.longDescription)
        a.eq(keys.height.max, cc.height.max)
        local id = exports['lcore-core']:getIdentity(ids.p1)
        a.eq(id.nationality, 'Cuban')
        a.eq(id.online, P1)
        a.eq(#id.attributes, 2)
        a.fails(C.updateIdentity(ids.p1, { height = 999 }, STAFF), 'invalid_height')
        a.fails(C.updateIdentity(ids.p1, { job = 'x' }, STAFF), 'unknown_field')
        a.fails(C.updateIdentity(ids.p1, { firstName = C.get(ids.p2).firstName, lastName = 'Flow' }, STAFF), 'name_taken')
        H.clearEvents()
        local r = a.ok(C.updateIdentity(ids.p1, { firstName = 'Renamed', height = 170 }, STAFF))
        a.eq(r.message, 'Updated first name and height.')
        a.eq(C.get(ids.p1).fullName, 'Renamed Flow')
        a.eq(H.displayNames[P1], 'Renamed Flow', 'online: display name follows')
        a.eq(LCore.Sessions.get(P1).character.height, 170, 'the session sees it')
        a.eq(#H.pushes(P1, 'character:updated'), 1)
    end)

    t.test('a death downs the character; it cannot act and cannot respawn yet', function(a)
        H.clearEvents()
        H.fire('playerDied', P1, P1, P2, 0)
        settle()
        a.eq(Life.state(P1), 'downed')
        local push = H.pushes(P1, 'life:state')[1]
        a.eq(push.state, 'downed')
        a.eq(push.bleedOut, lc.bleedOutSeconds)
        a.truthy(push.spot, 'returns to where they fell')
        local can, why = LCore.canAct(P1, 'examine')
        a.falsy(can)
        a.eq(why, 'You are downed.')
        H.command(P1, 'respawn')
        settle()
        a.truthy(lastChat(P1):find('You can respawn in', 1, true), lastChat(P1))
        -- Health is not kept while down.
        a.ok(H.rpc(P1, 'characters:position', { x = 1.0, y = 1.0, z = 1.0, health = 150 }))
        a.eq(LCore.Sessions.get(P1).health, nil)
        a.eq(#LCore.Logs.recent({ category = 'life:downed' }) >= 1, true)
    end)

    t.test('bleeding out kills; the state survives a relog', function(a)
        LCore.Sessions.get(P1).life.since = os.time() - lc.bleedOutSeconds - 1
        Life.tick()
        a.eq(Life.state(P1), 'dead')
        Wait(cc.changeCooldownSeconds * 1000 + 500)
        H.command(P1, 'changechar')
        settle()
        a.ok(play(P1, ids.p1))
        a.eq(Life.state(P1), 'dead', 'still dead after coming back')
        local spawn = H.pushes(P1, 'character:spawn')
        a.eq(spawn[#spawn].life.state, 'dead')
    end)

    t.test('/respawn sends a dead player to the nearest point', function(a)
        lc.respawnPoints = { { label = 'Far', x = 5000.0, y = 5000.0, z = 1.0 }, { label = 'Near', x = 10.0, y = 10.0, z = 1.0 } }
        H.clearEvents()
        H.command(P1, 'respawn')
        settle()
        lc.respawnPoints = {}
        a.eq(Life.state(P1), 'alive')
        local push = H.pushes(P1, 'life:state')
        a.eq(push[#push].effect, 'respawn')
        a.eq(push[#push].point.x, 10.0, 'nearest point')
        a.eq(LCore.DB.single('SELECT * FROM lcore_core_character_life WHERE character_id = ?', { ids.p1 }), nil, 'row cleared')
        a.truthy(LCore.canAct(P1, 'examine'))
    end)

    t.test('/revive is staff only and brings a downed player back where they are', function(a)
        H.fire('playerDied', P2, P2, 0, 0)
        settle()
        a.eq(Life.state(P2), 'downed')
        H.clearEvents()
        H.command(P1, 'revive ' .. P2)
        settle()
        a.eq(Life.state(P2), 'downed', 'players cannot revive')
        H.command(STAFF, 'revive ' .. P2)
        settle()
        a.eq(Life.state(P2), 'alive')
        local push = H.pushes(P2, 'life:state')
        a.eq(push[#push].effect, 'revive')
        a.eq(lastChat(STAFF), 'Revived.')
    end)

    t.test('giving up early is possible after giveUpSeconds', function(a)
        lc.giveUpSeconds = 60
        H.fire('playerDied', P2, P2, 0, 0)
        settle()
        LCore.Sessions.get(P2).life.since = os.time() - 61
        H.command(P2, 'respawn')
        settle()
        a.eq(Life.state(P2), 'alive')
        lc.giveUpSeconds = false
        H.fire('playerDied', P2, P2, 0, 0)
        settle()
        Wait(3500)
        H.command(P2, 'respawn')
        settle()
        a.truthy(lastChat(P2):find('wait for help', 1, true), lastChat(P2))
        lc.giveUpSeconds = savedGiveUp
        Life.revive(P2, STAFF)
    end)

    t.test('health is saved alive and restored on spawn', function(a)
        Wait(10000)
        a.ok(H.rpc(P2, 'characters:position', { x = 2.0, y = 2.0, z = 2.0, health = 142 }))
        a.eq(LCore.Sessions.get(P2).health, 142, 'kept while alive')
        H.command(P2, 'changechar')
        settle()
        a.eq(C.get(ids.p2).health, 142)
        Wait(11000)
        a.ok(play(P2, ids.p2))
        local spawn = H.pushes(P2, 'character:spawn')
        a.eq(spawn[#spawn].health, 142)
    end)
end)
