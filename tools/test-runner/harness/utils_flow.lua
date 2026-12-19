-- The parts ported from Dashing's dashing_utils that need players: staff roles, typed
-- commands, timed actions, server-to-client questions, the overall request limit, /theme and
-- the lcore-devtools commands. Runs in lcore-core, only in the offline harness.

LCore.Tests.suite('utils flow (harness)', function(t)
    local H = Harness
    local Perm = LCore.Permissions

    local STAFF, PLAYER, DEV = 41, 42, 43
    H.connect(STAFF, 'StaffOne', 'license:staff0041')
    H.connect(PLAYER, 'PlainOne', 'license:plain0042')
    H.connect(DEV, 'DevOne', 'license:dev00043')
    H.aces[STAFF] = { ['lcore.staff.admin'] = true }
    H.aces[DEV] = { ['lcore.staff.dev'] = true }
    t.cleanup(function()
        H.disconnect(STAFF) H.disconnect(PLAYER) H.disconnect(DEV)
        LCore.DB.exec("DELETE FROM lcore_core_logs WHERE category IN ('command:denied', 'rpc:flood', 'devtools:coords', 'devtools:diag')")
    end)

    local function settle() Wait(0) Wait(0) end

    t.test('roles include lower roles and grant permissions', function(a)
        local roles = Perm.roles(STAFF)
        a.truthy(roles.admin and roles.moderator and roles.support, 'admin includes moderator and support')
        a.falsy(roles.dev)
        local level, key = Perm.staffLevel(STAFF)
        a.eq(level, 60)
        a.eq(key, 'admin')
        a.truthy(Perm.has(STAFF, 'admin.ban'), 'own grant')
        a.truthy(Perm.has(STAFF, 'admin.kick'), 'grant of an included role')
        a.truthy(Perm.has(STAFF, 'lcore.admin'))
        a.falsy(Perm.has(STAFF, 'tickets.manage'), 'restricted to manager')
        a.falsy(Perm.has(PLAYER, 'admin.kick'))
        a.eq((Perm.staffLevel(PLAYER)), 0)
        a.truthy(Perm.has(0, 'tickets.manage'), 'console has everything')
        H.aces[PLAYER] = { ['zt.plain'] = true }
        a.truthy(Perm.has(PLAYER, 'zt.plain'), 'unlisted permissions fall back to ACE')
        H.aces[PLAYER] = nil
        -- Other resources ask lcore-core.
        a.truthy(exports['lcore-core']:hasPermission(DEV, 'dev.tools'))
        a.falsy(exports['lcore-core']:hasPermission(DEV, 'admin.ban'))
    end)

    t.test('typed commands check permission, arguments and cooldown', function(a)
        local got = {}
        LCore.Commands.register('zt_kick', {
            perm = 'admin.kick', throttle = 1000,
            args = { { name = 'target', type = 'player' }, { name = 'reason', type = 'rest' } },
        }, function(src, args) got[#got + 1] = args end)
        H.clearEvents()
        H.command(PLAYER, 'zt_kick ' .. STAFF .. ' spam')
        settle()
        a.eq(#got, 0)
        a.truthy((H.chatLines(PLAYER)[1] or ''):find("can't use", 1, true), 'denied in chat')
        a.eq(#LCore.Logs.recent({ category = 'command:denied' }), 1)
        H.command(STAFF, 'zt_kick')
        settle()
        a.truthy((H.chatLines(STAFF)[1] or ''):find('Use: /zt_kick <target> <reason>', 1, true), 'usage')
        H.command(STAFF, 'zt_kick 999 spam')
        settle()
        a.eq(#got, 0, 'unknown player refused')
        Wait(1100)
        H.command(STAFF, 'zt_kick license:plain0042 spamming chat')
        settle()
        a.eq(#got, 1)
        a.eq(got[1].target, PLAYER, 'resolved by identifier')
        a.eq(got[1].reason, 'spamming chat')
        H.clearEvents()
        H.command(STAFF, 'zt_kick ' .. PLAYER .. ' again')
        settle()
        a.eq(#got, 1, 'cooldown')
        a.truthy((H.chatLines(STAFF)[1] or ''):find('Slow down', 1, true))
    end)

    t.test('timed actions finish, block other actions and can be cancelled', function(a)
        local A = LCore.Actions
        local ended = {}
        H.clearEvents()
        local ok, id = A.start(PLAYER, { name = 'zt_work', label = 'Working hard', duration = 1000, cancelOnMove = false },
            function(done, reason) ended[#ended + 1] = { done = done, reason = reason } end)
        a.truthy(ok)
        local start = H.eventsFor(PLAYER, 'lcore-ui:action:start')[1]
        a.eq(start.args[1], id)
        a.eq(start.args[2], 'Working hard')
        local can, why = LCore.canAct(PLAYER, 'eat')
        a.falsy(can)
        a.eq(why, LCore.Config.Server.actions.busyMessage)
        local again, busy = A.start(PLAYER, { duration = 500 })
        a.falsy(again)
        a.eq(busy, 'busy')
        a.truthy(A.isBusy(PLAYER))
        Wait(1400)
        a.eq(#ended, 1)
        a.truthy(ended[1].done)
        a.falsy(A.isBusy(PLAYER))
        a.truthy(LCore.canAct(PLAYER, 'eat'))

        A.start(PLAYER, { duration = 5000, cancelOnMove = false }, function(done, reason) ended[#ended + 1] = { done = done, reason = reason } end)
        H.fire('lcore-core:action:cancel', STAFF, nil)
        a.truthy(A.isBusy(PLAYER), "another player can't cancel it")
        H.fire('lcore-core:action:cancel', PLAYER, nil)
        a.eq(ended[2].reason, 'cancelled')

        A.start(PLAYER, { duration = 5000, canCancel = false, cancelOnMove = false }, function(done, reason) ended[#ended + 1] = { done = done, reason = reason } end)
        H.fire('lcore-core:action:cancel', PLAYER, nil)
        a.truthy(A.isBusy(PLAYER), 'canCancel = false')
        local blocker = LCore.Hooks.on('player:canAct', function(allowed, src, action)
            if allowed == true and src == PLAYER and action == 'zt_locked' then return 'Locked.' end
        end)
        A.cancel(PLAYER, 'zt')
        a.eq(ended[3].reason, 'zt')
        local refused, msg = A.start(PLAYER, { act = 'zt_locked', duration = 500 })
        a.falsy(refused)
        a.eq(msg, 'Locked.')
        LCore.Hooks.off(blocker)
    end)

    t.test('the server can ask a client and only that client answers', function(a)
        local R = LCore.RPC
        local result
        H.clearEvents()
        local id = R.ask(DEV, 'zt:question', { n = 1 }, function(r) result = r end)
        local ask = H.eventsFor(DEV, 'lcore-core:ask')[1]
        a.eq(ask.args[1], id)
        a.eq(ask.args[2], 'zt:question')
        H.fire('lcore-core:answer', PLAYER, id, { ok = true, data = 'forged' })
        a.eq(result, nil, 'answer from another player ignored')
        H.fire('lcore-core:answer', DEV, id, { ok = true, data = { pong = 2 } })
        a.eq(result.data.pong, 2)

        local late
        R.ask(DEV, 'zt:silent', {}, function(r) late = r end)
        Wait(LCore.Config.Server.askTimeoutMs + 200)
        a.fails(late, 'timeout')

        local gone
        H.connect(44, 'Leaver', 'license:leave0044')
        R.ask(44, 'zt:q', {}, function(r) gone = r end)
        H.disconnect(44)
        a.fails(gone, 'left')
    end)

    t.test('one player flooding requests hits the overall limit', function(a)
        local cfg = LCore.Config.Server.requests
        local limited = 0
        for _ = 1, cfg.burst + 5 do
            local r = H.rpc(PLAYER, 'zt:nothing', {})
            if r.error == 'rate_limited' then limited = limited + 1 end
        end
        a.truthy(limited >= 5, 'refused past the burst: ' .. limited)
        a.eq(#LCore.Logs.recent({ category = 'rpc:flood' }), 1, 'logged once')
        Wait(3000)
        a.fails(H.rpc(PLAYER, 'zt:nothing', {}), 'unknown_rpc', 'the bucket refills')
    end)

    t.test('/theme tells the client', function(a)
        H.clearEvents()
        H.command(PLAYER, 'theme light')
        settle()
        a.eq(H.eventsFor(PLAYER, 'lcore-ui:theme')[1].args[1], 'light')
        H.command(PLAYER, 'theme')
        settle()
        a.eq(H.eventsFor(PLAYER, 'lcore-ui:theme')[2].args[1], 'toggle')
        H.command(PLAYER, 'theme purple')
        settle()
        a.eq(#H.eventsFor(PLAYER, 'lcore-ui:theme'), 2, 'bad mode refused')
    end)

    t.test('devtools: /coords, /notifytest and /diag', function(a)
        H.clearEvents()
        a.fails(H.rpc(DEV, 'devtools:coords', { x = 1, y = 2, z = 3, heading = 0 }), 'not_asked')
        H.command(DEV, 'coords v3 Pier end')
        settle()
        a.eq(H.pushes(DEV, 'devtools:coords')[1].fmt, 'v3')
        local res = a.ok(H.rpc(DEV, 'devtools:coords', { x = 10.5, y = -20.25, z = 3, heading = 90 }))
        a.eq(res.text, 'vector3(10.50, -20.25, 3.00)')
        local said = H.chatLines(DEV)
        a.truthy((said[#said] or ''):find('Pier end: vector3', 1, true))
        local logged = exports['lcore-core']:recentLogs({ category = 'devtools:coords' })
        a.eq(#logged, 1)
        a.eq(logged[1].resource, 'lcore-devtools')

        H.clearEvents()
        H.command(PLAYER, 'coords')
        settle()
        a.eq(#H.pushes(PLAYER, 'devtools:coords'), 0, 'needs dev.tools')
        a.fails(H.rpc(PLAYER, 'devtools:coords', { x = 1, y = 2, z = 3, heading = 0 }), 'forbidden')

        H.clearEvents()
        H.command(DEV, 'notifytest tip')
        settle()
        local tips = H.eventsFor(DEV, 'lcore-ui:notify')
        a.eq(#tips, 5)
        a.eq(tips[1].args[1], 'tip')

        H.clearEvents()
        H.command(0, 'diag db')
        settle()
        local lines = H.env('lcore-devtools').LCore.DevTools.runDiag(0, 'db')
        a.truthy(lines[2]:find('Schemas: ', 1, true) and lines[2]:find('logs 2', 1, true), lines[2])
    end)

    t.test('staff commands are logged with secret arguments masked', function(a)
        local name = 'zt_staff_' .. LCore.Tests.helpers.letters(5)
        t.cleanup(function() LCore.DB.exec('DELETE FROM lcore_core_logs WHERE category = ?', { 'admin:' .. name }) end)
        LCore.Commands.admin(name, { secret = { 2 } }, function() return 'Done.' end)
        Harness.command(0, name .. ' alice hunter22 extra')
        Wait(10)
        local row = LCore.Logs.recent({ category = 'admin:' .. name })[1]
        a.truthy(row, 'logged')
        local d = json.decode(row.data)
        a.eq(d.args, 'alice *** extra')
        a.eq(d.actor, 'console')
        a.eq(d.ok, true)
        a.eq(row.severity, 'notice', 'admin:* policy from config')
        for _, line in ipairs(Harness.logs) do
            a.falsy(line:find('hunter22', 1, true), 'the secret never reaches the console')
        end
    end)
end)
