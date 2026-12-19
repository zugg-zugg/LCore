fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-ui'
description 'LCore UI: the shared kit (light and dark), the HUD (interaction menu, notifications, progress bar) and the theme switch'
version '1.2.0'

-- The kit and the HUD are based on Dashing's dashing_utils UI, used with his permission (see CREDITS).
--
-- Other pages load the kit across resources with nui://lcore-ui/kit/lcore.css and
-- nui://lcore-ui/kit/lcore.js (VI:MP rewrites these to https://cfx-nui-lcore-ui/...), and load
-- client/bridge.lua for the theme from their include.lua (VI:MP does not send '@' client
-- entries to players). Pages with movable
-- windows and form controls (RPChat) also load kit/controls.css and kit/controls.js.
--
-- The VI:MP client only hands a resource's files to the browser when the resource has a
-- ui_page (VI-MP client/scripts.cpp, startResource); the HUD page is that page.

client_scripts {
    'config.lua',
    'client/game.lua',
    'client/notify.lua',
    'client/theme.lua',
    'client/actions.lua',
    'client/copy.lua',
    'client/interact.lua',
}

ui_page 'hud/index.html'

files {
    'hud/index.html',
    'hud/style.css',
    'hud/app.js',
    'kit/lcore.css',
    'kit/lcore.js',
    'client/bridge.lua',
    'kit/controls.css',
    'kit/controls.js',
    'fonts/Inter-latin.woff2',
    'fonts/Inter-latin-ext.woff2',
    'fonts/Inter-LICENSE.txt',
    'fonts/BarlowCondensed-500.woff2',
    'fonts/BarlowCondensed-600.woff2',
    'fonts/BarlowCondensed-700-italic.woff2',
    'fonts/BarlowCondensed-LICENSE.txt',
}
