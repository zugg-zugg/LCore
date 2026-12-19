-- Bans: by account and by every identifier a player was seen with. Checked at connect
-- (identifiers) and at login (account). Ported from Dashing's dashing_admin (server/bans.lua),
-- used with his permission.

local A, DB, U = LCore.Admin, LCore.DB, LCore.Util

local function banTypes()
    local t = {}
    for _, k in ipairs(A.cfg().banIdentifiers) do t[k] = true end
    return t
end

local function bannable(identifiers)
    local kinds, out, seen = banTypes(), {}, {}
    for _, id in ipairs(identifiers or {}) do
        local kind = type(id) == 'string' and id:match('^(%w+):')
        if kind and kinds[kind] and not seen[id] then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    return out
end

local ACTIVE = '(b.lifted_at IS NULL AND (b.expires_at IS NULL OR b.expires_at > ?))'
local ORDER = 'ORDER BY CASE WHEN b.expires_at IS NULL THEN 1 ELSE 0 END DESC, b.expires_at DESC LIMIT 1'

function A.findBan(identifiers, accountId)
    local now = A.now()
    if accountId then
        local b = DB.single('SELECT b.* FROM lcore_admin_bans b WHERE b.account_id = ? AND ' .. ACTIVE .. ' ' .. ORDER, { accountId, now })
        if b then return b end
    end
    local ids = bannable(identifiers)
    if #ids == 0 then return nil end
    local marks = {}
    for i = 1, #ids do marks[i] = '?' end
    local params = {}
    for i, id in ipairs(ids) do params[i] = id end
    params[#params + 1] = now
    return DB.single(([[SELECT b.* FROM lcore_admin_bans b JOIN lcore_admin_ban_identifiers i ON i.ban_id = b.id
        WHERE i.identifier IN (%s) AND ]]):format(table.concat(marks, ', ')) .. ACTIVE .. ' ' .. ORDER, params)
end

-- Adds identifiers to a ban (plain INSERTs after a read: MySQL has no INSERT OR IGNORE).
local function addIdentifiers(banId, ids)
    local have = {}
    for _, r in ipairs(DB.select('SELECT identifier FROM lcore_admin_ban_identifiers WHERE ban_id = ?', { banId })) do
        have[r.identifier] = true
    end
    local added = 0
    for _, id in ipairs(ids) do
        if not have[id] then
            have[id] = true
            DB.exec('INSERT INTO lcore_admin_ban_identifiers (ban_id, identifier) VALUES (?, ?)', { banId, id })
            added = added + 1
        end
    end
    return added
end

local function extend(banId, identifiers)
    return addIdentifiers(banId, bannable(identifiers))
end

-- The account's banned flag in lcore-core follows its bans: set with one, cleared when none
-- is active any more.
local function syncAccountFlag(accountId)
    accountId = U.toInteger(accountId)
    if not accountId then return end
    local active = DB.single('SELECT b.id FROM lcore_admin_bans b WHERE b.account_id = ? AND ' .. ACTIVE .. ' LIMIT 1', { accountId, A.now() })
    LCore.Accounts.setBanned(accountId, active ~= nil)
end
A.syncAccountFlag = syncAccountFlag

function A.banMessage(ban)
    local left = ban.expires_at and A.formatSeconds(U.toInteger(ban.expires_at) - A.now()) or 'permanent'
    local msg = A.cfg().banMessage:format(ban.reason, U.toInteger(ban.id), left)
    if A.cfg().appealText ~= '' then msg = msg .. ' ' .. A.cfg().appealText end
    return msg
end

-- Logged by the service ('ban'); returns the ban id, an error, and the identifiers blocked.
function A.ban(actor, target, seconds, reason)
    if not target.account and not target.license then return nil, 'no account or licence for that player' end
    local ids = bannable(target.identifiers)
    if #ids == 0 and target.license then ids = { target.license } end
    local now = A.now()
    local banId
    local ok, e = DB.transaction(function()
        banId = DB.insertRow('lcore_admin_bans', {
            account_id = target.account, license = target.license, name = target.name, reason = reason,
            staff_account = actor.account, staff_name = actor.name, created_at = now, expires_at = seconds and (now + seconds) or nil,
        })
        addIdentifiers(banId, ids)
        if target.account then LCore.Accounts.setBanned(target.account, true) end
    end)
    if not ok or not banId then return nil, 'database error' .. (e and (': ' .. tostring(e)) or '') end
    local ban = DB.single('SELECT * FROM lcore_admin_bans WHERE id = ?', { banId })
    if target.online then LCore.Platform.drop(target.src, A.banMessage(ban)) end
    LCore.Hooks.emit('admin:banned', banId, target.account, target.src)
    return U.toInteger(banId), nil, ids
end

function A.unban(actor, key)
    local ban
    local id = U.toInteger(key)
    if id then
        ban = DB.single('SELECT * FROM lcore_admin_bans WHERE id = ? AND lifted_at IS NULL', { id })
    else
        local t = A.resolve(key)
        if t then ban = A.findBan(t.identifiers, t.account) end
    end
    if not ban then return nil, 'no active ban found' end
    DB.exec('UPDATE lcore_admin_bans SET lifted_at = ?, lifted_by = ? WHERE id = ?', { A.now(), actor.name or 'unknown', ban.id })
    syncAccountFlag(ban.account_id)
    LCore.Hooks.emit('admin:unbanned', U.toInteger(ban.id), U.toInteger(ban.account_id))
    return U.toInteger(ban.id), nil, ban
end

local hooked = false
function A.startBans()
    if hooked then return end
    hooked = true
    AddEventHandler('playerConnecting', function(name, _, deferrals)
        local src = source
        if not deferrals then return end
        deferrals.defer()
        Wait(0)
        if not LCore.ready then return deferrals.done() end
        local identifiers = A.identifiers(src)
        local okq, ban = pcall(A.findBan, identifiers, nil)
        if not okq then
            LCore.Log.error('admin', 'ban check failed for %s: %s', tostring(name), tostring(ban))
            return deferrals.done()
        end
        if not ban then return deferrals.done() end
        local added = extend(ban.id, identifiers)
        A.log('ban_blocked', 0, nil, { ban = U.toInteger(ban.id), targetAccount = U.toInteger(ban.account_id), targetName = name,
            identifiers = identifiers, added = added, at = 'connect' })
        deferrals.done(A.banMessage(ban))
    end)

    -- lcore-core asks before turning a flagged account away: the ban's own message, or the
    -- flag is cleared when the ban has run out or was lifted elsewhere.
    LCore.Hooks.on('account:banned', function(verdict, accountId)
        local ban = A.findBan(nil, accountId)
        if not ban then return { banned = false } end
        A.log('ban_blocked', 0, nil, { ban = U.toInteger(ban.id), targetAccount = U.toInteger(accountId), at = 'login' })
        return { banned = true, message = A.banMessage(ban) }
    end)
end

-- A banned account is turned away at login, whatever machine it comes from.
function A.checkLogin(src, session)
    if not session or not session.accountId then return end
    local ban = A.findBan(A.identifiers(src), session.accountId)
    if not ban then return end
    extend(ban.id, A.identifiers(src))
    if U.toInteger(ban.account_id) == session.accountId then LCore.Accounts.setBanned(session.accountId, true) end
    A.log('ban_blocked', 0, nil, { ban = U.toInteger(ban.id), targetAccount = session.accountId, targetSrc = src, at = 'login' })
    SetTimeout(250, function() LCore.Platform.drop(src, A.banMessage(ban)) end)
end
