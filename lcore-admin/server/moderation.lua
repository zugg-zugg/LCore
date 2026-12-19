-- Kick, warn, note, ban, unban and a person's record. Ported from Dashing's dashing_admin
-- (server/moderation.lua), used with his permission.

local A, DB, U = LCore.Admin, LCore.DB, LCore.Util

local Mod = {}
A.Mod = Mod

function Mod.target(src, arg, allowOffline)
    local t = A.resolve(arg)
    if not t then return nil, 'No player with that id' .. (allowOffline and ' (or use a username or license:...)' or '') end
    if not t.online and not allowOffline then return nil, 'That player is not online' end
    if not A.outranks(src, t) then return nil, 'You can\'t act on staff of your level or above' end
    return t
end

local function record(kind, actor, t, text)
    return DB.insertRow('lcore_admin_records', { kind = kind, account_id = t.account, license = t.license, name = t.name,
        text = text, staff_account = actor.account, staff_name = actor.name, created_at = A.now() })
end

local function who(t) return t.name or t.username or t.license end

function Mod.kick(src, arg, reason, quiet)
    local t, e = Mod.target(src, arg, false)
    if not t then return false, e end
    reason = A.text(reason)
    if not reason then return false, 'Give a reason' end
    local actor = A.actor(src)
    record('kick', actor, t, reason)
    if not quiet then LCore.Logs.add('admin:kick', src, { account = t.account, name = t.name, reason = reason }) end
    LCore.Platform.drop(t.src, 'Kicked: ' .. reason)
    A.tellStaff('admin.kick', ('[Staff] %s kicked %s: %s'):format(actor.name, who(t), reason))
    return true, 'Kicked'
end

function Mod.warn(src, arg, reason, quiet)
    local t, e = Mod.target(src, arg, false)
    if not t then return false, e end
    reason = A.text(reason)
    if not reason then return false, 'Give a reason' end
    local actor = A.actor(src)
    record('warn', actor, t, reason)
    if not quiet then LCore.Logs.add('admin:warn', src, { account = t.account, name = t.name, reason = reason }) end
    LCore.Notify.feed(t.src, reason, 'Staff warning')
    A.tellStaff('admin.warn', ('[Staff] %s warned %s: %s'):format(actor.name, who(t), reason))
    return true, 'Warning issued'
end

function Mod.note(src, arg, note, quiet)
    local t, e = Mod.target(src, arg, true)
    if not t then return false, e end
    note = A.text(note)
    if not note then return false, 'Write the note' end
    record('note', A.actor(src), t, note)
    if not quiet then LCore.Logs.add('admin:note', src, { account = t.account, text = note }) end
    return true, 'Note saved'
end

function Mod.ban(src, arg, seconds, reason)
    local t, e = Mod.target(src, arg, true)
    if not t then return false, e end
    if type(seconds) == 'string' then seconds = A.banLength(seconds) end
    if seconds == nil then return false, 'Length must be like 30m, 12h, 7d, 2w or perm' end
    if seconds == false and src ~= 0 and not A.can(src, 'admin.permban') then return false, 'You can\'t give permanent bans' end
    reason = A.text(reason)
    if not reason then return false, 'Give a reason' end
    local existing = A.findBan(t.identifiers, t.account)
    if existing then return false, ('Already banned (#%d)'):format(U.toInteger(existing.id)) end
    local actor = A.actor(src)
    local id, banErr = A.ban(actor, t, seconds or nil, reason)
    if not id then return false, 'Ban failed: ' .. tostring(banErr) end
    A.tellStaff('admin.ban', ('[Staff] %s banned %s (#%d, %s): %s'):format(actor.name, who(t), id, A.formatSeconds(seconds or nil), reason))
    return true, ('Banned #%d'):format(id), id
end

function Mod.unban(src, key)
    local actor = A.actor(src)
    local id, e = A.unban(actor, key)
    if not id then return false, e end
    A.tellStaff('admin.unban', ('[Staff] %s lifted ban #%d'):format(actor.name, id))
    return true, ('Lifted ban #%d'):format(id)
end

function A.history(t)
    local now = A.now()
    local out = {}
    local where, params = A.ownerWhere(t)
    local lim = A.cfg().historyLimit
    local p1 = U.deepCopy(params); p1[#p1 + 1] = lim
    for _, b in ipairs(DB.select('SELECT * FROM lcore_admin_bans WHERE ' .. where .. ' ORDER BY id DESC LIMIT ?', p1)) do
        local state
        local exp = U.toInteger(b.expires_at)
        if b.lifted_at then
            state = 'lifted by ' .. (b.lifted_by or '?')
        elseif exp and exp <= now then
            state = 'expired'
        else
            state = exp and ('active, ' .. A.formatSeconds(exp - now) .. ' left') or 'active, permanent'
        end
        out[#out + 1] = ('Ban #%d %s by %s (%s): %s'):format(U.toInteger(b.id), A.formatDate(U.toInteger(b.created_at)), b.staff_name or '?', state, b.reason)
    end
    local p2 = U.deepCopy(params); p2[#p2 + 1] = lim
    for _, r in ipairs(DB.select('SELECT * FROM lcore_admin_records WHERE ' .. where .. ' ORDER BY id DESC LIMIT ?', p2)) do
        out[#out + 1] = ('%s %s by %s: %s'):format(r.kind:upper(), A.formatDate(U.toInteger(r.created_at)), r.staff_name or '?', r.text)
    end
    local parts = { ('bans %d'):format(U.toInteger(DB.value('SELECT COUNT(*) AS n FROM lcore_admin_bans WHERE ' .. where, params, 'n')) or 0) }
    for _, c in ipairs(DB.select('SELECT kind, COUNT(*) AS n FROM lcore_admin_records WHERE ' .. where .. ' GROUP BY kind ORDER BY kind', params)) do
        parts[#parts + 1] = ('%ss %d'):format(c.kind, U.toInteger(c.n) or 0)
    end
    out[#out + 1] = 'Totals: ' .. table.concat(parts, ', ')
    return out
end

function A.countRecords(t)
    local where, params = A.ownerWhere(t)
    local function n(sql) return U.toInteger(DB.value(sql, params, 'n')) or 0 end
    return {
        warnings = n("SELECT COUNT(*) AS n FROM lcore_admin_records WHERE kind = 'warn' AND " .. where),
        notes = n("SELECT COUNT(*) AS n FROM lcore_admin_records WHERE kind = 'note' AND " .. where),
        bans = n('SELECT COUNT(*) AS n FROM lcore_admin_bans WHERE ' .. where),
        openTickets = n("SELECT COUNT(*) AS n FROM lcore_admin_tickets WHERE status <> 'closed' AND " .. where),
    }
end

local function done(ok, msg) return ok and LCore.ok({ message = msg }) or LCore.err('refused', msg) end

-- lcore-core logs every staff command as admin:<name> (who, arguments, outcome), so the
-- commands pass quiet and only the panel's actions log here.
function Mod.commands()
    local C = LCore.Commands
    local target = { name = 'target', type = 'string' }
    C.register('kick', { perm = 'admin.kick', args = { target, { name = 'reason', type = 'rest' } } },
        function(src, a) return done(Mod.kick(src, a.target, a.reason, true)) end)
    C.register('warn', { perm = 'admin.warn', args = { target, { name = 'reason', type = 'rest' } } },
        function(src, a) return done(Mod.warn(src, a.target, a.reason, true)) end)
    C.register('note', { perm = 'admin.notes.add', args = { target, { name = 'text', type = 'rest' } } },
        function(src, a) return done(Mod.note(src, a.target, a.text, true)) end)
    C.register('ban', { perm = 'admin.ban',
        args = { target, { name = 'length', type = 'duration', unit = 'd', permanent = true }, { name = 'reason', type = 'rest' } } },
        function(src, a)
            local seconds = a.length and math.floor(a.length / 1000) or false
            return done(Mod.ban(src, a.target, seconds, a.reason))
        end)
    C.register('unban', { perm = 'admin.unban', args = { { name = 'ban', type = 'string' } } },
        function(src, a) return done(Mod.unban(src, a.ban)) end)
    C.register('history', { perm = 'admin.notes.view', args = { target } }, function(src, a)
        local t = A.resolve(a.target)
        if not t then return LCore.err('not_found', 'No player with that id (or use a username or license:...)') end
        A.say(src, ('History: %s'):format(t.name or t.license or '?'))
        for _, line in ipairs(A.history(t)) do A.say(src, line) end
    end)
end
