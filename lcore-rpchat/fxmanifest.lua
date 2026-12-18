fx_version 'cerulean'
game 'common'      -- as used by VI:MP 0.3.4's bundled resources
lua54 'yes'

name 'lcore-rpchat'
description 'LCore RPChat: configurable roleplay text chat for VI:MP'
version '1.3.0'

-- Pure helpers used by both sides.
shared_scripts {
    'shared/util.lua',
    'shared/logformat.lua',  -- the LCRP1 line format: server log and the player's local log
}

-- config.lua is a server script, so clients never download it. The server sends each
-- client only the display subset it needs (see server/net.lua, clientConfig).
-- Load order matters: adapter first, then services, then the pipeline, then boot.
server_scripts {
    'config.lua',
    'server/adapter.lua',
    'server/integration.lua',
    'server/sanitize.lua',
    'server/ratelimit.lua',
    'server/registry.lua',
    'server/format.lua',
    'server/players.lua',
    'server/spatial.lua',
    'server/history.lua',
    'server/logstore.lua',
    'server/kinds.lua',
    'server/pipeline.lua',
    'server/presence.lua',
    'server/commands.lua',
    'server/net.lua',
    'server/api.lua',
    'server/main.lua',
}

client_scripts {
    'client/adapter.lua',
    'client/keys.lua',
    'client/main.lua',
}

ui_page 'web/index.html'

files {
    'web/index.html',
    'web/style.css',
    'web/app.js',
    -- The shared LCore UI kit, copied from lcore-ui/ by tools/sync-lcore-ui.sh.
    'web/kit/kit.css',
    'web/kit/kit.js',
    'web/kit/fonts/Inter-latin.woff2',
    'web/kit/fonts/Inter-latin-ext.woff2',
    'web/kit/fonts/Inter-LICENSE.txt',
}
