fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-ui'
description 'LCore UI kit (Graphite): tokens, controls and fonts shared by every LCore page'
version '1.0.0'

-- No scripts: this resource only serves files. Pages load them across resources with
-- nui://lcore-ui/kit.css and nui://lcore-ui/kit.js (VI:MP rewrites these to
-- https://cfx-nui-lcore-ui/...). UNVERIFIED in game: tools/probe checks it. Until that
-- passes, resources keep their own synced copy (tools/sync-lcore-ui.sh).
files {
    'kit.css',
    'kit.js',
    'fonts/Inter-latin.woff2',
    'fonts/Inter-latin-ext.woff2',
    'fonts/Inter-LICENSE.txt',
}
