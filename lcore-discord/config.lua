-- lcore-discord settings (server only). Server-specific values come from server.cfg convars,
-- so nothing about one community lives in the repo:
--
--   set lcore_discord_token "..."        the bot's token: keep it in an exec'd secrets file,
--                                         and always `set` (never setr/sets: those reach players)
--   set lcore_discord_guild "123..."     your Discord server's id
--   set lcore_discord_join "role"        anyone | linked | member | role (below)
--   set lcore_discord_join_roles "id,id" with join "role": any one of these Discord roles
--   set lcore_discord_roles "id=admin,id=moderator"   Discord role -> LCore role (config/server.lua roles)
--
-- And so the resource may give and take roles:
--   add_ace resource.lcore-discord command.add_principal allow
--   add_ace resource.lcore-discord command.remove_principal allow

LCore.Config.Discord = {
    -- Who may join:
    --   anyone  everybody; Discord only gives roles
    --   linked  players who linked their Discord in the VI:MP launcher (Settings > Discord account)
    --   member  members of the Discord server
    --   role    members holding one of joinRoles
    join = 'anyone',
    joinRoles = {},
    roles = {},
    guildId = '',

    messages = {
        notLinked = 'Link your Discord first: VI:MP launcher > Settings > Discord account > Link Discord. Then connect again.',
        notMember = 'Join our Discord first, then connect again.',
        noRole = 'You need the whitelist role in our Discord to play here.',
        unavailable = 'Discord could not be reached to check your access. Try again in a minute.',
    },

    -- When Discord cannot be reached while someone joins: true lets them in (without roles);
    -- false turns them away when the join rule needs Discord (member or role).
    letInWhenDiscordDown = false,

    -- How long a player's Discord roles are kept before asking again (seconds, 30 at least).
    cacheSeconds = 300,
}
