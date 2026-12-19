fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-devtools'
description 'LCore developer tools: the appearance lab (/lab), /coords, /diag, /notifytest and /interactdemo. Leave it out on a live server.'
version '1.0.0'

dependencies { 'lcore-core', 'lcore-ui' }

shared_scripts {
    '@lcore-core/shared/lcore.lua',
    '@lcore-core/config/core.lua',
    '@lcore-appearance/config.lua',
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

    'server/module.lua',
    'server/tools.lua',
    'server/api.lua',
}

client_scripts {
    '@lcore-core/client/platform.lua',
    '@lcore-core/client/lib.lua',
    '@lcore-appearance/client/outfit.lua',
    'client/applab.lua',
    'client/tools.lua',
}
