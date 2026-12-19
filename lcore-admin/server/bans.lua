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

local function extend(banId, identifiers)
    local have = {}
    for _, r in ipairs(DB.select('SELECT identifier FROM lcore_admin_ban_identifiers WHERE ban_id = ?', { banId })) do
        have[r.identifier] = true
    end
    local added = 0
    for _, id in ipairs(bannable(identifiers)) do
        if not have[id] then
            DB.exec('INSERT OR IGNORE INTO lcore_admin_ban_identifiers (ban_id, identifier) VALUES (?, ?)', { banId, id })
            added = added + 1
        end
    end
    return added
end

function A.banMessage(ban)
    local left = ban.expires_at and A.formatSeconds(U.toInteger(ban.expires_at) - A.now()) or 'permanent'
    local msg = A.cfg().banMessage:format(ban.reason, U.toInteger(ban.id), left)
    if A.cfg().appealText ~= '' then msg = msg .. ' ' .. A.cfg().appealText end
    return msg
end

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
        for _, id in ipairs(ids) do
            DB.exec('INSERT OR IGNORE INTO lcore_admin_ban_identifiers (ban_id, identifier) VALUES (?, ?)', { banId, id })
        end
    end)
    if not ok or not banId then return nil, 'database error' .. (e and (': ' .. tostring(e)) or '') end
    local ban = DB.single('SELECT * FROM lcore_admin_bans WHERE id = ?', { banId })
    LCore.Logs.add('admin:banned', actor.src, { ban = banId, account = target.account, license = target.license, name = target.name,
        reason = reason, seconds = seconds or 'perm', identifiers = ids })
    if target.online then LCore.Platform.drop(target.src, A.banMessage(ban)) end
    LCore.Hooks.emit('admin:banned', banId, target.account, target.src)
    return U.toInteger(banId)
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
    LCore.Logs.add('admin:unbanned', actor.src, { ban = ban.id, account = ban.account_id, license = ban.license })
    return U.toInteger(ban.id)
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
        LCore.Logs.add('admin:banblocked', nil, { ban = ban.id, name = name, identifiers = identifiers, added = added })
        deferrals.done(A.banMessage(ban))
    end)
end

-- A banned account is turned away at login, whatever machine it comes from.
function A.checkLogin(src, session)
    if not session or not session.accountId then return end
    local ban = A.findBan(A.identifiers(src), session.accountId)
    if not ban then return end
    extend(ban.id, A.identifiers(src))
    LCore.Logs.add('admin:banblocked', src, { ban = ban.id, account = session.accountId })
    SetTimeout(250, function() LCore.Platform.drop(src, A.banMessage(ban)) end)
end
