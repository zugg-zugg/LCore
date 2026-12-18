-- Conversation features, presence, logging, commands and the public API.

local PL = RPChat.Pipeline
local function at(dx, dy) return { x = 3000 + (dx or 0), y = 3000 + (dy or 0), z = 10 } end
local function heard(id) return #Mock.messages(id) > 0 end

local function presence(id, kind)
    local out = {}
    for _, e in ipairs(Mock.received(id, 'lcore-rpchat:presence')) do
        if not kind or e.args[1].type == kind then out[#out + 1] = e.args[1] end
    end
    return out
end

local function group()
    Mock.reset()
    Mock.useFramework({
        [1] = { id = 1, fullName = 'John Smith' },
        [2] = { id = 2, fullName = 'Jane Doe' },
        [3] = { id = 3, fullName = 'Jack Black' },
        [4] = { id = 4, fullName = 'Far Away' },
    })
    Mock.connect(1, 'PlayerOne', { pos = at() })
    Mock.connect(2, 'PlayerTwo', { pos = at(2) })
    Mock.connect(3, 'PlayerThree', { pos = at(3) })
    Mock.connect(4, 'PlayerFour', { pos = at(500) })
    RPChat.Spatial.rebuild()
    Mock.clearEvents()
end

Test.suite('conversation features', function(t)
    local savedRate = RPChat.Config.rateLimit.messages
    RPChat.Config.rateLimit.messages = { max = 1000, per = 1000 }

    t.test('quick actions render in their own style and format', function(a)
        group()
        a.ok(PL.send(1, 'me', 'waves.'))
        local text, m = Mock.lastText(2)
        a.eq(text, '* John Smith waves.')
        a.eq(m.style, 'action')
        a.ok(PL.send(1, 'do', 'The door is locked.'))
        a.eq(Mock.lastText(2), '* The door is locked. (( John Smith ))')
        a.ok(PL.send(1, 'ame', 'nods'))
        a.eq(Mock.lastText(2), '> John Smith nods')
    end)

    t.test('/try uses the configured odds and words', function(a)
        group()
        local savedRandom = RPChat.Engine.random
        RPChat.Engine.random = function() return 0.1 end
        a.ok(PL.send(1, 'try', 'pick the lock.'))
        a.eq(Mock.lastText(2), '* John Smith tries to pick the lock and succeeds.')
        RPChat.Engine.random = function() return 0.9 end
        a.ok(PL.send(1, 'try', 'climb the wall'))
        a.eq(Mock.lastText(2), '* John Smith tries to climb the wall and fails.')
        RPChat.Engine.random = savedRandom
    end)

    t.test('shout adds emphasis and is styled as shouting', function(a)
        group()
        a.ok(PL.send(1, 'shout', 'get down.'))
        local text, m = Mock.lastText(2)
        a.eq(text, 'John Smith shouts: get down!')
        a.eq(m.style, 'shout')
    end)

    t.test('@name addressing: everyone in range hears, the addressee is highlighted', function(a)
        group()
        local r = a.ok(PL.send(1, 'local', '@Jane can I talk to you?'))
        a.truthy(r.id)
        local text2, m2 = Mock.lastText(2)
        a.eq(text2, 'John Smith says (to Jane Doe): can I talk to you?')
        a.eq(m2.to.id, 2)
        local text3, m3 = Mock.lastText(3)
        a.eq(text3, text2, 'bystander hears the same line')
        a.eq(m3.to.id, 2, 'bystander sees who it was for')
        a.falsy(heard(4), 'out of range')
    end)

    t.test('@id, @First_Last and ambiguity', function(a)
        group()
        a.ok(PL.send(1, 'local', '@3 hey you'))
        local _, m = Mock.lastText(3)
        a.eq(m.to.id, 3)
        a.ok(PL.send(1, 'local', '@Jane_Doe hello'))
        _, m = Mock.lastText(2)
        a.eq(m.to.id, 2)
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', '@Ja hello both'))
        local sys = Mock.messages(1)[1]
        a.eq(sys.ch, 'system')
        a.contains(sys.segs[1].v, 'More than one')
        local _, plain = Mock.lastText(2)
        a.eq(plain.to, nil, 'sent without addressing')
    end)

    t.test('@name only matches people who can hear', function(a)
        group()
        a.ok(PL.send(1, 'local', '@Far are you there'))
        local _, m = Mock.lastText(2)
        a.eq(m.to, nil)
        a.falsy(heard(4))
    end)

    t.test('replies quote the parent and join its thread', function(a)
        group()
        local first = a.ok(PL.send(1, 'local', 'Anyone seen my dog?'))
        local reply = a.ok(PL.send(2, 'local', 'Yes, by the pier.', { replyTo = first.id }))
        local _, m = Mock.lastText(1)
        a.eq(m.reply.id, first.id)
        a.eq(m.reply.name, 'John Smith')
        a.eq(m.reply.excerpt, 'Anyone seen my dog?')
        a.eq(m.thread, first.id)
        a.ok(PL.send(3, 'local', 'Big brown one?', { replyTo = reply.id }))
        _, m = Mock.lastText(1)
        a.eq(m.thread, first.id, 'replies to replies stay in the thread')
    end)

    t.test('you can only reply to messages you received', function(a)
        group()
        local secret = a.ok(PL.send(1, 'whisper', 'psst'))
        a.fails(PL.send(4, 'local', 'replying blind', { replyTo = secret.id }), 'bad_reply')
        a.fails(PL.send(2, 'local', 'too old', { replyTo = 999999 }), 'bad_reply')
    end)

    t.test('ignore hides a player everywhere until unignored; it follows the license', function(a)
        group()
        a.ok(PL.command(2, 'ignore', '1', {}, '/ignore 1', false))
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', 'hello Jane'))
        a.falsy(heard(2))
        a.truthy(heard(3))
        a.fails(PL.send(1, 'private', '2 hi'), 'invalid')
        local list = PL.command(2, 'ignorelist', '', {}, '/ignorelist', false)
        a.contains(list.data.message, 'PlayerOne')
        a.ok(PL.command(2, 'unignore', '1', {}, '/unignore 1', false))
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', 'hello again'))
        a.truthy(heard(2))
    end)

    t.test('typing indicator goes to nearby players only and respects privacy', function(a)
        group()
        Mock.fire('lcore-rpchat:typing', 1, true)
        a.eq(#presence(2, 'typing'), 1)
        a.eq(presence(2, 'typing')[1].on, true)
        a.eq(presence(2, 'typing')[1].name, 'John Smith')
        a.eq(#presence(4, 'typing'), 0, 'out of range')
        a.eq(Mock.state['1:rpchat:typing'], true)
        Mock.fire('lcore-rpchat:typing', 1, true)
        a.eq(#presence(2, 'typing'), 1, 'no repeat while still typing')
        a.ok(PL.send(1, 'local', 'done typing'))
        a.eq(presence(2, 'typing')[2].on, false, 'sending clears it')
        Mock.clearEvents()
        Mock.fire('lcore-rpchat:prefs', 1, { shareTyping = false })
        Mock.fire('lcore-rpchat:typing', 1, true)
        a.eq(#presence(2, 'typing'), 0, 'player opted out')
        RPChat.Config.typing.enabled = false
        Mock.fire('lcore-rpchat:prefs', 1, { shareTyping = true })
        Mock.fire('lcore-rpchat:typing', 1, true)
        a.eq(#presence(2, 'typing'), 0, 'admin switch off')
        RPChat.Config.typing.enabled = true
    end)

    t.test('typing expires on its own', function(a)
        group()
        Mock.fire('lcore-rpchat:typing', 1, true)
        Mock.advance((RPChat.Config.typing.timeoutSec + 2) * 1000)
        local list = presence(2, 'typing')
        a.eq(list[#list].on, false)
    end)

    t.test('AFK after the timeout, visible to nearby players, cleared by activity', function(a)
        group()
        local A = RPChat.Config.afk
        Mock.advance((A.timeoutSec + A.checkIntervalSec * 2) * 1000)
        a.truthy(RPChat.API.isAfk(1))
        a.eq(Mock.state['1:rpchat:afk'], true)
        local list = presence(2, 'afk')
        a.truthy(#list > 0)
        a.truthy(#list[#list].list >= 1)
        local selfMsgs = presence(1, 'self')
        a.eq(selfMsgs[#selfMsgs].afk, true)
        Mock.clearEvents()
        a.ok(PL.send(1, 'local', 'back now'))
        a.falsy(RPChat.API.isAfk(1))
        local backs = 0
        for _, m in ipairs(Mock.messages(2)) do
            if m.ch == 'system' and m.segs[1].v:find('is back', 1, true) then backs = backs + 1 end
        end
        a.eq(backs, 1, 'nearby player told')
    end)

    t.test('moving counts as activity', function(a)
        group()
        local A = RPChat.Config.afk
        for _ = 1, math.ceil(A.timeoutSec / A.checkIntervalSec) + 2 do
            Mock.players[1].pos.x = Mock.players[1].pos.x + 2
            Mock.advance(A.checkIntervalSec * 1000)
        end
        a.falsy(RPChat.API.isAfk(1))
        a.truthy(RPChat.API.isAfk(2), 'player who stood still')
    end)

    t.test('unknown slash commands are forwarded; native calls never loop', function(a)
        group()
        a.ok(PL.submit(1, '/tp 10 20 30', {}))
        a.eq(Mock.executed[1].line, 'tp 10 20 30')
        local r = PL.command(1, 'nosuch', '', {}, '/nosuch', true)
        a.fails(r, 'unknown_command')
        a.eq(#Mock.executed, 1)
        RPChat.Config.forwardUnknownCommands = false
        a.fails(PL.submit(1, '/tp 1 2 3', {}), 'unknown_command')
        RPChat.Config.forwardUnknownCommands = true
    end)

    t.test('channel commands work from the chat window and the built-in chat', function(a)
        group()
        a.ok(PL.submit(1, '/me stretches', {}))
        a.eq(Mock.lastText(2), '* John Smith stretches')
        Mock.command(1, '/s hey')
        a.eq(Mock.lastText(2), 'John Smith shouts: hey!')
        Mock.command(1, '/l plain local via alias')
        a.eq(Mock.lastText(2), 'John Smith says: plain local via alias')
    end)

    t.test("built-in chat lines are cancelled and routed through the pipeline", function(a)
        group()
        local cancelled = Mock.fire('chatMessage', 1, 1, 'PlayerOne', 'typed in the old chat')
        a.truthy(cancelled)
        a.eq(Mock.lastText(2), 'John Smith says: typed in the old chat')
    end)

    t.test('/chathelp lists only what the player may use', function(a)
        group()
        local r = PL.command(1, 'chathelp', '', {}, '/chathelp', false)
        local usages, byUsage = {}, {}
        for _, e in ipairs(r.data.entries) do
            usages[#usages + 1] = e.usage
            byUsage[e.usage] = e
        end
        local all = table.concat(usages, '|')
        a.contains(all, '/me <text>')
        for _, u in ipairs({ '/melong <text>', '/melow <text>', '/dolong <text>', '/dolow <text>', '/shout <text>', '/low <text>' }) do a.contains(all, u) end
        a.falsy(all:find('/chatmute', 1, true))
        a.falsy(all:find('/dep ', 1, true), 'not in a department')
        -- every entry has a one-line description, and aliases are listed
        for _, e in ipairs(r.data.entries) do a.truthy(e.text ~= '', e.usage .. ' has no description') end
        a.eq(byUsage['/local <text>'].text, RPChat.Config.channels['local'].description)
        a.contains(table.concat(byUsage['/local <text>'].aliases, ' '), '/say')
        a.contains(table.concat(byUsage['/radio <frequency|off>'].aliases, ' '), '/freq')
        -- the player gets the list as a client event for the help window
        local sent = false
        for _, ev in ipairs(Mock.clientEvents) do
            if ev.name == 'lcore-rpchat:help' and ev.target == 1 then sent = true end
        end
        a.truthy(sent, 'help event sent to the player')
    end)

    t.test('staff see staff commands in /chathelp; the console gets text', function(a)
        group()
        Mock.players[1].aces['rpchat.admin'] = true
        local r = PL.command(1, 'chathelp', '', {}, '/chathelp', false)
        local staffSeen = false
        for _, e in ipairs(r.data.entries) do if e.group == 'Staff' and e.usage:find('/chatmute', 1, true) then staffSeen = true end end
        a.truthy(staffSeen)
        Mock.players[1].aces['rpchat.admin'] = nil
        local c = PL.command(0, 'chathelp', '', {}, '/chathelp', false)
        a.contains(c.data.message, '/chatlog')
    end)

    t.test('replies can be switched off for the whole server', function(a)
        group()
        local features = RPChat.Config.ui.features
        local first = PL.send(1, 'local', 'reply to me')
        features.replies = false
        local r = PL.submit(2, 'sure', { replyTo = first.data.id })
        features.replies = true
        a.falsy(r.ok)
        a.eq(r.error, 'replies_off')
        local r2 = PL.submit(2, 'sure thing', { replyTo = first.data.id })
        a.truthy(r2.ok, r2.message)
    end)

    RPChat.Config.rateLimit.messages = savedRate
end)

Test.suite('server log', function(t)
    local savedRate = RPChat.Config.rateLimit.messages
    RPChat.Config.rateLimit.messages = { max = 1000, per = 1000 }
    local LF = RPChat.LogFormat

    t.test('messages are buffered, flushed in one go and searchable by channel/character/player/time', function(a)
        group()
        -- Move past lines logged by earlier suites, so "from=1m" sees only this test's.
        Mock.advance(2 * 60 * 1000)
        group()
        PL.send(1, 'local', 'log line one')
        PL.send(2, 'ooc', 'log line two')
        PL.send(1, 'whisper', 'secret plans')
        RPChat.API.setFrequency(3, 120.5)
        PL.send(3, 'radio', 'radio log')
        a.truthy(RPChat.LogStore.pending() >= 4)
        Mock.advance(RPChat.Config.logging.flushMs + 1)
        a.eq(RPChat.LogStore.pending(), 0)
        local recs = RPChat.API.searchLog('ch=whisper from=1m')
        a.eq(#recs, 1)
        a.eq(recs[1].character, 'John Smith')
        a.eq(recs[1].player, 'PlayerOne')
        a.eq(#RPChat.API.searchLog('char=jane from=1m'), 1)
        a.eq(#RPChat.API.searchLog('player=3 from=1m'), 1)
        a.eq(RPChat.API.searchLog('player=3 from=1m')[1].target, 'freq:120.5')
        a.eq(#RPChat.API.searchLog('from=1m log line'), 2)
        a.eq(#RPChat.API.searchLog('to=2000-01-01'), 0)
        local none, e = RPChat.API.searchLog('from=bogus')
        a.eq(none, nil)
        a.contains(e, 'time')
    end)

    t.test('/chatlog shows results to staff in chat', function(a)
        group()
        Mock.players[1].aces['rpchat.logs'] = true
        PL.send(2, 'local', 'evidence line')
        Mock.clearEvents()
        local r = PL.command(1, 'chatlog', 'text=evidence', {}, '/chatlog text=evidence', false)
        a.ok(r)
        local shown = false
        for _, m in ipairs(Mock.messages(1)) do
            if m.segs[1].v:find('evidence line', 1, true) and m.segs[1].v:find('Jane Doe', 1, true) then shown = true end
        end
        a.truthy(shown)
    end)

    t.test('/chatlog export writes LCRP1 lines the parser reads back', function(a)
        group()
        PL.send(1, 'local', 'export me\twith a tab')
        PL.send(2, 'local', 'and me')
        local r = PL.command(0, 'chatlog', 'export text=me', {}, '/chatlog export text=me', true)
        a.ok(r)
        local path
        for k in pairs(Mock.files) do if k:find('chatlog%-') then path = k end end
        a.truthy(path, 'file written')
        local records, bad = LF.search(Mock.files[path], {})
        a.eq(bad, 0)
        a.truthy(#records >= 2)
        local found = false
        for _, rec in ipairs(records) do if rec.text == 'export me with a tab' then found = true end end
        a.truthy(found, 'sanitised text survives the round trip')
    end)

    t.test('retention removes old rows; excluded channels are not logged', function(a)
        group()
        RPChat.Config.channels['me'].log = false
        RPChat.Registry.channel('me').log = false
        PL.send(1, 'me', 'not logged')
        RPChat.LogStore.flush()
        a.eq(#RPChat.API.searchLog('text="not logged"'), 0)
        RPChat.Registry.channel('me').log = nil
        RPChat.Config.channels['me'].log = nil
        local before = #RPChat.API.searchLog('', 5000)
        a.truthy(before > 0)
        Mock.baseSec = Mock.baseSec + (RPChat.Config.logging.retentionDays + 1) * 86400
        local removed = RPChat.LogStore.prune()
        a.eq(removed, before)
        Mock.baseSec = Mock.baseSec - (RPChat.Config.logging.retentionDays + 1) * 86400
    end)

    RPChat.Config.rateLimit.messages = savedRate
end)

Test.suite('public API and hooks', function(t)
    local savedRate = RPChat.Config.rateLimit.messages
    RPChat.Config.rateLimit.messages = { max = 1000, per = 1000 }

    t.test('every API function is exported', function(a)
        for name in pairs(RPChat.API) do
            if name ~= 'exportAll' then a.truthy(Mock.exported[name], 'export ' .. name) end
        end
    end)

    t.test('another resource adds a channel with commands; it goes when that resource stops', function(a)
        group()
        Mock.invoker = 'phone-resource'
        local r = Mock.export('registerChannel', 'phone', {
            kind = 'direct', format = '[SMS] {name}{to}: {text}', commands = { 'sms' }, color = '#55FF55',
        })
        a.ok(r)
        Mock.invoker = nil
        Mock.command(1, '/sms 2 running late')
        a.eq(Mock.lastText(2), '[SMS] John Smith (to Jane Doe): running late')
        Mock.fire('onResourceStop', '', 'phone-resource')
        a.eq(RPChat.Registry.channel('phone'), nil)
        a.eq(RPChat.Registry.command('sms'), nil)
    end)

    t.test('invalid channel definitions are refused with a reason', function(a)
        a.fails(Mock.export('registerChannel', 'bad id!', { kind = 'global', format = 'x' }), 'invalid_channel')
        a.fails(Mock.export('registerChannel', 'noradius', { kind = 'proximity', format = '{text}' }), 'invalid_channel')
        a.fails(Mock.export('registerChannel', 'badcolor', { kind = 'global', format = '{text}', color = 'red' }), 'invalid_channel')
    end)

    t.test('custom commands and transforms', function(a)
        group()
        Mock.export('registerTransform', 'upper', function(ctx) ctx.text = ctx.text:upper() end)
        Mock.export('registerChannel', 'robot', { kind = 'proximity', radius = 10, format = '{name} beeps: {text}', transform = 'upper', commands = { 'beep' } })
        Mock.export('registerCommand', 'roll', { handler = function(src) return 'You rolled a 4 (' .. src .. ')' end, help = '/roll' })
        a.ok(PL.submit(1, '/beep hello there', {}))
        a.eq(Mock.lastText(2), 'John Smith beeps: HELLO THERE')
        a.ok(PL.submit(1, '/roll', {}))
        a.eq(Mock.lastText(1), 'You rolled a 4 (1)')
        RPChat.API.removeChannel('robot')
        RPChat.API.removeCommand('roll')
    end)

    t.test('beforeMessage hooks can edit or cancel; message hooks see the result', function(a)
        group()
        local seen
        local h1 = Mock.export('on', 'beforeMessage', function(ctx)
            if ctx.text:find('forbidden', 1, true) then return false, 'Not here.' end
            ctx.text = ctx.text:gsub('colour', 'color')
        end)
        local h2 = Mock.export('on', 'message', function(msg) seen = msg end)
        local r = PL.send(1, 'local', 'a forbidden word')
        a.fails(r, 'cancelled')
        a.eq(r.message, 'Not here.')
        a.ok(PL.send(1, 'local', 'nice colour'))
        a.eq(Mock.lastText(2), 'John Smith says: nice color')
        a.eq(seen.text, 'nice color')
        a.eq(seen.channel, 'local')
        a.truthy(#seen.recipients >= 3)
        Mock.export('on', 'beforeMessage', function() error('hook bug') end)
        a.ok(PL.send(1, 'local', 'a failing hook does not block chat'))
        a.truthy(Mock.export('off', h1))
        a.truthy(Mock.export('off', h2))
        RPChat.Registry.reset()
        RPChat.Registry.loadConfig()
        RPChat.Commands.loadConfig()
    end)

    t.test('sendMessage, sendSystem, mute and frequency helpers', function(a)
        group()
        a.ok(Mock.export('sendMessage', 1, 'local', 'from another resource'))
        a.eq(Mock.lastText(2), 'John Smith says: from another resource')
        a.fails(Mock.export('sendMessage', 1, 'nope', 'x'), 'unknown_channel')
        a.truthy(Mock.export('sendSystem', 2, 'Server restart in 5 minutes', 'info'))
        local text, m = Mock.lastText(2)
        a.eq(text, 'Server restart in 5 minutes')
        a.eq(m.style, 'system')
        a.falsy(Mock.export('sendSystem', 2, '   '))
        a.ok(Mock.export('mute', 2, 5, 'api'))
        a.truthy(Mock.export('isMuted', 2))
        a.ok(Mock.export('sendMessage', 2, 'local', 'bypass mute', { bypass = true }))
        a.truthy(Mock.export('unmute', 2))
        a.truthy(Mock.export('setFrequency', 2, 155.55))
        a.eq(Mock.export('getFrequency', 2), 155.6)
        a.falsy(Mock.export('setFrequency', 2, 5000))
        a.eq(Mock.export('findPlayer', 'jane'), 2)
    end)

    t.test('client config contains display data only', function(a)
        group()
        local cfg = RPChat.Net.clientConfig(1)
        a.eq(cfg.you, 1)
        a.truthy(#cfg.channels > 5)
        for _, c in ipairs(cfg.channels) do
            a.eq(c.radius, nil, 'no radii sent to clients')
            a.eq(c.permission, nil)
        end
        a.eq(cfg.ui.openKey, RPChat.Config.ui.openKey)
        a.truthy(cfg.needsVehicle, 'megaphone needs vehicle reports')
        a.eq(cfg.logging, nil)
    end)

    t.test('malformed client events are ignored', function(a)
        group()
        Mock.fire('lcore-rpchat:send', 1, { not_a = 'string' })
        Mock.fire('lcore-rpchat:send', 1, 'hello', 'not a table')
        Mock.fire('lcore-rpchat:typing', 1, 'yes')
        Mock.fire('lcore-rpchat:prefs', 1, 'x')
        Mock.fire('lcore-rpchat:pos', 1, 'a', 'b', 'c')
        Mock.fire('lcore-rpchat:send', 1, string.rep('x', 5000))
        a.eq(Mock.errors, 0)
        a.eq(Mock.lastText(1), 'That message is far too long.')
        Mock.fire('lcore-rpchat:send', 1, 'valid line', { channel = 'whisper', replyTo = 'x' })
        a.eq(Mock.lastText(2), 'John Smith whispers: valid line')
    end)

    t.test('ready sends the client config and state', function(a)
        group()
        Mock.fire('lcore-rpchat:ready', 2)
        a.eq(#Mock.received(2, 'lcore-rpchat:init'), 1)
        a.eq(#Mock.received(2, 'lcore-rpchat:state'), 1)
        a.eq(Mock.received(2, 'lcore-rpchat:needPos')[1].args[1], false)
    end)

    RPChat.Config.rateLimit.messages = savedRate
end)

Test.suite('chat tabs config', function(t)
    t.test('ui.tabs reaches the client, and its default tabs name real channels', function(a)
        local tabs = RPChat.Config.ui.tabs
        a.truthy(type(tabs) == 'table', 'ui.tabs exists')
        a.truthy(type(tabs.max) == 'number' and tabs.max >= 0, 'ui.tabs.max is a number')
        for i, tab in ipairs(tabs.defaults or {}) do
            a.truthy(type(tab.name) == 'string' and tab.name ~= '', ('default tab %d has a name'):format(i))
            for _, ch in ipairs(tab.channels or {}) do
                a.truthy(RPChat.Config.channels[ch] ~= nil, ('default tab %d: unknown channel %s'):format(i, ch))
            end
        end
        local cfg = RPChat.Net.clientConfig(1)
        a.truthy(type(cfg.ui.tabs) == 'table', 'sent to the client with ui')
    end)
end)
