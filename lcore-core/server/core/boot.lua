-- Lifecycle: boot after every script has loaded, player join/drop, and resource stop.
-- Loaded last (see fxmanifest.lua).

local booted = false

local function boot()
    if booted then return end
    booted = true
    LCore.Log.info('core', 'starting lcore-core v%s', LCore.version)
    LCore.Permissions.linkGroups()
    local ok, e = pcall(LCore.Modules.bootAll)
    if not ok then LCore.Log.error('core', 'boot failed: %s', tostring(e)) end
    for _, m in ipairs(LCore.Modules.list()) do
        LCore.Log.info('core', 'module %-10s %-8s schema v%d', m.name, m.state, m.schemaVersion)
    end
    LCore.ready = true
    LCore.Hooks.emit('framework:ready')
end
LCore._boot = boot

-- Framework status: every module, in lcore-core or in its own lcore-* resource.
LCore.Commands.admin('lcore', { help = 'Framework status' }, function(src)
    local C = LCore.Commands
    C.reply(src, ('lcore-core v%s - %d session(s), %d playing'):format(LCore.version, #LCore.Sessions.all(), #LCore.Sessions.playing()))
    for _, m in ipairs(LCore.Modules.list()) do
        C.reply(src, ('  %-10s %-8s schema v%d%s%s'):format(m.name, m.state, m.schemaVersion,
            m.owner and (' [' .. m.owner .. ']') or '', m.error and (' - ' .. m.error) or ''))
    end
    return LCore.ok()
end)

-- Lets the client ask where it is in the flow (on first load or after a UI reload).
LCore.RPC.register('session:ready', { stage = 'any', rate = { max = 5, per = 10000 } }, function(_, session)
    if not LCore.ready then return LCore.err('not_ready', 'Server is starting, please wait.') end
    return LCore.ok({
        stage = session.stage,
        username = session.username,
        character = session.character and LCore.Characters.publicCharacter(session.character) or nil,
        allowRegistration = LCore.Config.Server.accounts.allowRegistration,
    })
end)

AddEventHandler('onResourceStart', function(resource)
    if resource == GetCurrentResourceName() then boot() end
end)

-- Fallback in case onResourceStart for this resource fired before the handler existed.
SetTimeout(500, boot)

AddEventHandler('playerJoining', function()
    local src = tonumber(source)
    if src then LCore.Sessions.ensure(src) end
end)

AddEventHandler('playerDropped', function(reason)
    local src = tonumber(source)
    if src then LCore.Sessions.close(src, 'dropped') end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        -- Save everyone before the Lua state closes. Clients reload with the resource and
        -- will be asked to log in again.
        for _, s in ipairs(LCore.Sessions.all()) do
            LCore.Sessions.close(s.src, 'resource_stop')
        end
        LCore.Modules.stopAll()
        LCore.Log.info('core', 'stopped')
    else
        LCore.Hooks.removeOwner(resource)
        LCore.RPC.removeOwner(resource)
        LCore.RPC.dropAskOwner(resource)
        if LCore.Actions then LCore.Actions.removeOwner(resource) end
        LCore.Modules.removeOwner(resource)
        if LCore.Characters.unregisterMetaOwner then LCore.Characters.unregisterMetaOwner(resource) end
    end
end)
