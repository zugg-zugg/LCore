fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-admin'
description 'LCore admin: the staff panel (F11), moderation, bans, tickets, help pages and staff commands'
version '1.2.0'

dependencies { 'lcore-core', 'lcore-ui' }

shared_scripts {
    'include.lua',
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
    '@lcore-core/server/core/notify.lua',
    '@lcore-core/server/lib/bridge.lua',
    '@lcore-core/server/lib/module.lua',

    'server/common.lua',
    'server/service.lua',
    'server/bans.lua',
    'server/moderation.lua',
    'server/tickets.lua',
    'server/help.lua',
    'server/panel.lua',
    'server/module.lua',
    'server/api.lua',

    '@lcore-core/tests/framework.lua',
    'tests/test_*.lua',
}

client_scripts {
    'client/game.lua',
    'client/main.lua',
}

-- The page loads lcore-ui's kit (nui://lcore-ui/kit/...) for the look and the theme.
ui_page 'web/index.html'

files {
    'web/index.html',
    'web/style.css',
    'web/app.js',
}
