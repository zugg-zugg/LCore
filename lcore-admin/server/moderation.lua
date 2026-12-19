-- Kick, warn, note, ban, unban and a person's record, as service actions (server/service.lua).
-- Ported from Dashing's dashing_admin (server/moderation.lua), used with his permission.

local A, DB, U = LCore.Admin, LCore.DB, LCore.Util

local Mod = {}
A.Mod = Mod

local function record(kind, actor, t, text)
    return DB.insertRow('lcore_admin_records', { kind = kind, account_id = t.account, license = t.license, name = t.name,
        text = text, staff_account = actor.account, staff_name = actor.name, created_at = A.now() })
end

local function who(t) return t.name or t.username or t.license end

local S = A.Service

S.define('kick', { perm = 'admin.kick', target = 'online', outrank = true, run = function(actor, t, p)
    local reason = A.text(p.reason)
    if not reason then return false, 'Give a reason', { error = 'no_reason' } end
    record('kick', actor, t, reason)
    LCore.Platform.drop(t.src, 'Kicked: ' .. reason)
    A.tellStaff('admin.kick', ('[Staff] %s kicked %s: %s'):format(actor.name, who(t), reason))
    return true, 'Kicked', { reason = reason }
end })

S.define('warn', { perm = 'admin.warn', target = 'online', outrank = true, run = function(actor, t, p)
    local reason = A.text(p.reason)
    if not reason then return false, 'Give a reason', { error = 'no_reason' } end
    record('warn', actor, t, reason)
    LCore.Notify.feed(t.src, reason, 'Staff warning')
    A.tellStaff('admin.warn', ('[Staff] %s warned %s: %s'):format(actor.name, who(t), reason))
    return true, 'Warning issued', { reason = reason }
end })

S.define('note', { perm = 'admin.notes.add', target = 'any', outrank = true, run = function(actor, t, p)
    local note = A.text(p.text or p.reason)
    if not note then return false, 'Write the note', { error = 'no_text' } end
    record('note', actor, t, note)
    return true, 'Note saved', { text = note }
end })

S.define('ban', { perm = 'admin.ban', target = 'any', outrank = true, run = function(actor, t, p)
    local seconds = p.seconds
    if seconds == nil then seconds = A.banLength(p.length) end
    if seconds == nil then return false, 'Length must be like 30m, 12h, 7d, 2w or perm', { error = 'bad_length' } end
    if seconds == false and not A.can(actor, 'admin.permban') then
        return false, 'You can\'t give permanent bans', { error = 'no_permban' }
    end
    local reason = A.text(p.reason)
    if not reason then return false, 'Give a reason', { error = 'no_reason' } end
    local existing = A.findBan(t.identifiers, t.account)
    if existing then return false, ('Already banned (#%d)'):format(U.toInteger(existing.id)), { error = 'already_banned', ban = U.toInteger(existing.id) } end
    local id, banErr, ids = A.ban(actor, t, seconds or nil, reason)
    if not id then return false, 'Ban failed: ' .. tostring(banErr), { error = 'ban_failed' } end
    A.tellStaff('admin.ban', ('[Staff] %s banned %s (#%d, %s): %s'):format(actor.name, who(t), id, A.formatSeconds(seconds or nil), reason))
    return true, ('Banned #%d'):format(id), { ban = id, seconds = seconds or 'perm', reason = reason, identifiers = ids }
end })

-- params.ban: a ban number, or a player (id, username, license:...) whose active ban to lift.
S.define('unban', { perm = 'admin.unban', run = function(actor, _, p)
    local id, e, ban = A.unban(actor, p.ban or p.target)
    if not id then return false, e, { error = 'no_ban' } end
    A.tellStaff('admin.unban', ('[Staff] %s lifted ban #%d'):format(actor.name, id))
    return true, ('Lifted ban #%d'):format(id), { ban = id, targetAccount = U.toInteger(ban.account_id), targetName = ban.name }
end })

S.define('history', { perm = 'admin.notes.view', target = 'any', log = false, run = function(_, t)
    return true, ('History: %s'):format(t.name or t.license or '?'), { lines = A.history(t) }
end })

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

local function result(r)
    if r.ok then return LCore.ok({ message = r.data.message }) end
    return r
end

-- The service logs each action, so the commands turn lcore-core's own command log off.
function Mod.commands()
    local C = LCore.Commands
    local target = { name = 'target', type = 'string' }
    local function cmd(name, perm, args, params)
        C.register(name, { perm = perm, audit = false, args = args }, function(src, a)
            return result(S.perform(src, name, params(a)))
        end)
    end
    cmd('kick', 'admin.kick', { target, { name = 'reason', type = 'rest' } }, function(a) return { target = a.target, reason = a.reason } end)
    cmd('warn', 'admin.warn', { target, { name = 'reason', type = 'rest' } }, function(a) return { target = a.target, reason = a.reason } end)
    cmd('note', 'admin.notes.add', { target, { name = 'text', type = 'rest' } }, function(a) return { target = a.target, text = a.text } end)
    cmd('ban', 'admin.ban', { target, { name = 'length', type = 'duration', unit = 'd', permanent = true }, { name = 'reason', type = 'rest' } },
        function(a) return { target = a.target, seconds = a.length and math.floor(a.length / 1000) or false, reason = a.reason } end)
    cmd('unban', 'admin.unban', { { name = 'ban', type = 'string' } }, function(a) return { ban = a.ban } end)
    C.register('history', { perm = 'admin.notes.view', audit = false, args = { target } }, function(src, a)
        local r = S.perform(src, 'history', { target = a.target })
        if not r.ok then return r end
        A.say(src, r.data.message)
        for _, line in ipairs(r.data.fields.lines) do A.say(src, line) end
    end)
end
