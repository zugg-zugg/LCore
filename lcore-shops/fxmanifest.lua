fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-shops'
description 'LCore shops: buying and selling at configured stores'
version '1.0.0'

dependencies { 'lcore-core', 'lcore-economy', 'lcore-inventory' }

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
    '@lcore-core/server/lib/bridge.lua',
    '@lcore-core/server/lib/module.lua',

    '@lcore-inventory/config.lua',
    'config.lua',
    'server/module.lua',
    'server/api.lua',

    '@lcore-core/tests/framework.lua',
    'tests/test_*.lua',
}
