fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-inventory'
description "LCore inventory: slots, weight, bags, ground piles, weapons and cash as an item (based on Dashing's dashing_inventory)"
version '2.0.0'

dependencies { 'lcore-core', 'lcore-ui', 'lcore-economy' }

shared_scripts {
    '@lcore-core/shared/lcore.lua',
    '@lcore-core/config/core.lua',
    '@lcore-core/shared/timers.lua',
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

    'server/core.lua',
    'server/weapons.lua',
    'server/drops.lua',
    'server/chat.lua',
    'server/gui.lua',
    'server/commands.lua',
    'server/admin.lua',
    'server/module.lua',
    'server/api.lua',

    '@lcore-core/tests/framework.lua',
    'tests/test_*.lua',
}

client_scripts {
    '@lcore-ui/client/bridge.lua',
    '@lcore-core/client/platform.lua',
    '@lcore-core/client/lib.lua',
    'client/game.lua',
    'client/main.lua',
    'client/drops.lua',
    'client/weapons.lua',
}

-- The window loads lcore-ui's kit (nui://lcore-ui/kit/...) for the look and the theme.
ui_page 'web/index.html'

files {
    'web/index.html',
    'web/style.css',
    'web/app.js',
    -- Item pictures: put them in web/images/ and add 'web/images/*' here.
}
