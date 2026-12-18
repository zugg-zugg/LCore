fx_version 'cerulean'
game 'common' -- as used by VI:MP 0.3.4's bundled resources
lua54 'yes'

name 'lcore-core'
description 'LCore core: accounts, characters, sessions and the shared UI shell for VI:MP'
version '1.0.0'

-- Load order matters: namespace, then config, then shared helpers.
shared_scripts {
    'shared/lcore.lua',
    'config/core.lua',
    'config/ui.lua',
    'config/items.lua',
    'config/jobs.lua',
    'config/shops.lua',
    'config/appearance.lua',
    'shared/validation.lua',
}

server_scripts {
    'config/server.lua',
    'data/people.lua',
    'server/core/platform.lua',
    'server/core/log.lua',
    'server/core/crypto.lua',
    'server/core/db.lua',
    'server/core/hooks.lua',
    'server/core/migrations.lua',
    'server/core/modules.lua',
    'server/core/permissions.lua',
    'server/core/sessions.lua',
    'server/core/rpc.lua',
    'server/core/commands.lua',
    -- Feature modules only register themselves; boot.lua orders them by dependency.
    -- A new module is a new folder here with a module.lua; nothing else changes.
    'server/modules/*/module.lua',
    'server/core/api.lua',
    'tests/framework.lua',
    'tests/test_*.lua',
    'server/core/boot.lua',
}

client_scripts {
    'client/platform.lua',
    'client/nui.lua',
    'client/main.lua',
    'client/commands.lua',
    'client/outfit.lua',
    'client/appearance.lua',
    'client/applab.lua',
}

ui_page 'web/index.html'

files {
    'web/index.html',
    'web/style.css',
    'web/app.js',
    'web/img/logo.png',
    'web/fonts/Inter-latin.woff2',
    'web/fonts/Inter-latin-ext.woff2',
    'web/fonts/Inter-LICENSE.txt',
}
