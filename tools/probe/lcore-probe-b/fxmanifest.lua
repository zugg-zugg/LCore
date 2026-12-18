fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-probe-b'
description 'LCore probe, side B: checks what the lcore-* resource split relies on'
version '1.0.0'

dependencies { 'lcore-probe-a' }

shared_scripts { '@lcore-probe-a/shared/lib.lua' }
server_scripts { 'server.lua' }
client_scripts { 'client.lua' }

ui_page 'web/index.html'
files { 'web/index.html' }
