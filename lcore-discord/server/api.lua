-- Exports for other resources (server):
--   exports['lcore-discord']:getDiscordId(src)          '123...' or nil (verified by VI:MP)
--   exports['lcore-discord']:isMember(src)              true / false (from the last lookup)
--   exports['lcore-discord']:getRoles(src)              { '123...', ... } Discord role ids, or nil
--   exports['lcore-discord']:hasRole(src, roleId)       true / false
--   exports['lcore-discord']:refresh(src)               asks Discord again (start a thread: it waits)

local D = LCore.Discord

local function cached(src)
    local id = D.idOf(src)
    return id and D.cached(id) or nil
end

exports('getDiscordId', function(src) return D.idOf(src) end)
exports('isMember', function(src)
    local c = cached(src)
    return c ~= nil and c.member == true
end)
exports('getRoles', function(src)
    local c = cached(src)
    if not c then return nil end
    local out = {}
    for r in pairs(c.roles) do out[#out + 1] = r end
    table.sort(out)
    return out
end)
exports('hasRole', function(src, roleId)
    local c = cached(src)
    return c ~= nil and c.roles[tostring(roleId)] == true
end)
exports('refresh', function(src) return D.refresh(src, 'export') end)
