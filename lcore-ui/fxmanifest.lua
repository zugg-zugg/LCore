fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-ui'
description 'LCore UI kit (Graphite): tokens, controls and fonts shared by every LCore page'
version '1.0.0'

-- No scripts: this resource only serves files. Pages load them across resources with
-- nui://lcore-ui/kit.css and nui://lcore-ui/kit.js (VI:MP rewrites these to
-- https://cfx-nui-lcore-ui/...).
--
-- The ui_page is required even though it shows nothing. The VI:MP client only hands a
-- resource's files to the browser when the resource has a ui_page
-- (VI-MP client/scripts.cpp, startResource). Without one, every nui://lcore-ui/ request 404s.
ui_page 'blank.html'

files {
    'blank.html',
    'kit.css',
    'kit.js',
    'fonts/Inter-latin.woff2',
    'fonts/Inter-latin-ext.woff2',
    'fonts/Inter-LICENSE.txt',
}
