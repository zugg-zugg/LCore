fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-inventory'
description 'LCore inventory: items, weight and stack limits, item use'
version '1.0.0'

dependencies { 'lcore-core', 'lcore-economy' }

shared_scripts {
    '@lcore-core/shared/lcore.lua',
    '@lcore-core/config/core.lua',
    'config.lua',
}

server_scripts {
    -- LCore base (from lcore-core); the same list starts every lcore-* resource.
    '@lcore-core/config/server.lua',
    '@lcore-core/shared/validation.lua',
    '@lcore-core/server/core/platform.lua',
    '@lcore-core/server/core/log.lua',
    '@lcore-core/server/core/db.lua',
    '@lcore-core/server/core/migrations.lua',
    '@lcore-core/server/core/permissions.lua',
    '@lcore-core/server/core/commands.lua',
    '@lcore-core/server/lib/bridge.lua',
    '@lcore-core/server/lib/module.lua',

    'server/module.lua',
    'server/api.lua',

    '@lcore-core/tests/framework.lua',
    'tests/test_*.lua',
}

client_scripts {
    'client/main.lua',
}
