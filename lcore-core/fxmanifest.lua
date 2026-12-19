fx_version 'cerulean'
game 'common' -- as used by VI:MP 0.3.4's bundled resources
lua54 'yes'

name 'lcore-core'
description 'LCore core: accounts, characters, sessions, roles, logs, timed actions and the shared UI shell for VI:MP'
version '1.1.6'

-- Load order matters: namespace, then config, then shared helpers.
-- Feature modules run in their own lcore-* resources and include the files they need from
-- here: the server base and server/lib/* as '@lcore-core/<path>' in server_scripts, and
-- shared and client files (shared/lcore.lua, client/lib.lua) through their include.lua,
-- because VI:MP does not send '@' entries to players.
shared_scripts {
    'shared/lcore.lua',
    'config/core.lua',
    'config/ui.lua',
    'shared/validation.lua',
    'shared/timers.lua',
}

server_scripts {
    'config/server.lua',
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
    'server/core/notify.lua',
    'server/core/players.lua',
    -- Core modules only register themselves; boot.lua orders them by dependency.
    'server/modules/*/module.lua',
    'server/core/api.lua',
    -- For the other lcore-* resources (they do nothing here).
    'server/lib/bridge.lua',
    'server/lib/module.lua',
    'tests/framework.lua',
    'tests/test_*.lua',
    'server/core/boot.lua',
}

-- The page's look and light/dark theme come from lcore-ui's kit (nui://lcore-ui/kit/...); the
-- bridge passes the player's theme to the page.
dependencies { 'lcore-ui' }

client_scripts {
    'include.lua',
    'client/platform.lua',
    'client/nui.lua',
    'client/main.lua',
    'client/life.lua',
    'client/commands.lua',
    -- For the other lcore-* resources (does nothing here).
    'client/lib.lua',
}

ui_page 'web/index.html'

files {
    'web/index.html',
    'web/style.css',
    'web/app.js',
    'web/img/logo.png',
}
