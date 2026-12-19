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

function A.actor(src)
    if not src or src == 0 then return { src = 0, account = nil, name = 'Console' } end
    local s = sessionOf(src)
    return { src = src, account = s and s.accountId or nil, license = LCore.Platform.getLicense(src),
        name = (s and s.username) or LCore.Platform.getName(src) or ('#' .. src) }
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

function A.outranks(src, target)
    if not src or src == 0 then return true end
    if not target or not target.src then return true end
    return (LCore.Permissions.staffLevel(src) or 0) > (LCore.Permissions.staffLevel(target.src) or 0)
end

function A.staffRole(src)
    return LCore.Permissions.staffRole(src)
end

function A.can(src, perm)
    return LCore.Permissions.has(src, perm)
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
    if not src or src == 0 then return LCore.Log.info('admin', '%s', text) end
    LCore.Platform.chat(src, text)
end

function A.reply(src, text, kind)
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
