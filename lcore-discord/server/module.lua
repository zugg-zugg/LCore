-- lcore-discord: the module (logs, the /discord staff command, start and stop).
--   /discord status            the join rule, the bot, the roles and who is linked
--   /discord who <id>          a player's Discord, membership and LCore roles from Discord
--   /discord refresh [id]      asks Discord again, for one player or everyone
-- Restricted to ACE command.discord; the console always may.

local D = LCore.Discord
local Commands = LCore.Commands

local function status()
    local s = D.settings()
    local linked, total = 0, 0
    for _, p in ipairs(LCore.Platform.getPlayers()) do
        total = total + 1
        if D.idOf(tonumber(p)) then linked = linked + 1 end
    end
    return ('join: %s%s; bot: %s; role mappings: %d (%s); %d of %d players linked'):format(
        s.join, s.join == 'role' and (' (%d role(s))'):format(s.joinRoles) or '',
        s.botReady and 'set' or 'not set', s.mappedRoles, D.canGrant() and 'can give' or 'missing the two add_ace lines',
        linked, total)
end

local function who(src)
    local id = D.idOf(src)
    local name = LCore.Platform.getName(src) or '?'
    if not id then return ('%s (%d): no linked Discord'):format(name, src) end
    local info = D.lookup(id, false)
    local roles = D.granted(id)
    return ('%s (%d): discord %s, %s, LCore roles from Discord: %s'):format(name, src, id,
        not info and 'not checked' or (info.member and 'member' or 'not a member'), #roles > 0 and table.concat(roles, ', ') or 'none')
end

LCore.Modules.register({
    name = 'discord',
    onStart = function()
        LCore.Logs.define('discord:refused', { severity = 'warn', retainDays = 90 })
        LCore.Logs.define('discord:unchecked', { severity = 'notice', retainDays = 90 })
        LCore.Logs.define('discord:roles', { severity = 'notice', retainDays = 365 })
        LCore.Logs.define('discord:problem', { severity = 'high', retainDays = 90 })

        D.start()

        Commands.admin('discord', { usage = 'status | who <id> | refresh [id]', help = 'Discord: join rule, roles, linked players' }, function(src, args)
            local sub = (args[1] or 'status'):lower()
            if sub == 'status' then return status() end
            if sub == 'who' then
                local p = tonumber(args[2])
                if not p or not LCore.Platform.exists(p) then return 'Usage: /discord who <id>' end
                return who(p)
            end
            if sub == 'refresh' then
                local list = args[2] and { args[2] } or LCore.Platform.getPlayers()
                local n = 0
                for _, p in ipairs(list) do
                    p = tonumber(p)
                    if p and LCore.Platform.exists(p) and D.refresh(p, 'command') then n = n + 1 end
                    Wait(250)
                end
                return ('Asked Discord again for %d player(s).'):format(n)
            end
            return 'Usage: /discord status | who <id> | refresh [id]'
        end)
    end,
    onStop = function()
        D.stop()
    end,
})
