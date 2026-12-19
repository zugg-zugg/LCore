-- Files this resource borrows from other resources, loaded with LoadResourceFile. VI:MP does
-- not send a manifest's '@resource/file' entries to players (its docs/FIVEM-COMPAT.md: "dropped
-- on the client side"), so shared and client includes live here instead. Server-only '@'
-- entries in server_scripts work and stay in fxmanifest.lua. Listed first in the manifest.

local SHARED = {
    'lcore-core/shared/lcore.lua',
    'lcore-core/config/core.lua',
    'lcore-appearance/config.lua',
}

local CLIENT = {
    'lcore-core/client/platform.lua',
    'lcore-core/client/lib.lua',
    'lcore-appearance/client/outfit.lua',
}

local function include(ref)
    local res, path = ref:match('^([^/]+)/(.+)$')
    local src = LoadResourceFile(res, path)
    if not src then error(('%s: not found (is %s started first?)'):format(ref, res), 0) end
    assert(load(src, '@' .. ref, 't', _ENV))()
end

for _, ref in ipairs(SHARED) do include(ref) end
if not IsDuplicityVersion() then
    for _, ref in ipairs(CLIENT) do include(ref) end
end
