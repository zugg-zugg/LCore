LCore.Tests.suite('discord', function(t)
    local D, DB = LCore.Discord, LCore.DB
    local H = Harness

    local GUILD, ADMIN, MOD, WL = '111', '201', '202', '203'
    local members = {}   -- discord id -> list of role ids; absent = not a member
    local down = false
    local commands = {}
    local realHttp, realExec = D.http, D.exec
    D.http = function(url, method, _, headers)
        if down then return 0, nil, nil, 'unreachable' end
        if headers.Authorization ~= 'Bot secret-token' then return 401, nil, nil, '{"code":0}' end
        local guild, id = url:match('/guilds/(%d+)/members/(%d+)$')
        if guild ~= GUILD then return 403, nil, nil, '{"code":50001}' end
        if not members[id] then return 404, nil, nil, '{"code":10007}' end
        return 200, json.encode({ roles = members[id] })
    end
    D.exec = function(line) commands[#commands + 1] = line end

    local saved = {}
    local function set(convars)
        for k, v in pairs(convars) do
            if saved[k] == nil then saved[k] = H.convars[k] or false end
            H.convars[k] = v
        end
        D._reset()
        D.load()
    end
    local base = { lcore_discord_token = 'secret-token', lcore_discord_guild = GUILD,
        lcore_discord_roles = ADMIN .. '=admin,' .. MOD .. '=moderator,999=nosuchrole', lcore_discord_join = 'role',
        lcore_discord_join_roles = WL }

    -- A player who is connecting (identifiers known, not yet joined).
    local nextId = 9100
    local function connecting(discord)
        nextId = nextId + 1
        H.players[nextId] = { name = 'zt' .. nextId, license = 'license:zt' .. nextId, discord = discord and ('discord:' .. discord) or nil }
        local d = { updates = {} }
        function d.defer() d.deferred = true end
        function d.update(m) d.updates[#d.updates + 1] = m end
        function d.done(m) d.finished = true; d.message = m end
        D.onConnecting('zt' .. nextId, d, nextId)
        return d, nextId
    end
    local function lastLog(cat)
        LCore.Logs.recent({ limit = 1 })
        local row = DB.single('SELECT * FROM lcore_core_logs WHERE category = ? ORDER BY id DESC LIMIT 1', { cat })
        if row then row.fields = json.decode(row.data or '{}') end
        return row
    end

    t.cleanup(function()
        D.http, D.exec = realHttp, realExec
        for k, v in pairs(saved) do H.convars[k] = v or nil end
        for id = 9101, nextId do H.players[id] = nil end
        D._reset()
        D.load()
    end)

    t.test('role rule: only members with the whitelist role get in', function(a)
        set(base)
        members['501'] = { WL }
        members['502'] = { '777' }
        local d = connecting('501')
        a.truthy(d.deferred and d.finished, 'deferred and finished')
        a.eq(d.message, nil, 'let in')
        d = connecting('502')
        a.eq(d.message, LCore.Config.Discord.messages.noRole)
        local log = lastLog('discord:refused')
        a.eq(log.fields.reason, 'no_join_role')
        a.eq(log.fields.discordId, '502')
        a.eq(log.severity, 'warn')
        d = connecting('503')
        a.eq(d.message, LCore.Config.Discord.messages.notMember, 'not in the server')
        d = connecting(nil)
        a.eq(d.message, LCore.Config.Discord.messages.notLinked, 'no linked Discord')
    end)

    t.test('anyone rule lets everyone in; linked needs a Discord only', function(a)
        set({ lcore_discord_join = 'anyone' })
        a.eq(connecting(nil).message, nil)
        a.eq(connecting('503').message, nil, 'not a member is fine')
        set({ lcore_discord_join = 'linked' })
        a.eq(connecting(nil).message, LCore.Config.Discord.messages.notLinked)
        a.eq(connecting('503').message, nil)
        set({ lcore_discord_join = 'nonsense' })
        a.eq(D.settings().join, 'anyone', 'an unknown rule falls back to anyone')
    end)

    t.test('Discord down: turned away unless allowed, and logged', function(a)
        set(base)
        down = true
        local d = connecting('501')
        down = false
        a.eq(d.message, LCore.Config.Discord.messages.unavailable)
        a.truthy(lastLog('discord:refused').fields.reason:find('discord_unreachable', 1, true))
        LCore.Config.Discord.letInWhenDiscordDown = true
        set(base)
        down = true
        d = connecting('501')
        down = false
        LCore.Config.Discord.letInWhenDiscordDown = false
        a.eq(d.message, nil, 'let in when configured')
        a.eq(lastLog('discord:unchecked').fields.discordId, '501')
    end)

    t.test('a wrong token or guild is refused and reported once', function(a)
        set({ lcore_discord_token = 'wrong' })
        a.eq(connecting('501').message, LCore.Config.Discord.messages.unavailable)
        a.eq(lastLog('discord:problem').fields.error, 'bad_token')
        set({ lcore_discord_token = 'secret-token', lcore_discord_guild = '999' })
        a.eq(connecting('501').message, LCore.Config.Discord.messages.unavailable)
        a.eq(lastLog('discord:problem').fields.error, 'not_in_guild')
        set(base)
    end)

    t.test('Discord roles become LCore roles, and go when the role goes', function(a)
        set(base)
        commands = {}
        members['601'] = { WL, ADMIN }
        local _, src = connecting('601')
        a.eq(#commands, 1)
        a.eq(commands[1], 'add_principal identifier.discord:601 group.admin')
        local log = lastLog('discord:roles')
        a.eq(log.fields.added[1], 'admin')
        a.eq(log.fields.reason, 'join')
        a.eq(log.fields.discordId, '601')

        commands = {}
        members['601'] = { WL, MOD }
        a.truthy(D.refresh(src, 'command'))
        a.eq(#commands, 2, 'one taken back, one given')
        a.eq(commands[1], 'remove_principal identifier.discord:601 group.admin')
        a.eq(commands[2], 'add_principal identifier.discord:601 group.moderator')
        a.eq(table.concat(D.granted('601'), ','), 'moderator')

        commands = {}
        a.truthy(D.refresh(src))
        a.eq(#commands, 0, 'nothing changes, nothing runs')

        members['601'] = { WL, '999' }
        a.truthy(D.refresh(src))
        a.eq(commands[1], 'remove_principal identifier.discord:601 group.moderator')
        a.eq(lastLog('discord:problem').fields.error, 'unknown_role_nosuchrole', 'an unknown LCore role is reported, not given')
        a.eq(#D.granted('601'), 0)
    end)

    t.test('leaving takes the roles back', function(a)
        set(base)
        members['701'] = { WL, ADMIN }
        local _, src = connecting('701')
        a.eq(D.granted('701')[1], 'admin')
        commands = {}
        H.players[src] = nil
        D.apply('701', {}, nil, 'left')
        a.eq(commands[1], 'remove_principal identifier.discord:701 group.admin')
        a.eq(lastLog('discord:roles').fields.reason, 'left')
    end)

    t.test('the exports read the cache and never ask Discord', function(a)
        set(base)
        members['801'] = { WL, ADMIN }
        local _, src = connecting('801')
        down = true
        a.eq(exports['lcore-discord']:getDiscordId(src), '801')
        a.eq(exports['lcore-discord']:isMember(src), true)
        a.eq(exports['lcore-discord']:hasRole(src, ADMIN), true)
        a.eq(exports['lcore-discord']:hasRole(src, MOD), false)
        a.eq(#exports['lcore-discord']:getRoles(src), 2)
        down = false
    end)

    t.test('the token never reaches the logs', function(a)
        LCore.Logs.recent({ limit = 1 })
        local n = DB.value("SELECT COUNT(*) AS n FROM lcore_core_logs WHERE data LIKE '%secret-token%'", {}, 'n')
        a.eq(tonumber(n), 0)
    end)
end)
