-- Based on Atomik0's vimp-discord (vimp-essentials, MIT): the verified discord:<id> identifier,
-- the bot's one-member lookups, the join rules and roles given as principals.
--
-- VI:MP (0.3.5 and later) gives a player who linked their Discord in the launcher the
-- identifier discord:<id>, proven by resources.vimp.app before playerConnecting. This file:
--   * decides who may join by their Discord (join rule),
--   * gives Discord roles as LCore staff roles (group.<role>) while the player is on,
--   * writes what it decides to LCore's logs (discord:*).

LCore.Discord = {}
local D = LCore.Discord
local U = LCore.Util

local API = 'https://discord.com/api/v10'
local AGENT = 'DiscordBot (https://github.com/zugg-zugg/LCore, 1.0.0)'
local JOIN_RULES = { anyone = true, linked = true, member = true, role = true }

local cache = {}    -- discord id -> { member, roles = { [roleId] = true }, at }
local granted = {}  -- discord id -> { roles = { [lcoreRole] = true }, at }
local warned = {}

-- Seams for the tests: the HTTP call and the console command.
function D.http(url, method, body, headers)
    if type(PerformHttpRequestAwait) ~= 'function' then return 0, nil, nil, 'PerformHttpRequestAwait is missing (VI:MP 0.3.5+)' end
    return PerformHttpRequestAwait(url, method, body, headers)
end
function D.exec(line)
    ExecuteCommand(line)
end
function D.now() return os.time() end

local function warnOnce(key, text)
    if warned[key] then return end
    warned[key] = true
    LCore.Log.warn('discord', '%s', text)
    LCore.Logs.add('discord:problem', nil, { error = key, message = text })
end

local function list(text)
    local out = {}
    for item in tostring(text or ''):gmatch('[^,%s]+') do out[#out + 1] = item end
    return out
end

-- Settings: config.lua, then the server.cfg convars over it.
local S = {}
function D.load()
    local cfg = LCore.Config.Discord or {}
    S.token = U.trim(GetConvar('lcore_discord_token', ''))
    S.guild = U.trim(GetConvar('lcore_discord_guild', cfg.guildId or ''))
    local join = U.trim(GetConvar('lcore_discord_join', cfg.join or 'anyone'))
    if not JOIN_RULES[join] then
        LCore.Log.warn('discord', 'lcore_discord_join "%s" is not anyone, linked, member or role: using anyone', join)
        join = 'anyone'
    end
    S.join = join
    S.joinRoles = {}
    local joinRoles = GetConvar('lcore_discord_join_roles', '')
    for _, r in ipairs(joinRoles ~= '' and list(joinRoles) or cfg.joinRoles or {}) do
        if tostring(r):match('^%d+$') then S.joinRoles[#S.joinRoles + 1] = tostring(r) end
    end
    S.roles = {}
    local map = GetConvar('lcore_discord_roles', '')
    if map ~= '' then
        for _, pair in ipairs(list(map)) do
            local id, key = pair:match('^(%d+)=([%w_%-]+)$')
            if id then S.roles[id] = key else LCore.Log.warn('discord', 'lcore_discord_roles: "%s" is not <roleId>=<role>', pair) end
        end
    else
        for id, key in pairs(cfg.roles or {}) do S.roles[tostring(id)] = tostring(key) end
    end
    S.messages = cfg.messages or {}
    S.letInWhenDown = cfg.letInWhenDiscordDown == true
    S.cacheFor = math.max(30, tonumber(cfg.cacheSeconds) or 300)
    S.botReady = S.token ~= '' and S.guild:match('^%d+$') ~= nil
    S.needsBot = S.join == 'member' or S.join == 'role'
    if S.join == 'role' and #S.joinRoles == 0 then
        LCore.Log.warn('discord', 'join rule "role" with no lcore_discord_join_roles: nobody with Discord can join')
    end
    cache, warned = {}, {}
    return S
end

local function count(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

function D.settings()
    return { join = S.join, guild = S.guild, botReady = S.botReady, joinRoles = #S.joinRoles, mappedRoles = count(S.roles) }
end

-- Only digits: the id goes into a console command (add_principal).
function D.idOf(src)
    local ident = LCore.Platform.getIdentifier(src, 'discord')
    return ident and ident:match('^discord:(%d+)$') or nil
end

-- One member of the guild. Returns { member, roles } or nil and why.
function D.fetchMember(id)
    if not S.botReady then return nil, 'no_bot' end
    local okCall, status, body, _, errorBody = pcall(D.http, ('%s/guilds/%s/members/%s'):format(API, S.guild, id), 'GET', '',
        { ['Authorization'] = 'Bot ' .. S.token, ['User-Agent'] = AGENT })
    if not okCall then return nil, 'request_failed' end
    local okJson, answer = pcall(json.decode, body or errorBody or '')
    if not okJson or type(answer) ~= 'table' then answer = {} end
    status = tonumber(status) or 0
    if status == 200 then
        local roles = {}
        for _, r in ipairs(answer.roles or {}) do roles[tostring(r)] = true end
        return { member = true, roles = roles }
    elseif status == 404 and tonumber(answer.code) == 10007 then
        return { member = false, roles = {} }
    elseif status == 401 then
        warnOnce('bad_token', 'Discord refused the bot token (lcore_discord_token): reset it in the Developer Portal')
        return nil, 'bad_token'
    elseif status == 403 or status == 404 then
        warnOnce('not_in_guild', ('the bot cannot read members of Discord server %s: invite it, and check lcore_discord_guild'):format(S.guild))
        return nil, 'not_in_guild'
    elseif status == 429 then
        return nil, 'rate_limited'
    end
    return nil, 'status_' .. status
end

-- The last answer for an id, without asking Discord (exports cannot wait).
function D.cached(id) return cache[id] end

function D.lookup(id, fresh)
    local c = cache[id]
    if c and not fresh and D.now() - c.at < S.cacheFor then return c end
    local info, why = D.fetchMember(id)
    if not info then return nil, why end
    info.at = D.now()
    cache[id] = info
    return info
end

-- The LCore roles a member's Discord roles give (only roles lcore-core knows).
function D.rolesFor(info)
    local known = {}
    for _, r in ipairs(LCore.Permissions.listRoles()) do known[r.key] = true end
    local out = {}
    for roleId, key in pairs(S.roles) do
        if info and info.roles[roleId] then
            if known[key] then out[key] = true
            else warnOnce('unknown_role_' .. key, ('lcore_discord_roles maps to "%s", which is not an LCore role'):format(key)) end
        end
    end
    return out
end

local function canGrant()
    if type(IsPrincipalAceAllowed) ~= 'function' then return true end
    local me = 'resource.' .. LCore.resource
    return IsPrincipalAceAllowed(me, 'command.add_principal') and IsPrincipalAceAllowed(me, 'command.remove_principal')
end

D.canGrant = canGrant

local function names(set)
    local out = {}
    for k in pairs(set) do out[#out + 1] = k end
    table.sort(out)
    return out
end

-- Gives exactly `roles` (LCore role keys) to identifier.discord:<id>, taking back the rest.
function D.apply(id, roles, src, why)
    local old = granted[id] and granted[id].roles or {}
    local added, removed = {}, {}
    for k in pairs(old) do if not roles[k] then removed[#removed + 1] = k end end
    for k in pairs(roles) do if not old[k] then added[#added + 1] = k end end
    if #added == 0 and #removed == 0 then
        if granted[id] then granted[id].at = D.now() end
        return
    end
    if not canGrant() then
        warnOnce('no_ace', ('cannot give Discord roles: add to server.cfg: add_ace resource.%s command.add_principal allow, and the same for command.remove_principal'):format(LCore.resource))
        return
    end
    table.sort(added)
    table.sort(removed)
    for _, k in ipairs(removed) do D.exec(('remove_principal identifier.discord:%s group.%s'):format(id, k)) end
    for _, k in ipairs(added) do D.exec(('add_principal identifier.discord:%s group.%s'):format(id, k)) end
    granted[id] = next(roles) and { roles = roles, at = D.now() } or nil
    LCore.Logs.add('discord:roles', src, { discordId = id, added = added, removed = removed, roles = names(roles), reason = why })
end

function D.granted(id)
    return granted[id] and names(granted[id].roles) or {}
end

local function hasAny(roles, wanted)
    for _, r in ipairs(wanted) do if roles[r] then return true end end
    return false
end

-- Decides a joining player. Returns allowed, message (when refused), reason, info.
function D.checkJoin(id)
    local msg = S.messages
    if not id then
        if S.join == 'anyone' then return true end
        return false, msg.notLinked, 'not_linked'
    end
    if not S.botReady then
        if S.needsBot then
            warnOnce('no_bot', 'the join rule needs the bot: set lcore_discord_token and lcore_discord_guild')
            if not S.letInWhenDown then return false, msg.unavailable, 'no_bot' end
        end
        return true
    end
    local info, why = D.lookup(id, true)
    if not info then
        if S.needsBot and not S.letInWhenDown then return false, msg.unavailable, 'discord_unreachable:' .. tostring(why) end
        return true, nil, 'discord_unreachable:' .. tostring(why)
    end
    if S.needsBot and not info.member then return false, msg.notMember, 'not_member', info end
    if S.join == 'role' and not hasAny(info.roles, S.joinRoles) then return false, msg.noRole, 'no_join_role', info end
    return true, nil, nil, info
end

-- Asks Discord again for an online player and updates their roles.
function D.refresh(src, why)
    local id = D.idOf(src)
    if not id or not S.botReady then return false end
    local info = D.lookup(id, true)
    if not info then return false end
    D.apply(id, D.rolesFor(info), src, why or 'refresh')
    return true
end

function D.online(id)
    for _, p in ipairs(LCore.Platform.getPlayers()) do
        if D.idOf(tonumber(p)) == id then return true end
    end
    return false
end

-- Connect, leave and the periodic re-read ---------------------------------------------------

local hooked, running = false, false

function D.onConnecting(name, deferrals, src)
    deferrals.defer()
    Wait(0)
    local id = D.idOf(src)
    if S.join ~= 'anyone' or (id and S.botReady) then deferrals.update('Checking your Discord...') end
    local allowed, message, reason, info = D.checkJoin(id)
    local license = LCore.Platform.getLicense(src)
    if not allowed then
        LCore.Log.info('discord', '%s turned away (%s)', tostring(name), tostring(reason))
        LCore.Logs.add('discord:refused', nil, { name = tostring(name):sub(1, 64), discordId = id, license = license, reason = reason, rule = S.join })
        return deferrals.done(message)
    end
    if reason then LCore.Logs.add('discord:unchecked', nil, { name = tostring(name):sub(1, 64), discordId = id, license = license, reason = reason }) end
    if id and info then D.apply(id, D.rolesFor(info), nil, 'join') end
    deferrals.done()
end

function D.start()
    D.load()
    running = true
    LCore.Log.info('discord', 'join %s, %s, %d role mapping(s)', S.join, S.botReady and 'bot set' or 'no bot', count(S.roles))
    if not S.botReady and next(S.roles) then warnOnce('roles_no_bot', 'Discord role mappings need the bot: set lcore_discord_token and lcore_discord_guild') end
    if hooked then return end
    hooked = true
    AddEventHandler('playerConnecting', function(name, _, deferrals)
        local src = source
        if not deferrals or not running then return end
        local okRun, e = pcall(D.onConnecting, name, deferrals, src)
        if not okRun then
            LCore.Log.error('discord', 'join check failed for %s: %s', tostring(name), tostring(e))
            pcall(deferrals.done, (not S.needsBot or S.letInWhenDown) and nil or S.messages.unavailable)
        end
    end)
    AddEventHandler('playerDropped', function()
        local id = D.idOf(source)
        if not id or not running then return end
        SetTimeout(1000, function()
            if not D.online(id) then D.apply(id, {}, nil, 'left') end
        end)
    end)
    CreateThread(function()
        while true do
            Wait(S.cacheFor * 1000)
            if running then D.refreshAll('periodic') end
        end
    end)
end

function D.refreshAll(why)
    local seen = {}
    for _, p in ipairs(LCore.Platform.getPlayers()) do
        local src = tonumber(p)
        local id = D.idOf(src)
        if id and not seen[id] then
            seen[id] = true
            D.refresh(src, why)
            Wait(250)
        end
    end
    -- Roles given to someone who never made it in (another resource turned them away).
    for id, g in pairs(granted) do
        if not seen[id] and D.now() - g.at > 120 and not D.online(id) then D.apply(id, {}, nil, 'gone') end
    end
    return seen
end

function D.stop()
    running = false
    for id in pairs(granted) do D.apply(id, {}, nil, 'stopped') end
end

-- For the tests.
function D._reset()
    cache, granted, warned = {}, {}, {}
end
