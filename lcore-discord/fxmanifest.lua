fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-discord'
description "LCore Discord: who may join by Discord role, Discord roles as LCore staff roles, and Discord in the logs. Based on Atomik0's vimp-discord (MIT)."
version '1.0.0'

dependencies { 'lcore-core' }

-- Server only: nothing here is sent to players (the bot token is a server convar).
server_scripts {
    -- LCore base (from lcore-core); the same list starts every lcore-* resource.
    '@lcore-core/shared/lcore.lua',
    '@lcore-core/config/core.lua',
    '@lcore-core/config/server.lua',
    '@lcore-core/shared/validation.lua',
    '@lcore-core/server/core/platform.lua',
    '@lcore-core/server/core/log.lua',
    '@lcore-core/server/core/db.lua',
    '@lcore-core/server/core/migrations.lua',
    '@lcore-core/server/core/permissions.lua',
    '@lcore-core/server/core/commands.lua',
    '@lcore-core/server/core/notify.lua',
    '@lcore-core/server/lib/bridge.lua',
    '@lcore-core/server/lib/module.lua',

    'config.lua',
    'server/discord.lua',
    'server/module.lua',
    'server/api.lua',

    '@lcore-core/tests/framework.lua',
    'tests/test_*.lua',
}
