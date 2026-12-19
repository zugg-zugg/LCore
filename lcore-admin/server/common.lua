-- Shared helpers for lcore-admin: who is acting, who a target is, rank checks and staff
-- messages. Ported from Dashing's dashing_admin (server/main.lua), used with his permission.
-- A person is their account (players log in with one); bans also block their identifiers.

local U, DB = LCore.Util, LCore.DB

LCore.Admin = LCore.Admin or {}
local A = LCore.Admin

function A.cfg() return LCore.Config.Admin end

function A.now() return LCore.Platform.now() end

local function sessionOf(src)
    return src and LCore.Sessions.get(src) or nil
end

function A.identifiers(src)
    local ok, ids = pcall(GetPlayerIdentifiers, src)
    local out = {}
    if ok and type(ids) == 'table' then
        for _, id in ipairs(ids) do out[#out + 1] = id end
    end
    return out
end

function A.displayName(src)
    local s = sessionOf(src)
    local player = LCore.Platform.getName(src)
    local char = s and s.character and s.character.fullName
    if char and player then return ('%s (%s)'):format(char, player) end
    return char or (s and s.username) or player
end

-- Who is acting: a player (src), the console (0) or a staff member on the web panel (a table
-- from A.webActor). Functions here take any of them where they take `src`.
function A.isActor(v) return type(v) == 'table' and v.isActor == true end

function A.actor(src)
    if A.isActor(src) then return src end
    if not src or src == 0 then
        return { isActor = true, src = 0, account = nil, name = 'Console', label = 'console', via = 'console' }
    end
    local s = sessionOf(src)
    local name = (s and s.username) or LCore.Platform.getName(src) or ('#' .. src)
    return { isActor = true, src = src, account = s and s.accountId or nil, license = LCore.Platform.getLicense(src),
        name = name, label = (LCore.Platform.getName(src) or '?') .. '#' .. src, via = 'game' }
end

-- A staff member acting from the web panel: no player, the permissions of their role.
-- The panel has checked who they are; `role` is a key from Config.Server.roles.list.
function A.webActor(spec)
    spec = type(spec) == 'table' and spec or {}
    local level = 0
    for _, r in ipairs(LCore.Permissions.listRoles() or {}) do
        if r.key == spec.role then level = r.level or 0 end
    end
    local name = tostring(spec.name or 'web'):sub(1, 64)
    return { isActor = true, web = true, src = nil, account = U.toInteger(spec.account), name = name,
        role = spec.role, level = level, label = 'web:' .. name, via = 'web' }
end

-- The player behind an actor (0 for the console), or nil on the web panel.
function A.srcOf(who)
    if A.isActor(who) then return who.src end
    return tonumber(who) or 0
end

function A.online(src)
    src = U.toInteger(src)
    if not src or not LCore.Platform.exists(src) then return nil end
    local s = sessionOf(src)
    return {
        src = src,
        online = true,
        license = LCore.Platform.getLicense(src),
        account = s and s.accountId or nil,
        username = s and s.username or nil,
        characterId = s and s.character and s.character.id or nil,
        name = A.displayName(src),
        identifiers = A.identifiers(src),
    }
end

local function accountRow(where, value)
    return DB.single('SELECT id, username, last_license, created_license FROM lcore_core_accounts WHERE ' .. where .. ' LIMIT 1', { value })
end

local function offlineAccount(row)
    local license = (row.last_license ~= '' and row.last_license) or (row.created_license ~= '' and row.created_license) or nil
    return { online = false, account = U.toInteger(row.id), username = row.username, name = row.username,
        license = license, identifiers = license and { license } or {} }
end

-- A server id, a full identifier (license:...) or an account username.
function A.resolve(input)
    if input == nil or input == '' then return nil end
    input = tostring(input)
    local src = LCore.Platform.resolvePlayer(input)
    if src then return A.online(src) end
    if input:match('^%w+:.+') then
        local row = accountRow('last_license = ? ORDER BY last_login_at DESC', input) or accountRow('created_license = ?', input)
        if row then return offlineAccount(row) end
        if input:match('^license:') then return { online = false, license = input, name = input, identifiers = { input } } end
        return nil
    end
    local row = accountRow('username_lower = ?', input:lower())
    if not row then return nil end
    local id = U.toInteger(row.id)
    for _, s in ipairs(LCore.Sessions.all()) do
        if s.accountId == id then return A.online(s.src) end
    end
    return offlineAccount(row)
end

local function levelOf(who)
    if A.isActor(who) then
        if who.web then return who.level or 0 end
        who = who.src
    end
    if not who or who == 0 then return math.huge end
    return LCore.Permissions.staffLevel(who) or 0
end

function A.outranks(src, target)
    if not target or not target.src then return true end
    return levelOf(src) > (LCore.Permissions.staffLevel(target.src) or 0)
end

function A.staffRole(src)
    return LCore.Permissions.staffRole(src)
end

function A.can(src, perm)
    if A.isActor(src) then
        if src.web then return LCore.Permissions.roleHas(src.role, perm) end
        src = src.src
    end
    return LCore.Permissions.has(src or 0, perm)
end

function A.text(value, max)
    local s = U.trim(tostring(value or ''))
    if s == '' then return nil end
    return s:sub(1, max or A.cfg().maxReasonLength)
end

-- Seconds from '30m' / '2h' / '7d' / 'perm' (false), or nil if unreadable.
function A.banLength(text)
    if text == false then return false end
    if type(text) ~= 'string' then return nil end
    local low = text:lower()
    if low == 'perm' or low == 'permanent' then return false end
    local ms = U.parseDuration(low, 'd')
    if not ms or ms < 60000 then return nil end
    return math.floor(ms / 1000)
end

function A.formatSeconds(s)
    if not s then return 'permanent' end
    return U.formatDuration(s * 1000)
end

function A.formatDate(t)
    return os.date('!%Y-%m-%d %H:%M', t)
end

function A.say(src, text)
    src = A.srcOf(src)
    if not src or src == 0 then return LCore.Log.info('admin', '%s', text) end
    LCore.Platform.chat(src, text)
end

function A.reply(src, text, kind)
    src = A.srcOf(src)
    if not src or src == 0 then return LCore.Log.info('admin', '%s', text) end
    LCore.Notify.tip(src, text, kind or 'info')
end

function A.staffOnline(perm)
    local out = {}
    for _, src in ipairs(LCore.Platform.getPlayers()) do
        if A.can(src, perm) then out[#out + 1] = src end
    end
    return out
end

function A.tellStaff(perm, text, except)
    except = A.srcOf(except)
    for _, s in ipairs(A.staffOnline(perm)) do
        if s ~= except then A.say(s, text) end
    end
end

-- Where a person's records live: their account, else the licence they were seen with.
function A.ownerWhere(t, alias)
    local p = alias and (alias .. '.') or ''
    if t.account then return p .. 'account_id = ?', { t.account } end
    return p .. 'license = ?', { t.license or '' }
end

-- One log line per staff action, in the standard fields (lcore-core logs module):
--   actor ('console', name#src or web:name), actorAccount, via ('game'|'console'|'web'),
--   target (character acted on), targetAccount, targetName, targetSrc, reason, ok, error,
-- plus the action's own fields (ban, seconds, ticket, op, page, item, count...). Every
-- category is admin:<action>, so the admin:* policy (severity, retention) covers them all.
function A.log(action, who, t, fields)
    local actor = A.actor(who)
    local data = {}
    for k, v in pairs(fields or {}) do data[k] = v end
    data.actor, data.actorAccount, data.via = actor.label, actor.account, actor.via
    if not actor.src or actor.src == 0 then data.accountId = data.accountId or actor.account end
    if t then
        data.target = data.target or t.characterId
        data.targetAccount = data.targetAccount or t.account
        data.targetName = data.targetName or t.name or t.username
        data.targetSrc = data.targetSrc or t.src
    end
    local src = actor.src ~= 0 and actor.src or nil
    LCore.Logs.add('admin:' .. action, src, data)
end
