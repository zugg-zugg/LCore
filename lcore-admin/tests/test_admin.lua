LCore.Tests.suite('admin', function(t)
    local A, DB = LCore.Admin, LCore.DB
    local H = LCore.Tests.helpers
    local S = A.Service
    local U = LCore.Util

    -- The newest admin:<action> log row, its data decoded.
    local function lastLog(action)
        LCore.Logs.recent({ limit = 1 })   -- writes the queued rows first
        local row = DB.single('SELECT * FROM lcore_core_logs WHERE category = ? ORDER BY id DESC LIMIT 1', { 'admin:' .. action })
        if not row then return nil end
        row.fields = row.data and json.decode(row.data) or {}
        return row
    end
    local function flag(accountId)
        return U.toInteger(DB.value('SELECT banned AS b FROM lcore_core_accounts WHERE id = ?', { accountId }, 'b'))
    end

    local alice = H.makeCharacter()
    t.cleanup(function()
        H.destroy(alice)
        DB.exec('DELETE FROM lcore_admin_bans WHERE account_id = ?', { alice.accountId })
        DB.exec('DELETE FROM lcore_admin_records WHERE account_id = ?', { alice.accountId })
        DB.exec('DELETE FROM lcore_admin_tickets WHERE account_id = ?', { alice.accountId })
        DB.exec("DELETE FROM lcore_admin_help WHERE title LIKE 'zt %'")
    end)

    t.test('an account username resolves to an offline person', function(a)
        local p = A.resolve(alice.username)
        a.truthy(p, 'resolved')
        a.eq(p.account, alice.accountId)
        a.eq(p.online, false)
    end)

    t.test('notes and bans land on the account record', function(a)
        a.ok(S.perform(0, 'note', { target = alice.username, text = 'zt note' }))
        local ban = a.ok(S.perform(0, 'ban', { target = alice.username, length = '2d', reason = 'zt reason' }))
        local id = ban.fields.ban
        a.truthy(id)
        local again = S.perform(0, 'ban', { target = alice.username, length = '2d', reason = 'zt again' })
        a.fails(again, 'already_banned')
        a.truthy(again.message:find('Already banned'), again.message)
        local found = A.findBan({}, alice.accountId)
        a.eq(LCore.Util.toInteger(found.id), id)
        local counts = A.countRecords({ account = alice.accountId })
        a.eq(counts.notes, 1)
        a.eq(counts.bans, 1)
        local hist = table.concat(A.history({ account = alice.accountId }), '\n')
        a.truthy(hist:find('zt reason'), hist)
    end)

    t.test('a ban sets the account flag; lifting the last one clears it', function(a)
        a.eq(flag(alice.accountId), 1, 'set by the ban')
        a.ok(S.perform(0, 'unban', { ban = alice.username }))
        a.eq(A.findBan({}, alice.accountId), nil)
        a.eq(flag(alice.accountId), 0, 'cleared with the last ban')
    end)

    t.test('a flagged account whose ban ran out is let in again', function(a)
        local ban = a.ok(S.perform(0, 'ban', { target = alice.username, length = '1h', reason = 'zt short' }))
        a.eq(flag(alice.accountId), 1)
        local verdict = LCore.Hooks.filter('account:banned', { banned = true }, alice.accountId)
        a.eq(verdict.banned, true)
        a.truthy(verdict.message:find('zt short', 1, true), 'the ban message, not the generic one')
        DB.exec('UPDATE lcore_admin_bans SET expires_at = ? WHERE id = ?', { A.now() - 5, ban.fields.ban })
        verdict = LCore.Hooks.filter('account:banned', { banned = true }, alice.accountId)
        a.eq(verdict.banned, false, 'expired: let in')
    end)

    t.test('staff actions log once, in the standard fields', function(a)
        LCore.Logs.recent({ limit = 1 })   -- writes the queued rows first
        local before = U.toInteger(DB.value("SELECT COUNT(*) AS n FROM lcore_core_logs WHERE category = 'admin:note'", nil, 'n'))
        a.ok(S.perform(0, 'note', { target = alice.username, text = 'zt fields' }))
        local row = lastLog('note')
        local after = U.toInteger(DB.value("SELECT COUNT(*) AS n FROM lcore_core_logs WHERE category = 'admin:note'", nil, 'n'))
        a.eq(after, before + 1, 'one row')
        a.eq(row.fields.actor, 'console')
        a.eq(row.fields.via, 'console')
        a.eq(row.fields.targetAccount, alice.accountId)
        a.eq(row.fields.ok, true)
        a.eq(row.fields.text, 'zt fields')
        a.eq(row.severity, 'notice', 'the admin:* policy')
        a.eq(lastLog('ban').severity, 'high', 'admin:ban is defined higher')
    end)

    t.test('refusals are logged too', function(a)
        a.fails(S.perform(999, 'kick', { target = alice.username, reason = 'x' }), 'denied')
        local row = lastLog('kick')
        a.eq(row.fields.ok, false)
        a.eq(row.fields.error, 'denied')
        a.fails(S.perform(0, 'warn', { target = 'nobody_zt_here' }), 'not_found')
        a.fails(S.perform(0, 'warn', { target = alice.username, reason = 'x' }), 'offline')
        a.fails(S.perform(0, 'nope', {}), 'unknown_action')
    end)

    t.test('the web panel acts as a role: its permissions, never in-game actions', function(a)
        local api = exports['lcore-admin']
        local mod = { account = alice.accountId, name = 'zt web', role = 'moderator' }
        local r = api:perform(mod, 'note', { target = alice.username, text = 'zt from web' })
        a.ok(r)
        local row = lastLog('note')
        a.eq(row.fields.actor, 'web:zt web')
        a.eq(row.fields.via, 'web')
        a.eq(U.toInteger(row.account_id), alice.accountId, 'the staff account on the row')
        a.fails(api:perform(mod, 'ban', { target = alice.username, length = '1d', reason = 'x' }), 'denied')
        a.fails(api:perform({ account = 1, name = 'x', role = 'admin' }, 'tp_to_player', { target = 1 }), 'in_game_only')
        a.fails(api:perform({ name = 'x' }, 'note', {}), 'invalid_actor')
        local names = {}
        for _, act in ipairs(api:actions()) do names[act.name] = act end
        a.truthy(names.ban and names.ban.perm == 'admin.ban')
        a.truthy(names.spectate.game)
    end)

    t.test('ban lengths: 7d, 30m and perm', function(a)
        a.eq(A.banLength('7d'), 7 * 86400)
        a.eq(A.banLength('30m'), 1800)
        a.eq(A.banLength('perm'), false)
        a.eq(A.banLength('soon'), nil)
    end)

    t.test('help pages: create, hide from players, move to trash', function(a)
        local r = a.ok(S.perform(0, 'help_save', { title = 'zt page', content = 'hello' }))
        local id = r.fields.page
        a.eq(lastLog('help_create').fields.page, id)
        a.truthy(A.Help.get(0, id))
        a.truthy(A.Help.edit(0, 'hide', id))
        a.eq(LCore.Util.toInteger(DB.value('SELECT hidden AS h FROM lcore_admin_help WHERE id = ?', { id }, 'h')), 1)
        a.truthy(A.Help.edit(0, 'delete', id))
        a.truthy(DB.value('SELECT deleted_at AS d FROM lcore_admin_help WHERE id = ?', { id }, 'd'))
    end)

    t.test('staff ticket ops: console can claim and close', function(a)
        local id = DB.insert([[INSERT INTO lcore_admin_tickets (account_id, license, name, title, category, severity, body, status, response, created_at, updated_at)
            VALUES (?, '', 'zt', 'zt help', 'question', 3, 'body', 'new', '', 1, 1)]], { alice.accountId })
        a.ok(S.perform(0, 'ticket', { op = 'claim', ticket = id }))
        a.ok(S.perform(0, 'ticket', { op = 'close', ticket = id, text = 'sorted' }))
        local row = lastLog('ticket')
        a.eq(row.fields.op, 'close')
        a.eq(row.fields.ticket, id)
        a.eq(row.fields.targetAccount, alice.accountId)
        a.eq(DB.value('SELECT status AS s FROM lcore_admin_tickets WHERE id = ?', { id }, 's'), 'closed')
    end)

    t.test('panel actions refuse without permission and on players who left', function(a)
        local r = A.runAction(999, 'kick', 1, { reason = 'x' })
        a.eq(r.ok, false)
        local r2 = A.runAction(0, 'freeze_player', 4242, {})
        a.eq(r2.ok, false)
        a.truthy(r2.msg:find('No player', 1, true), r2.msg)
    end)
end)
