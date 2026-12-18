fx_version 'cerulean'
game 'common'
lua54 'yes'

name 'lcore-probe-a'
description 'LCore probe, side A: exports and shared code that lcore-probe-b tests against'
version '1.0.0'

shared_scripts { 'shared/lib.lua' }
server_scripts { 'server.lua' }
client_scripts { 'client.lua' }
